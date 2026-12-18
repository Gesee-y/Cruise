type
  PassiveQueue = object
    lock: Lock
    items: seq[int]
    head: int

  PassiveState = ref object
    nodes: seq[Option[PluginNode]]
    outedges: seq[seq[EdgeInfo]]
    indegrees: seq[int]
    readyParallel: PassiveQueue
    readyLocal: PassiveQueue
    activeParallel: int
    routine: SystemRoutine

proc initQueue(q: var PassiveQueue) =
  initLock(q.lock)
  q.items = @[]
  q.head = 0

proc deinitQueue(q: var PassiveQueue) =
  deinitLock(q.lock)

proc push(q: var PassiveQueue, v: int) =
  acquire(q.lock)
  q.items.add(v)
  release(q.lock)

proc pop(q: var PassiveQueue): int =
  acquire(q.lock)
  if q.head < q.items.len:
    let idx = q.head
    {.assume: idx >= 0 and idx < q.items.len.}
    result = q.items[idx]
    inc q.head
    if q.head >= q.items.len:
      q.items.setLen(0)
      q.head = 0
  else:
    result = -1
  release(q.lock)

proc hasPending(q: var PassiveQueue): bool =
  acquire(q.lock)
  result = q.head < q.items.len
  release(q.lock)

proc getNodeOpt(nodes: seq[Option[PluginNode]], idx: int): Option[PluginNode] =
  if idx >= 0 and idx < nodes.len:
    return nodes[idx]
  none[PluginNode]()

proc getOutedges(outedges: seq[seq[EdgeInfo]], u: int): seq[EdgeInfo] =
  if u >= 0 and u < outedges.len:
    return outedges[u]
  @[]

proc getIndegree(indegrees: seq[int], u: int): int =
  if u >= 0 and u < indegrees.len:
    return indegrees[u]
  -1

proc decIndegree(indegrees: var seq[int], idx: int): int =
  if idx >= 0 and idx < indegrees.len:
    return atomicFetchSub(indegrees[idx], 1, moAcquireRelease)
  -1

proc pushReadyNode(state: PassiveState, idx: int) =
  let maybeNode = getNodeOpt(state.nodes, idx)
  if maybeNode.isSome:
    let node = maybeNode.get
    if node.localthread:
      state.readyLocal.push(idx)
    else:
      discard atomicFetchAdd(state.activeParallel, 1, moAcquireRelease)
      state.readyParallel.push(idx)

proc runNodeAt(state: PassiveState, idx: int) =
  let maybeNode = getNodeOpt(state.nodes, idx)
  if maybeNode.isSome:
    runScheduledNode(maybeNode.get, state.routine)

proc completePassiveNode(state: PassiveState, u: int) =
  for e in getOutedges(state.outedges, u):
    let v = int(e.idx)
    if decIndegree(state.indegrees, v) == 1:
      pushReadyNode(state, v)

proc runPassiveWorker(state: PassiveState) =
  while atomicLoad(state.activeParallel, moAcquire) > 0:
    let u = state.readyParallel.pop()
    if u >= 0:
      try:
        runNodeAt(state, u)
      finally:
        completePassiveNode(state, u)
        discard atomicFetchSub(state.activeParallel, 1, moAcquireRelease)
    else:
      cpuRelax()

proc runPassive(plugin: var Plugin, schedule: Schedule) =
  if plugin.dirty or plugin.res_manager.dirty:
    plugin.computeParallelLevel()

  let n = plugin.graph.indegrees.len
  if n == 0:
    return

  var state = PassiveState(
    nodes: plugin.idtonode,
    outedges: plugin.graph.outedges,
    indegrees: plugin.graph.indegrees,
    routine: schedule.routine
  )
  initQueue(state.readyParallel)
  initQueue(state.readyLocal)
  atomicStore(state.activeParallel, 0)

  try:
    for u in 0..<n:
      if getIndegree(state.indegrees, u) == 0:
        pushReadyNode(state, u)

    ensureParPool()
    let workers = max(1, workerCount)

    while atomicLoad(state.activeParallel, moAcquire) > 0 or state.readyLocal.hasPending():
      # Run local task before synchronous ones, since topological ordering make ordering in this case irrelevant.
      while true:
        let u = state.readyLocal.pop()
        if u < 0:
          break
        try:
          runNodeAt(state, u)
        finally:
          completePassiveNode(state, u)

      if atomicLoad(state.activeParallel, moAcquire) > 0:
        for _ in 0 ||< workers:
          runPassiveWorker(state)

  finally:
    deinitQueue(state.readyParallel)
    deinitQueue(state.readyLocal)
