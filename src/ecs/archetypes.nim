# #################################################################################################################################### #
# ################################################## ECS ARCHETYPE GRAPH ############################################################# #
# #################################################################################################################################### #

import std/[assertions, tables]
import sparseset

type
  ArchetypeNode = object
    id: uint16
    mask*: ArchetypeMask
    partition: nil TablePartition
    edges: CSparseSet[int] # edges[i] == 0 if no edge when adding the component of id i
    removeEdges: CSparseSet[int] # removeEdges[i] == 0 if no edge when removing the component of id i
    edgeMask: ArchetypeMask
    componentIds: seq[ComponentId]
    lastEdge:int
    lastRemEdge:int
  
  ArchetypeGraph* = ref object
    ## Structure representing transitions between archetypes adding or removing components
    root: uint16
    nodes: seq[ArchetypeNode]
    maskToId: Table[ArchetypeMask, uint16]
    requiredComps: CSparseSet[set[ComponentId]]
    lru_active: bool
    lastMask: ArchetypeMask
    lastNode: uint16
    version: int

proc addRequired(m: var ArchetypeMask, comps: set[ComponentId], registry {.byref.}: CSparseSet[set[ComponentId]]) =
  for c in comps:
    if not m.hasComponent(c):
      m.withComponentInPlace(c)
      m.addRequired(registry.getOrDefault(c), registry)

template hasEdge(node: ArchetypeNode, comp: ComponentId): bool =
  comp in node.edges

template setEdge(node: ArchetypeNode, comp: ComponentId) =
  let idx = comp shr BIT_DIVIDER
  let bit = comp and BIT_REMAINDER
  node.edgeMask[idx] = node.edgeMask[idx] or (1'u64 shl bit)

template getEdge(node: ArchetypeNode, comp: ComponentId): ComponentId  =
  node.edges[comp]

template setEdgePtr(node: var ArchetypeNode, comp: ComponentId, target: uint16) =
  node.edges[comp] = target.int

template getRemoveEdge(node: ArchetypeNode, comp: ComponentId): ComponentId =
  node.removeEdges[comp]

template setRemoveEdgePtr(node: ArchetypeNode, comp: ComponentId, target: uint16) =
  node.removeEdges[comp] = target.int
  
proc setRequired(g: var ArchetypeGraph, comp: ComponentId, req: ComponentId) =
  g.requiredComps[comp].incl(req)

proc isValidMask(g: ArchetypeGraph, m: ArchetypeMask): bool =
  for i in m.getComponents:
    for j in uncheckedBorrow(g.requiredComps[i]):
      if not m.hasComponent(j): return false

  return true

proc createNode(graph: var ArchetypeGraph, mask: ArchetypeMask, i:int = -1): uint16 {.inline.} =
  check(graph.nodes.len < int(high(uint16)),
    "createNode: archetype count has reached the uint16 maximum (" & $high(uint16) &
    "). Cannot create more archetypes. The ECS supports at most 65 535 distinct " &
    "component combinations.")
  var id = i
  if id < 0:
    id = graph.nodes.len

  var res = ArchetypeNode(
    id: id.uint16,
    mask: mask,
    partition: nil,
    componentIds: mask.getComponents(),
    lastEdge: -1,
    lastRemEdge: -1,
  )

  assert graph.isValidMask(mask), "Cannot create node because of all components requirement aren't fullfiled."

  for i in 0..<MAX_COMPONENTS:
    res.edges[i] = -1
    res.removeEdges[i] = -1
  
  if id >= graph.nodes.len:
    graph.nodes.setLen(id+1)

  graph.nodes[id] = res
  graph.maskToId[mask] = id.uint16
  graph.version += 1
  id.uint16

proc initArchetypeGraph*(): ArchetypeGraph =
  var emptyMask = default(ArchetypeMask)
  new(result)
  discard result.createNode(emptyMask, 0)

proc addComponent*(graph: var ArchetypeGraph, 
                   node: uint16, 
                   comp: ComponentId): uint16 {.inline.} =
  if graph.nodes[node].hasEdge(comp):
    return getEdge(graph.nodes[node], comp).uint16
  
  var newMask = graph.nodes[node].mask.withComponent(comp)
  newMask.addRequired(graph.requiredComps[comp], graph.requiredComps)
  
  if newMask in graph.maskToId:
    result = graph.maskToId.getOrDefault(newMask)
  else:
    result = graph.createNode(newMask)

  var remNode: uint16 = node

  if graph.requiredComps[comp].len > 0:
    newMask.withoutComponentInPlace(comp)
    if newMask in graph.maskToId:
      remNode = graph.maskToId.getOrDefault(newMask)
    else:
      remNode = graph.createNode(newMask)
  
  graph.nodes[node].setEdgePtr(comp, result)
  graph.nodes[result].setRemoveEdgePtr(comp, remNode)
  graph.nodes[node].lastEdge = comp

proc addComponent*(graph: var ArchetypeGraph, 
                   node: uint16, 
                   comps: openArray[ComponentId]): uint16 =
  var res = node
  for id in comps:
    res = graph.addComponent(res, id)

  return res

proc removeComponent*(graph: var ArchetypeGraph, 
                      node: uint16, 
                      comp: ComponentId): uint16 {.inline.} =
  checkWarn(graph.nodes[node].mask.hasComponent(comp),
    "removeComponent: archetype id=" & $node &
    " does not have component ID=" & $comp &
    ". Removing a non-existent component is a no-op migration " &
    "and may indicate a logic error in the calling code.")
  let res = getRemoveEdge(graph.nodes[node], comp)
  if res > 0:
    result = res.uint16
    graph.nodes[node].lastRemEdge = comp
    return result
  
  let newMask = graph.nodes[node].mask.withoutComponent(comp)
  
  if newMask in graph.maskToId:
    result = graph.maskToId.getOrDefault(newMask)
  else:
    assert graph.isValidMask(newMask), "Cannot remove components because some still require it."
    result = graph.createNode(newMask)
  
  graph.nodes[node].setRemoveEdgePtr(comp, result)
  graph.nodes[result].setEdgePtr(comp, node)
  graph.nodes[node].lastRemEdge = comp

proc removeComponent*(graph: var ArchetypeGraph, 
                   node: uint16, 
                   comps: openArray[ComponentId]): uint16 =
  var res = node
  for id in comps:
    res = graph.removeComponent(res, id)

  return res

proc findArchetype*(graph: var ArchetypeGraph, 
                    mask: ArchetypeMask): uint16 =
  if mask in graph.maskToId:
    return graph.maskToId.getOrDefault(mask)

  var m = mask
  for c in mask.getComponents():
    m.addRequired(graph.requiredComps[c], graph.requiredComps)
  if m in graph.maskToId:
    return graph.maskToId.getOrDefault(m)

  return graph.createNode(m)

proc findArchetype*(graph: var ArchetypeGraph, 
                    components: openArray[ComponentId]): uint16 =
  let mask = maskOf(components)
  return graph.findArchetype(mask)

proc findArchetype*(graph: var ArchetypeGraph, 
                    components: openArray[int]): uint16 =
  var mask: ArchetypeMask = default(ArchetypeMask)
  for id in components:
    if id >= 0 and id < MAX_COMPONENTS:
      mask.setBit(id)
  return graph.findArchetype(mask)

proc findArchetypeFast*(graph: var ArchetypeGraph, 
                        mask: ArchetypeMask): uint16 {.inline.} =
  if graph.lastMask == mask and graph.lru_active:
    return graph.lastNode
  
  let idPtr = graph.maskToId.getOrDefault(mask, uint16.high)
  graph.lru_active = true
  if idPtr != uint16.high:
    result = idPtr
    graph.lastMask = mask
    graph.lastNode = result
  else:
    result = graph.findArchetype(mask)

{.push inline.}

proc setPartition*(node: var ArchetypeNode, partition: TablePartition) =
  node.partition = partition

proc getPartition*(node: ArchetypeNode): nil TablePartition =
  node.partition

proc getMask*(node: ArchetypeNode): ArchetypeMask =
  node.mask

proc getComponentIds*(node: ArchetypeNode): seq[ComponentId] =
  node.componentIds

proc componentCount*(node: ArchetypeNode): int =
  node.componentIds.len

proc nodeCount*(graph: ArchetypeGraph): int =
  graph.nodes.len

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
  "Node[" & $node.id & "]" & $node.mask

iterator archetypes*(graph: ArchetypeGraph): ArchetypeNode =
  for i, node in uncheckedBorrow(graph).nodes:
    if node.id > 0 or i == 0:
      yield node

proc warmupTransitions*(graph: var ArchetypeGraph, 
                        baseComponents: openArray[ComponentId],
                        transitionComponents: openArray[ComponentId]) =
  var baseNode = graph.findArchetype(baseComponents)
  for comp in transitionComponents:
    discard graph.addComponent(baseNode, comp)

