############################################################################################################################
#################################################### RESOURCES DAG #########################################################
############################################################################################################################

type
  PluginResource* = object
    data: pointer
    readRequests: BitSet   # sys ids who read this resource
    writeRequests: BitSet  # sys ids who write this resource
    isWriteRequested: int
    isReadRequested: int
    dirty: bool
    cachedGraph: DiGraph

  PResourceManager* = object
    resources*: seq[PluginResource]
    maxRequestId: int
    cachedGraph: DiGraph
    toId:Table[string, seq[Natural]]
    sysToRes: Table[Natural, seq[Natural]]
    dirty: bool
    inited: bool

proc newPluginResource[T](obj: T): PluginResource =
  result = PluginResource(data: cast[pointer](obj))

proc hasSys(s: seq[bool], sys:Natural): bool {.requires: sys < s.len.} =
  s[sys]

proc hasSys(s: var seq[bool], sys:Natural): bool {.requires: sys < s.len.} =
  s[sys].load()

proc anySet(s: seq[bool]): bool =
  for b in s:
    if b:
      return true

  return false

proc anySet(s: var seq[bool]): bool =
  for b in s.mitems():
    if b.load():
      return true

  return false

proc addResource*[T](manager: var PResourceManager, obj: T): int =
  let id = manager.resources.len
  manager.resources.add(newPluginResource(obj))
  manager.dirty = true

  try:
    manager.toId[$T].add(id)
  except:
    manager.toId[$T] = @[Natural(id)]

  return id

proc getId[T](m:PResourceManager, t:typedesc[T], i: int = 0): int =
  m.toId[$T][i]

proc getResourceFromId*[T](manager: PResourceManager, id: int): T =
  return cast[T](manager.resources[id].data)

proc getResource*[T](manager: var PResourceManager, i:int=0): T =
  let id = manager.toId[$T][i]
  return cast[T](manager.resources[id].data)

proc resetRequest(res: var PluginResource, sys: Natural) =
  if sys in res.writeRequests: discard res.isWriteRequested.fetchSub(1)
  if sys in res.readRequests: discard res.isReadRequested.fetchSub(1)

proc resetRequest(manager: var PResourceManager, res: Natural, sys: Natural) =
  assert res < manager.resources.len
  {.assume: res < manager.resources.len.}
  resetRequest(manager.resources[res], sys)

proc addReadRequest*(manager: var PResourceManager, sys: Natural, id: Natural)
    {.requires: id < manager.resources.len.} =
  # A sys cannot read and write the same resource
  assert not manager.resources[id].writeRequests.contains(sys),
    "sys " & $sys & " already has a write request on resource " & $id
  if sys in manager.resources[id].readRequests: return

  if sys > manager.maxRequestId:
    manager.maxRequestId = sys

  try:
    manager.sysToRes[sys].add(id)
  except:
    manager.sysToRes[sys] = @[id]


  # For some reason this is needed
  {.assume: id < manager.resources.len.}
  manager.resources[id].dirty = true
  manager.dirty = true
  {.assume: id < manager.resources.len.}
  manager.resources[id].readRequests.incl sys

proc addReadRequest*[T](manager: var PResourceManager, sys: Natural) =
  let ids = manager.toId.getOrDefault($T)
  assert ids.len > 0, "Resource of type `" & $T & "` is not registered"
  let id = ids[0]
  assert id < manager.resources.len, "Invalid resource id"
  manager.addReadRequest(sys, id)

proc addWriteRequest*(manager: var PResourceManager, sys, id: Natural)
    {.requires: id < manager.resources.len.} =
  # A sys cannot read and write the same resource
  assert not manager.resources[id].readRequests.contains(sys),
    "sys " & $sys & " already has a read request on resource " & $id
  if sys in manager.resources[id].writeRequests: return

  if sys > manager.maxRequestId:
    manager.maxRequestId = sys

  try:
    manager.sysToRes[sys].add(id)
  except:
    manager.sysToRes[sys] = @[id]
  {.assume: id < manager.resources.len.}
  manager.resources[id].dirty = true
  manager.dirty = true
  {.assume: id < manager.resources.len.}
  manager.resources[id].writeRequests.incl sys

proc addWriteRequest*[T](manager: var PResourceManager, sys: Natural) =
  let ids = manager.toId.getOrDefault($T)
  assert ids.len > 0, "Resource of type `" & $T & "` is not registered"
  let id = ids[0]
  assert id < manager.resources.len, "Invalid resource id"
  manager.addWriteRequest(sys, id)

# ------------------------------------------------------------
# Build the access graph for a single resource.
#
# Rules:
#   - writer -> all other writers   (W/W conflict: must be sequential)
#   - writer -> all readers         (W/R conflict: must be sequential)
#   - reader -> all writers         (R/W conflict: must be sequential)
#   - reader <-> reader             (no conflict: parallel allowed, no edge)
#
# The direction of the edge encodes execution order (u must run before v).
# When both orderings would create a cycle (e.g. two writers with no prior
# ordering), add_edge will refuse the second direction; the caller should
# enforce an explicit ordering via a scheduler pass afterward.
# ------------------------------------------------------------
proc buildAccessGraph(res: var PluginResource) =
  if not res.dirty: return
  # Collect the total number of systems involved to size the graph.
  # We work with sys IDs directly as node indices, so we need a graph
  # large enough to hold the largest sys id.

  let maxId = max(res.readRequests.max, res.writeRequests.max)
  let initialNodes = max(0, maxId + 1)
  res.cachedGraph = newGraph(initialNodes)

  # Writers conflict with everyone else (readers and other writers).
  for w in res.writeRequests:
    # w -> every other writer (sequential ordering between writers)
    for w2 in res.writeRequests:
      if w == w2: continue
      # BitSet iteration yields nonnegative bit indices; the assertion keeps
      # malformed bitset data from becoming a graph vertex.
      assert w >= 0 and w2 >= 0
      discard res.cachedGraph.add_edge(Natural(w), Natural(w2))

    # w -> every reader
    for r in res.readRequests:
      assert w >= 0 and r >= 0
      discard res.cachedGraph.add_edge(Natural(w), Natural(r))

# Build and merge access graphs for ALL resources into one global graph
# that encodes which systems can run in parallel across all resources.
proc buildGlobalAccessGraph(manager: var PResourceManager) =
  if not manager.dirty and manager.inited: return
  let initialNodes = max(0, manager.maxRequestId + 1)
  var result = newGraph(initialNodes)
  for i in 0..<manager.resources.len:
    buildAccessGraph(manager.resources[i])
    result.mergeEdgeInto(manager.resources[i].cachedGraph)

  manager.inited = true
  manager.dirty = false
  manager.cachedGraph = result

proc getAccessGraph(res: var PluginResource): DiGraph =
  if res.dirty:
    res.buildAccessGraph
    res.dirty = false

  return res.cachedGraph

proc mergeResourceManager*(p1, p2: var PResourceManager, idmap: Table[Natural, Natural]) =
  for t, resourceIds in p2.toId:
    if t notin p1.toId:
      p1.toId[t] = newSeq[Natural]()

    for i in 0..<resourceIds.len:
      let resIdx = resourceIds[i]

      {.assume: resIdx < p2.resources.len.}
      var resource = p2.resources[resIdx]

      # Remap read requests
      var newReadRequests = newBitSet()
      for i in resource.readRequests:
        let idx = i
        {.assume: idx >= 0.}
        if idx in idmap:
          newReadRequests.incl(idmap.getOrDefault(idx))
      resource.readRequests = newReadRequests

      # Remap write requests
      var newWriteRequests = newBitSet()
      for i in resource.writeRequests:
        let idx = i
        {.assume: idx >= 0.}
        if idx in idmap:
          newWriteRequests.incl(idmap.getOrDefault(idx))
      resource.writeRequests = newWriteRequests

      resource.dirty = true

      try:
        p1.toId[t].add(p1.resources.len)
      except:
        p1.toId[t] = @[Natural(p1.resources.len)]
      p1.resources.add(resource)

    p1.dirty = true
