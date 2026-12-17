# Operations and scheduling API for plugins.

func isinitialized*(s: PluginNode): bool = s.getStatus == PLUGIN_OK
func isuninitialized*(s: PluginNode): bool = s.getStatus == PLUGIN_OFF
func isDeprecated*(s: PluginNode): bool = s.getStatus == PLUGIN_DEPRECATED
func isWaiting*(s: PluginNode): bool = s.getStatus == PLUGIN_WAITING
func hasFailed*(s: PluginNode): bool = s.getStatus == PLUGIN_ERR

func getLastError*(s: PluginNode): CatchableError = s.lasterr
proc setLastErr*(s: PluginNode, e: CatchableError) = s.lasterr = e

proc hasFailedDeps*(s: PluginNode): bool =
  for _, dependency in s.deps.pairs:
    if dependency.hasFailed:
      return true

proc hasWaitingDeps*(s: PluginNode): bool =
  for _, dependency in s.deps.pairs:
    if dependency.isWaiting:
      return true

proc hasUninitializedDeps*(s: PluginNode): bool =
  for _, dependency in s.deps.pairs:
    if dependency.isuninitialized:
      return true

proc hasAllDepsInitialized*(s: PluginNode): bool =
  for _, dependency in s.deps.pairs:
    if not dependency.isinitialized:
      return false
  true

proc isResourcesAvailable*(n: PluginNode): bool =
  let p = n.plugin
  for resourceId in p.res_manager.sysToRes[n.id]:
    if p.res_manager.resources[resourceId].isWriteRequested.load > 0:
      return false
  true

proc getDependency*[T](n: PluginNode): T =
  let key = $T
  if not n.deps.hasKey(key):
    raise newException(OSError, "Dependency " & key & " not found in node")
  T(n.deps[key])

proc getNodeid*(p: Plugin, key: string): int =
  for i, node in p.idtonode:
    if node != nil and $node.getObject.typeof == key:
      return i
  -1

proc addSystem*(p: var Plugin, obj: PluginNode): int =
  var id = -1
  for i, node in p.idtonode:
    if node != nil and node.asKey == obj.asKey:
      id = i
      break

  if id < 0:
    id = add_vertex(p.graph)
    if id >= p.idtonode.len:
      p.idtonode.setLen(id + 1)
    p.idtonode[id] = obj
    obj.id = id
    p.dirty = true
    obj.plugin = p

  if id > p.res_manager.maxRequestId:
    p.res_manager.maxRequestId = id
  id

proc remSystem*(p: var Plugin, id: int) =
  if id >= p.idtonode.len or p.idtonode[id] == nil:
    return

  rem_vertex(p.graph, id)
  p.idtonode[id] = nil
  p.dirty = true

  for resource in p.res_manager.resources.mitems:
    resource.dirty = resource.readRequests.contains(id) or
      resource.writeRequests.contains(id)
    resource.readRequests.excl id

proc addDependency*(p: var Plugin, start, target: int): bool =
  if add_edge(p.graph, start, target):
    let parent = p.idtonode[start]
    let child = p.idtonode[target]
    child.deps[parent.asKey] = parent
    p.dirty = true
    return true
  false

proc remDependency*(p: var Plugin, start, target: int) =
  if rem_edge(p.graph, start, target):
    p.idtonode[target].deps.del(p.idtonode[start].asKey)
    p.dirty = true

proc addResource*[T](p: var Plugin, obj: T): int =
  p.res_manager.addResource(obj)

proc getReadResource*[T](node: PluginNode): lent T =
  let id = node.plugin.res_manager.getId(T)
  let resource = node.plugin.res_manager.resources[id]
  if not resource.readRequests.contains(node.id):
    raise newException(ValueError, "Can't access resources as read.")
  result = node.plugin.res_manager.getResource[:T]()

proc getWriteResource*[T](node: PluginNode): var T =
  let plugin = node.plugin
  doAssert getThreadId() == node.threadId,
    "Trying to access a resource outside the system's scheduled execution."
  let id = plugin.res_manager.getId(T)
  let resource = plugin.res_manager.resources[id]
  if not resource.writeRequests.contains(node.id):
    raise newException(ValueError, "Can't access resources as write.")
  result = plugin.res_manager.getResource[:T]()

proc releaseResource*(n: PluginNode, id: int) =
  n.plugin.res_manager.resources[id].resetRequest(n.id)

proc releaseResources*(n: PluginNode) =
  let p = n.plugin
  if n.id in p.res_manager.sysToRes:
    for resourceId in p.res_manager.sysToRes[n.id]:
      p.res_manager.resources[resourceId].resetRequest(n.id)

proc mergePlugin*(p1: var Plugin, p2: var Plugin) =
  var
    objectToId: Table[string, int]
    idMap: Table[int, int]

  for i, node in p1.idtonode:
    if node != nil:
      objectToId[node.asKey] = i

  for i, node in p2.idtonode:
    if node == nil:
      continue
    if objectToId.hasKey(node.asKey):
      idMap[i] = objectToId[node.asKey]
    else:
      idMap[i] = p1.addSystem(node)

  for i, edges in p2.graph.outedges:
    if i < p2.graph.indegrees.len and p2.graph.indegrees[i] >= 0:
      for edge in edges:
        discard p1.addDependency(idMap[i], idMap[edge.idx])

  p1.res_manager.mergeResourceManager(p2.res_manager, idMap)
  p1.dirty = true

proc computeParallelLevel*(p: var Plugin) =
  if p.graph.indegrees.len == 0:
    p.parallel_cache.setLen(0)
    p.dirty = false
    return

  var graph = p.graph
  p.res_manager.buildGlobalAccessGraph
  graph.mergeEdgeInto(p.res_manager.cachedGraph)

  let sorted = graph.topo_sort()
  if sorted.len == 0:
    p.parallel_cache.setLen(0)
    p.dirty = false
    return

  var levels = newSeq[int](graph.indegrees.len)
  var maximum = 0
  for vertex in sorted:
    var maxParentLevel = -1
    for parent in graph.inedges[vertex]:
      maxParentLevel = max(maxParentLevel, levels[parent.idx])
    levels[vertex] = maxParentLevel + 1
    maximum = max(maximum, levels[vertex])

  var result = newSeq[array[2, seq[int]]](maximum + 1)
  for level in 0..maximum:
    result[level] = [newSeq[int](), newSeq[int]()]

  for vertex in sorted:
    if vertex < p.idtonode.len and p.idtonode[vertex] != nil:
      let mainThreadIndex = ord(p.idtonode[vertex].localthread)
      result[levels[vertex]][mainThreadIndex].add(vertex)

  p.parallel_cache = result
  p.dirty = false

proc newSchedule*(routine: SystemRoutine): Schedule =
  Schedule(routine: routine)

proc addSegment*(schedule: var Schedule, nodes: openArray[int],
                 parallel = false) =
  if nodes.len > 0:
    schedule.segments.add ScheduleSegment(nodes: @nodes, parallel: parallel)

proc addNode*(schedule: var Schedule, nodeId: int, parallel = false) =
  doAssert nodeId >= 0, "A schedule node ID must be non-negative"
  if schedule.segments.len > 0 and
      schedule.segments[^1].parallel == parallel:
    schedule.segments[^1].nodes.add(nodeId)
  else:
    schedule.segments.add ScheduleSegment(nodes: @[nodeId], parallel: parallel)

proc buildSchedule*(p: var Plugin, routine: SystemRoutine): Schedule =
  if p.dirty:
    p.computeParallelLevel()
  result = newSchedule(routine)
  for level in p.parallel_cache:
    result.addSegment(level[0], parallel = true)
    result.addSegment(level[1], parallel = false)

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
  except CatchableError as error:
    node.setLastErr(error[])
    node.setStatus(PLUGIN_ERR)
  finally:
    node.threadId = -1
    node.releaseResources()

proc runSynchronous(plugin: var Plugin, schedule: Schedule) =
  for segment in schedule.segments:
    for nodeId in segment.nodes:
      if nodeId >= 0 and nodeId < plugin.idtonode.len:
        let node = plugin.idtonode[nodeId]
        if node != nil:
          runScheduledNode(node, schedule.routine)

proc runParallel(plugin: var Plugin, schedule: Schedule) =
  for segment in schedule.segments:
    if segment.parallel:
      let nodes = plugin.idtonode
      let ids = segment.nodes
      let routine = schedule.routine
      when defined(nimony):
        for i in 0 ||< ids.len:
          let nodeId = ids[i]
          if nodeId >= 0 and nodeId < nodes.len and nodes[nodeId] != nil:
            runScheduledNode(nodes[nodeId], routine)
      else:
        for i in 0..<ids.len:
          let nodeId = ids[i]
          if nodeId >= 0 and nodeId < nodes.len and nodes[nodeId] != nil:
            runScheduledNode(nodes[nodeId], routine)
    else:
      for nodeId in segment.nodes:
        if nodeId >= 0 and nodeId < plugin.idtonode.len:
          let node = plugin.idtonode[nodeId]
          if node != nil:
            runScheduledNode(node, schedule.routine)

proc synchronousScheduler*(): Scheduler =
  Scheduler(run: runSynchronous)

proc parallelScheduler*(): Scheduler =
  Scheduler(run: runParallel)

proc run*(scheduler: Scheduler, plugin: var Plugin, schedule: Schedule) =
  if scheduler.run == nil:
    raise newException(ValueError, "Scheduler has no execution function")
  if schedule.routine == nil:
    raise newException(ValueError, "Schedule has no system routine")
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

proc awake*(plugin: var Plugin) = plugin.pmap(awakeNode)
proc update*(plugin: var Plugin) = plugin.pmap(updateNode)
proc shutdown*(plugin: var Plugin) = plugin.pmap(shutdownNode)
