# Operations and scheduling API for plugins.

func isinitialized*(s: PluginNode): bool = s.getStatus == PLUGIN_OK
func isuninitialized*(s: PluginNode): bool = s.getStatus == PLUGIN_OFF
func isDeprecated*(s: PluginNode): bool = s.getStatus == PLUGIN_DEPRECATED
func isWaiting*(s: PluginNode): bool = s.getStatus == PLUGIN_WAITING
func hasFailed*(s: PluginNode): bool = s.getStatus == PLUGIN_ERR

func getLastError*(s: PluginNode): PluginException = s.lasterr
proc setLastErr*(s: PluginNode, e: PluginException) = s.lasterr = e

func slot*(id: NodeId): Natural = 
  let res = int(uint32(id))
  # Safe to assume, since `id` is valid
  assert res >= 0, "slot: Unable to get slot for negative id. Maybe it overflowed or was tampered"
  {.assume: res >= 0.}
  res

func nodeHandle*(node: PluginNode): NodeHandle =
  NodeHandle(id: node.id, generation: node.generation, pluginId: node.pluginId)

func nodeHandle*(plugin: Plugin, nodeIndex: Natural): NodeHandle =
  assert nodeIndex < plugin.idtonode.len,
    "Node index is outside this plugin"
  {.assume: nodeIndex < plugin.idtonode.len.}
  assert plugin.idtonode[nodeIndex].isSome,
    "Cannot create a handle for an empty plugin slot"
  plugin.idtonode[nodeIndex].get.nodeHandle

func isValid*(plugin: Plugin, handle: NodeHandle): bool =
  if handle.pluginId != plugin.id:
    return false
  let index = handle.id.slot
  index >= 0 and index < plugin.idtonode.len and
    plugin.idtonode[index].isSome and
    plugin.idtonode[index].get.generation == handle.generation

proc getNode*(plugin: Plugin, handle: NodeHandle): PluginNode =
  assert plugin.isValid(handle), "Stale node handle or handle belongs to another plugin"
  let nodeIndex = handle.id.slot
  {.assume: nodeIndex < plugin.idtonode.len.}
  plugin.idtonode[nodeIndex].get

func hasFailedDeps*(s: PluginNode): bool =
 {.cast(noSideEffect).}:
    for _, dependency in uncheckedBorrow(s).deps.pairs:
      if dependency.hasFailed:
        return true

    return false

func hasWaitingDeps*(s: PluginNode): bool =
 {.cast(noSideEffect).}:
    for _, dependency in uncheckedBorrow(s).deps.pairs:
      if dependency.isWaiting:
        return true

    return false

func hasUninitializedDeps*(s: PluginNode): bool =
 {.cast(noSideEffect).}:
    for _, dependency in uncheckedBorrow(s).deps.pairs:
      if dependency.isuninitialized:
        return true

    return false

func hasAllDepsInitialized*(s: PluginNode): bool =
 {.cast(noSideEffect).}:
    for _, dependency in uncheckedBorrow(s).deps.pairs:
      if not dependency.isinitialized:
        return false
    return true

proc isResourceWriteRequested(resources: var seq[PluginResource], id: int): bool =
  if id >= 0 and id < resources.len:
    return resources[id].isWriteRequested.load > 0
  false

proc isResourcesAvailable*(n: PluginNode): bool =
  assert n.plugin.isSome, "Resource checks require an attached node"
  let p = n.plugin.get
  let nodeIndex = n.id.slot

  try:
    for resourceId in p[].res_manager.sysToRes[nodeIndex]:
      if isResourceWriteRequested(p[].res_manager.resources, int(resourceId)):
        return false
  except: discard
  true

proc getDependency*[T](n: PluginNode): T =
  let key = $T
  assert n.deps.hasKey(key), "Dependency " & key & " not found in node"
  T(n.deps[key])

proc getNodeid*(p: Plugin, key: string): Option[NodeHandle] =
  for i in 0..<p.idtonode.len:
    if p.idtonode[i].isSome and $p.idtonode[i].get.getObject.typeof == key:
      return some(p.idtonode[i].get.nodeHandle)
  none[NodeHandle]()

proc addSystem*(p: var Plugin, obj: PluginNode): NodeHandle =
  var id = -1
  for i in 0..<p.idtonode.len:
    let idx = i

    # Well this is odd
    {.assume: idx < p.idtonode.len.}
    let node = p.idtonode[idx]
    if node.isSome and node.get.asKey == obj.asKey:
      id = i
      break

  if id < 0:
    id = int(add_vertex(p.graph))
    {.assume: id >= 0.}
    if id >= p.idtonode.len:
      p.idtonode.setLen(id + 1)
      p.generations.setLen(id + 1)

      {.assume: id < p.generations.len.}
      p.generations[id] = 1
    
    {.assume: id < p.generations.len.}
    assert p.generations[id] > 0, "Node generation must be non-zero"
    obj.id = NodeId(uint32(id))
    
    # Well that's kind of a redundancy heh ?
    {.assume: id < p.generations.len.}
    obj.generation = p.generations[id]
    obj.pluginId = p.id
    p.dirty = true
    obj.plugin = some(addr p)
    
    # Hold from the guard above
    {.assume: id < p.idtonode.len.}
    p.idtonode[id] = some(obj)

  if id > p.res_manager.maxRequestId:
    p.res_manager.maxRequestId = id

  {.assume: id < p.idtonode.len.}
  p.idtonode[id].get.nodeHandle

proc remSystem*(p: var Plugin, handle: NodeHandle) =
  if not p.isValid(handle):
    return
  let id = handle.id.slot

  rem_vertex(p.graph, id)

  # `id` is valid so this holds
  {.assume: id < p.idtonode.len.}
  p.idtonode[id] = none[PluginNode]()
  {.assume: id < p.generations.len.}
  assert p.generations[id] < high(uint32), "Node generation space exhausted"
  inc p.generations[id]
  p.dirty = true

  for resource in p.res_manager.resources.mitems:
    resource.dirty = resource.readRequests.contains(id) or
      resource.writeRequests.contains(id)
    resource.readRequests.excl id
    resource.writeRequests.excl id

proc addDependency*(p: var Plugin, start, target: NodeHandle): bool =
  assert p.isValid(start) and p.isValid(target),
    "Dependencies require live node handles from this plugin"
  let startId = start.id.slot
  let targetId = target.id.slot

  if add_edge(p.graph, startId, targetId):
    # Both nodes are valid so this holds
    {.assume: startId < p.idtonode.len and targetId < p.idtonode.len.}
    let parent = p.idtonode[startId].get
    let child = p.idtonode[targetId].get
    child.deps[parent.asKey] = parent
    p.dirty = true
    return true
  false

proc remDependency*(p: var Plugin, start, target: NodeHandle) =
  assert p.isValid(start) and p.isValid(target),
    "Dependencies require live node handles from this plugin"
  let startId = start.id.slot
  let targetId = target.id.slot
  
  if rem_edge(p.graph, startId, targetId):
    # Both nodes are valid so this holds
    {.assume: startId < p.idtonode.len and targetId < p.idtonode.len.}
    p.idtonode[targetId].get.deps.del(p.idtonode[startId].get.asKey)
    p.dirty = true

proc addResource*[T](p: var Plugin, obj: T): int =
  p.res_manager.addResource(obj)

proc requestRead*[T](p: var Plugin, node: NodeHandle) =
  assert p.isValid(node), "Read access requires a live node handle from this plugin"
  addReadRequest[T](p.res_manager, node.id.slot)

proc requestWrite*[T](p: var Plugin, node: NodeHandle) =
  assert p.isValid(node), "Write access requires a live node handle from this plugin"
  addWriteRequest[T](p.res_manager, node.id.slot)

proc requestRead*[T](p: var Plugin, node: PluginNode) =
  requestRead[T](p, node.nodeHandle)

proc requestWrite*[T](p: var Plugin, node: PluginNode) =
  requestWrite[T](p, node.nodeHandle)

proc getReadResource*[T](node: PluginNode): lent T =
  assert node.plugin.isSome, "Resource access requires an attached node"
  template plugin: untyped = node.plugin.get[]
  let id = plugin.res_manager.getId(T)

  # resource is valid so this hold
  {.assume: id < plugin.res_manager.resources.len.}
  let resource = plugin.res_manager.resources[id]
  assert resource.readRequests.contains(node.id.slot), "Can't access resources as read."
  result = plugin.res_manager.getResource[:T]()

proc getWriteResource*[T](node: PluginNode): var T =
  assert node.plugin.isSome, "Resource access requires an attached node"
  template plugin: untyped = node.plugin.get[]
  assert getThreadId() == node.threadId,
    "Trying to access a resource outside the system's scheduled execution."
  let id = plugin.res_manager.getId(T)
  
  # resource is valid so this hold
  {.assume: id < plugin.res_manager.resources.len.}
  let resource = plugin.res_manager.resources[id]
  assert resource.writeRequests.contains(node.id.slot), "Can't access resources as write."
  result = plugin.res_manager.getResource[:T]()

proc releaseResource*(n: PluginNode, id: Natural) =
  assert n.plugin.isSome, "Resource release requires an attached node"
  n.plugin.get[].res_manager.resetRequest(id, n.id.slot)

proc releaseResources*(n: PluginNode) =
  assert n.plugin.isSome, "Resource release requires an attached node"
  template p: untyped = n.plugin.get[]
  let nodeIndex = n.id.slot
  try:
    for resourceId in p.res_manager.sysToRes[nodeIndex]:
      p.res_manager.resetRequest(resourceId, nodeIndex)
  except:
    discard

proc mergePlugin*(p1: var Plugin, p2: var Plugin) =
  var
    objectToId = initTable[string, Natural]()
    idMap = initTable[Natural, Natural]()

  for i in 0..<p1.idtonode.len:
    let idx = i
    {.assume: idx < p1.idtonode.len.}
    if p1.idtonode[idx].isSome:
      objectToId[p1.idtonode[idx].get.asKey] = i

  for i in 0..<p2.idtonode.len:
    let idx = i
    {.assume: idx < p2.idtonode.len.}
    if not p2.idtonode[idx].isSome:
      continue
    let node = p2.idtonode[idx].get
    if objectToId.hasKey(node.asKey):
      idMap[i] = objectToId.getOrDefault(node.asKey)
    else:
      idMap[i] = p1.addSystem(node).id.slot

  for i, edges in p2.graph.outedges:
    let idx = i
    {.assume: idx >= 0.}
    if idx < p2.graph.indegrees.len and p2.graph.indegrees[idx] >= 0:
      for edge in edges:
        let idx = idMap.getOrDefault(i)
        let edgeIdx = idMap.getOrDefault(edge.idx)

        {.assume: idx < p1.idtonode.len.}
        let start = p1.idtonode[idx].get.nodeHandle
        {.assume: edgeIdx < p1.idtonode.len.}
        let target = p1.idtonode[edgeIdx].get.nodeHandle
        discard p1.addDependency(start, target)

  p1.res_manager.mergeResourceManager(p2.res_manager, idMap)
  p1.dirty = true

proc computeParallelLevel*(p: var Plugin) =
  if p.graph.indegrees.len == 0:
    p.parallel_cache.setLen(0)
    p.dirty = false
    return

  template graph: untyped = p.graph
  p.res_manager.buildGlobalAccessGraph
  graph.mergeEdgeInto(p.res_manager.cachedGraph)

  let sorted = graph.topo_sort()
  if sorted.len == 0:
    p.parallel_cache.setLen(0)
    p.dirty = false
    return

  var levels = newSeq[int](graph.indegrees.len)
  var maximum = 0
  for i in 0..<sorted.len:
    var maxParentLevel = -1
    let vertex = sorted[i]

    {.assume: vertex >= 0 and vertex < levels.len.}
    for parent in graph.getInedges(vertex):

      # Parent are always processed before children
      {.assume: parent.idx < levels.len.}
      maxParentLevel = max(maxParentLevel, levels[parent.idx])
    levels[vertex] = maxParentLevel + 1
    maximum = max(maximum, levels[vertex])

  p.parallel_cache = newSeq[array[2, seq[int]]](maximum + 1)
  for level in 0..<p.parallel_cache.len:
    p.parallel_cache[level] = [newSeq[int](), newSeq[int]()]

  for i in 0..<sorted.len:
    let nodeIndex = sorted[i]
    if nodeIndex < p.idtonode.len and p.idtonode[nodeIndex].isSome:
      let mainThreadIndex = ord(p.idtonode[nodeIndex].get.localthread)

      # `mainThreadIndex` is comes from a `bool` so this hold 
      {.assume: mainThreadIndex >= 0 and mainThreadIndex <= 1.}

      # Every node has been processed so this old
      {.assume: nodeIndex >= 0 and nodeIndex < levels.len.}
      let levelIdx = levels[nodeIndex]

      {.assume: levelIdx >= 0 and levelIdx < p.parallel_cache.len.}
      p.parallel_cache[levelIdx][mainThreadIndex].add(nodeIndex)

  p.dirty = false

proc newSchedule*(routine: SystemRoutine): Schedule =
  Schedule(routine: routine)

proc addSegment*(schedule: var Schedule, nodes: openArray[NodeHandle],
                 parallel = false) =
  if nodes.len > 0:
    schedule.segments.add ScheduleSegment(nodes: @nodes, parallel: parallel)

proc addNode*(schedule: var Schedule, node: NodeHandle, parallel = false) =
  assert uint32(node.id) > 0 or node.generation > 0,
    "A schedule node handle must be initialized"
  if schedule.segments.len > 0 and
      schedule.segments[^1].parallel == parallel:
    schedule.segments[^1].nodes.add(node)
  else:
    schedule.segments.add ScheduleSegment(nodes: @[node], parallel: parallel)

proc buildSchedule*(p: var Plugin, routine: SystemRoutine): Schedule =
  if p.dirty:
    p.computeParallelLevel()
  result = newSchedule(routine)
  for level in p.parallel_cache:
    var parallelNodes = newSeq[NodeHandle](0)
    for nodeIndex in level[0]:
      let idx = nodeIndex
      {.assume: idx >= 0.}
      parallelNodes.add(p.nodeHandle(idx))
    result.addSegment(parallelNodes, parallel = true)
    var localNodes = newSeq[NodeHandle](0)
    for nodeIndex in level[1]:
      let idx = nodeIndex
      {.assume: idx >= 0.}
      localNodes.add(p.nodeHandle(idx))
    result.addSegment(localNodes, parallel = false)

proc schedule*(p: var Plugin, routine: SystemRoutine): Schedule =
  p.buildSchedule(routine)

proc runScheduledNode(node: PluginNode, routine: SystemRoutine) =
  if not node.isReady:
    node.setStatus(PLUGIN_WAITING)
    return

  node.threadId = getThreadId()
  try:
    let amount = node.getExecAmount
    for _ in 0..<amount:
      routine(node)
    if node.getStatus != PLUGIN_WAITING:
      node.lastTick = getMonoTime().ticks
      node.increaseExecCount(amount)
      node.setExecAmount()
  finally:
    node.threadId = -1
    node.releaseResources()

proc runSynchronous(plugin: var Plugin, schedule: Schedule) =
  for segment in schedule.segments:
    for handle in segment.nodes:
      let node = plugin.getNode(handle)
      runScheduledNode(node, schedule.routine)

proc runParallel(plugin: var Plugin, schedule: Schedule) =
  for segment in schedule.segments:
    if segment.parallel:
      let nodes = plugin.idtonode
      let ids = segment.nodes
      let routine = schedule.routine
      for i in 0 ||< ids.len:
        let idx = i
        {.assume: idx >= 0 and idx < ids.len.}
        let handle = ids[idx]
        assert plugin.isValid(handle), "Parallel schedule contains a stale node handle"
        let nodeIndex = handle.id.slot

        {.assume: nodeIndex < nodes.len.}
        runScheduledNode(nodes[nodeIndex].get, routine)
    else:
      for handle in segment.nodes:
        let node = plugin.getNode(handle)
        runScheduledNode(node, schedule.routine)

include "passive.nim"

proc synchronousScheduler*(): Scheduler =
  Scheduler(run: runSynchronous)

proc parallelScheduler*(): Scheduler =
  Scheduler(run: runParallel)

proc passiveScheduler*(): Scheduler =
  Scheduler(run: runPassive)

proc run*(scheduler: Scheduler, plugin: var Plugin, schedule: Schedule) =
  if scheduler.run == nil:
    assert false, "Scheduler has no execution function"
  if schedule.routine == nil:
    assert false, "Schedule has no system routine"
  scheduler.run(plugin, schedule)

proc execute*(plugin: var Plugin, scheduler: Scheduler, schedule: Schedule) =
  scheduler.run(plugin, schedule)

proc execute*(plugin: var Plugin, scheduler: Scheduler,
              routine: SystemRoutine) =
  scheduler.run(plugin, plugin.schedule(routine))

proc smap*(routine: SystemRoutine, plugin: var Plugin) =
  plugin.execute(synchronousScheduler(), routine)

proc pmap*(routine: SystemRoutine, plugin: var Plugin) =
  plugin.execute(parallelScheduler(), routine)

proc awakeNode(node: PluginNode) = node.awake()
proc updateNode(node: PluginNode) = node.update()
proc shutdownNode(node: PluginNode) = node.shutdown()

proc awake*(plugin: var Plugin) = pmap(awakeNode, plugin)
proc update*(plugin: var Plugin) = pmap(updateNode, plugin)
proc shutdown*(plugin: var Plugin) = pmap(shutdownNode, plugin)
