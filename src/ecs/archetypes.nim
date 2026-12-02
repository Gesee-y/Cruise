# #################################################################################################################################### #
# ################################################## ECS ARCHETYPE GRAPH ############################################################# #
# #################################################################################################################################### #

import std/[assertions, tables]
import sparseset

type
  ArchetypeId = distinct uint16
  ArchetypeNode = object
    id: ArchetypeId
    mask*: ArchetypeMask
    partition: nil TablePartition
    edges: CSparseSet[ArchetypeId] # edges[i] == 0 if no edge when adding the component of id i
    removeEdges: CSparseSet[ArchetypeId] # removeEdges[i] == 0 if no edge when removing the component of id i
    edgeMask: ArchetypeMask
    componentIds: seq[ComponentId]
    lastEdge:int
    lastRemEdge:int
  
  ArchetypeGraph* = object
    ## Structure representing transitions between archetypes adding or removing components
    root: ArchetypeId
    nodes: seq[ArchetypeNode]
    maskToId: Table[ArchetypeMask, uint16]
    requiredComps: CSparseSet[set[ComponentId]]
    lru_active: bool
    lastMask: ArchetypeMask
    lastNode: ArchetypeId
    version: int

template `==`*(a, b: ArchetypeId): bool = uint16(a) == uint16(b)
proc addRequired(m: var ArchetypeMask, comps: set[ComponentId], registry {.byref.}: CSparseSet[set[ComponentId]]) =
  for c in comps:
    if not m.hasComponent(c):
      m.withComponentInPlace(c)
      m.addRequired(registry.getOrDefault(c), registry)

func hasEdge(node: ArchetypeNode, comp: ComponentId): bool =
  comp in node.edges
func hasRemoveEdge(node: ArchetypeNode, comp: ComponentId): bool =
  comp in node.removeEdges

func setEdge(node: ArchetypeNode, comp: ComponentId) =
  let idx = comp shr BIT_DIVIDER
  let bit = comp and BIT_REMAINDER
  node.edgeMask[idx] = node.edgeMask[idx] or (1'u64 shl bit)

func getEdge(node: ArchetypeNode, comp: ComponentId): ArchetypeId  =
  node.edges[comp]

func setEdgePtr(node: var ArchetypeNode, comp: ComponentId, target: ArchetypeId) =
  node.edges[comp] = target

func getRemoveEdge(node: ArchetypeNode, comp: ComponentId): ArchetypeId =
  node.removeEdges[comp]

func setRemoveEdgePtr(node: ArchetypeNode, comp: ComponentId, target: ArchetypeId) =
  node.removeEdges[comp] = target
  
proc setRequired(g: var ArchetypeGraph, comp: ComponentId, req: ComponentId) =
  g.requiredComps[comp].incl(req)

proc isValidMask(g: ArchetypeGraph, m: ArchetypeMask): bool =
  for i in m.getComponents:
    for j in uncheckedBorrow(g.requiredComps[i]):
      if not m.hasComponent(j): return false

  return true

func createNode(graph: var ArchetypeGraph, mask: ArchetypeMask, i:int = -1): ArchetypeId
    {.inline, ensures: uint64(result) < uint64(graph.nodes.len).} =
  check(graph.nodes.len < int(high(uint16)),
    "createNode: archetype count has reached the uint16 maximum (" & $high(uint16) &
    "). Cannot create more archetypes. The ECS supports at most 65 535 distinct " &
    "component combinations.")
  var id = i
  if id < 0:
    id = graph.nodes.len

  var res = ArchetypeNode(
    id: id.ArchetypeId,
    mask: mask,
    partition: nil,
    componentIds: mask.getComponents(),
    lastEdge: -1,
    lastRemEdge: -1,
  )

  assert graph.isValidMask(mask), "Cannot create node because of all components requirement aren't fullfiled."  
  if id >= graph.nodes.len:
    graph.nodes.setLen(id+1)

  # id is either < old graph.nodes.len or graph.nodes was just resized to id + 1
  {.assume: id >= 0 and id < graph.nodes.len.}
  graph.nodes[id] = res
  graph.maskToId[mask] = id.uint16
  graph.version += 1
  result = id.ArchetypeId
  {.assume: uint64(result) < uint64(graph.nodes.len).}

func initArchetypeGraph*(): ArchetypeGraph
    {.ensures: uint64(result.root) < uint64(result.nodes.len).} =
  var emptyMask = default(ArchetypeMask)
  discard result.createNode(emptyMask, 0)
  # Root node 0 was just created by createNode(emptyMask, 0)
  {.assume: uint64(result.root) < uint64(result.nodes.len).}

func addComponent*(graph: var ArchetypeGraph, 
                   node: ArchetypeId, 
                   comp: ComponentId): ArchetypeId {.inline, requires: int(node) < graph.nodes.len.} =
  # Caller passes a valid node ID created by this ArchetypeGraph
  let nodeIdx = node.int
  {.assume: nodeIdx < graph.nodes.len.}
  if graph.nodes[nodeIdx].hasEdge(comp):
    result = getEdge(graph.nodes[nodeIdx], comp)
    return
  
  var newMask = graph.nodes[nodeIdx].mask.withComponent(comp)
  newMask.addRequired(graph.requiredComps[comp], graph.requiredComps)
  
  if newMask in graph.maskToId:
    result = graph.maskToId.getOrDefault(newMask).ArchetypeId
  else:
    result = graph.createNode(newMask).ArchetypeId

  var remNode: uint16 = node.uint16

  if graph.requiredComps[comp].len > 0:
    newMask.withoutComponentInPlace(comp)
    if newMask in graph.maskToId:
      remNode = graph.maskToId.getOrDefault(newMask)
    else:
      remNode = graph.createNode(newMask).uint16
  
  graph.nodes[nodeIdx].setEdgePtr(comp, result)
  graph.nodes[result.int].setRemoveEdgePtr(comp, remNode.ArchetypeId)
  graph.nodes[nodeIdx].lastEdge = comp

func addComponent*(graph: var ArchetypeGraph, 
                   node: ArchetypeId, 
                   comps: openArray[ComponentId]): ArchetypeId {.requires: int(node) < graph.nodes.len.} =
  var res = node
  for id in comps:
    res = graph.addComponent(res, id)

  return res

func removeComponent*(graph: var ArchetypeGraph, 
                      node: ArchetypeId, 
                      comp: ComponentId): ArchetypeId {.inline, requires: int(node) < graph.nodes.len.} =
  # Caller passes a valid node ID created by this ArchetypeGraph
  let nodeIdx = node.int
  if graph.nodes[nodeIdx].mask.hasComponent(comp):
    return node

  if hasRemoveEdge(graph.nodes[nodeIdx], comp):
    result = getRemoveEdge(graph.nodes[nodeIdx], comp)
    graph.nodes[nodeIdx].lastRemEdge = comp
    return
  
  let newMask = graph.nodes[nodeIdx].mask.withoutComponent(comp)
  
  if newMask in graph.maskToId:
    result = graph.maskToId.getOrDefault(newMask).ArchetypeId
  else:
    assert graph.isValidMask(newMask), "Cannot remove components because some still require it."
    result = graph.createNode(newMask)
  
  # node and result are valid indices in graph.nodes
  {.assume: nodeIdx < graph.nodes.len and int(result) < graph.nodes.len.}
  graph.nodes[nodeIdx].setRemoveEdgePtr(comp, result)
  graph.nodes[result.int].setEdgePtr(comp, node)
  graph.nodes[nodeIdx].lastRemEdge = comp

func removeComponent*(graph: var ArchetypeGraph, node: ArchetypeId, comps: openArray[ComponentId]): ArchetypeId =
  var res = node
  for id in comps:
    res = graph.removeComponent(res, id)

  return res

func findArchetype*(graph: var ArchetypeGraph, mask: ArchetypeMask): ArchetypeId =
  if mask in graph.maskToId:
    result = graph.maskToId.getOrDefault(mask).ArchetypeId
    return

  var m = mask
  for c in mask.getComponents():
    m.addRequired(graph.requiredComps[c], graph.requiredComps)
  if m in graph.maskToId:
    result = graph.maskToId.getOrDefault(m).ArchetypeId
    return

  return graph.createNode(m)

func findArchetype*(graph: var ArchetypeGraph, components: openArray[ComponentId]): ArchetypeId =
  let mask = maskOf(components)
  return graph.findArchetype(mask)

func findArchetype*(graph: var ArchetypeGraph, components: openArray[int]): ArchetypeId =
  var mask: ArchetypeMask = default(ArchetypeMask)
  for id in components:
    if id >= 0 and id < MAX_COMPONENTS:
      mask.setBit(id)
  return graph.findArchetype(mask)

func findArchetypeFast*(graph: var ArchetypeGraph, mask: ArchetypeMask): ArchetypeId =
  if graph.lastMask == mask and graph.lru_active:
    result = graph.lastNode
    # LRU cache only stores IDs returned by findArchetype
    {.assume: uint64(result) < uint64(graph.nodes.len).}
    return result
  
  let idPtr = graph.maskToId.getOrDefault(mask, uint16.high)
  graph.lru_active = true
  if idPtr != uint16.high:
    result = idPtr.ArchetypeId
    graph.lastMask = mask
    graph.lastNode = result
    # maskToId only stores IDs of existing nodes in graph.nodes
    {.assume: uint64(result) < uint64(graph.nodes.len).}
  else:
    result = graph.findArchetype(mask)

{.push inline.}

proc setPartition*(node: var ArchetypeNode, partition: TablePartition) =
  node.partition = partition

proc getPartition*(node: ArchetypeNode): nil TablePartition =
  node.partition

func getMask*(node: ArchetypeNode): ArchetypeMask =
  node.mask

func getComponentIds*(node: ArchetypeNode): seq[ComponentId] =
  node.componentIds

func componentCount*(node: ArchetypeNode): int =
  node.componentIds.len

func nodeCount*(graph: ArchetypeGraph): int =
  graph.nodes.len

func getNode*(graph: ArchetypeGraph, id: uint16): ArchetypeNode =
  # Caller passes a valid node ID created by this ArchetypeGraph
  {.assume: uint64(id) < uint64(graph.nodes.len).}
  graph.nodes[id]

{.pop.}

proc `$`*(mask: ArchetypeMask): string =
  result = "{"
  let comps = mask.getComponents()
  for i, comp in comps:
    if i > 0:
      result.add(", ")
    result.add($comp)
  result.add("}")

proc `$`*(node: ArchetypeNode): string =
  "Node[" & $node.id.uint16 & "]" & $node.mask

iterator archetypes*(graph: ArchetypeGraph): ArchetypeNode =
  for i, node in uncheckedBorrow(graph).nodes:
    if node.id.int > 0 or i == 0:
      yield node

proc warmupTransitions*(graph: var ArchetypeGraph, 
                        baseComponents: openArray[ComponentId],
                        transitionComponents: openArray[ComponentId]) =
  var baseNode = graph.findArchetype(baseComponents)
  for comp in transitionComponents:
    discard graph.addComponent(baseNode, comp)

