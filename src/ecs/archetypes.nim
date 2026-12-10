# #################################################################################################################################### #
# ################################################## ECS ARCHETYPE GRAPH ############################################################# #
# #################################################################################################################################### #

import std/assertions
import sparseset, constants, mask, checks

{.feature: "staticContracts".}

type
  ArchetypeTrieNode = object
    mask: ArchetypeMask
    id: ArchetypeId
    branchBit: int
    children: array[2, int]
    isLeaf: bool

  ArchetypeNode* = object
    id*: ArchetypeId
    mask*: ArchetypeMask
    partition*: nil TablePartition
    edges: CSparseSet[ArchetypeId] # edges[i] == 0 if no edge when adding the component of id i
    removeEdges: CSparseSet[ArchetypeId] # removeEdges[i] == 0 if no edge when removing the component of id i
    edgeMask: ArchetypeMask
    componentIds*: seq[ComponentId]
    lastEdge:int
    lastRemEdge:int
  
  ArchetypeGraph* = object
    ## Structure representing transitions between archetypes adding or removing components
    root*: ArchetypeId
    nodes*: seq[ArchetypeNode]
    trieNodes: seq[ArchetypeTrieNode]
    trieRoot: int
    hasTrieRoot: bool
    requiredComps*: CSparseSet[set[ComponentId]]
    lru_active: bool
    lastMask: ArchetypeMask
    lastNode: ArchetypeId
    version*: int

func maskBit(mask: ArchetypeMask, bitIndex: int): bool =
  let layer = bitIndex shr BIT_DIVIDER
  let bit = bitIndex and BIT_REMAINDER
  (mask[layer] and (1'u shl bit)) != 0

func findTrieLeaf(graph: ArchetypeGraph, mask: ArchetypeMask): int =
  result = graph.trieRoot
  while not graph.trieNodes[result].isLeaf:
    let direction = ord(mask.maskBit(graph.trieNodes[result].branchBit))
    result = graph.trieNodes[result].children[direction]

func tryFindArchetype(
  graph: ArchetypeGraph,
  mask: ArchetypeMask,
  id: var ArchetypeId
): bool =
  if not graph.hasTrieRoot:
    return false

  let leafIndex = graph.findTrieLeaf(mask)
  let leaf = graph.trieNodes[leafIndex]
  if leaf.mask != mask:
    return false

  id = leaf.id
  true

func firstDifferentBit(a, b: ArchetypeMask): int =
  for bitIndex in 0..<MAX_COMPONENTS:
    if a.maskBit(bitIndex) != b.maskBit(bitIndex):
      return bitIndex
  -1

func insertTrie(graph: var ArchetypeGraph, mask: ArchetypeMask, id: ArchetypeId) =
  if not graph.hasTrieRoot:
    graph.trieRoot = graph.trieNodes.len
    graph.trieNodes.add(ArchetypeTrieNode(mask: mask, id: id, isLeaf: true))
    graph.hasTrieRoot = true
    return

  var existingId = default(ArchetypeId)
  if graph.tryFindArchetype(mask, existingId):
    assert existingId == id
    return

  let leafIndex = graph.findTrieLeaf(mask)
  let branchBit = firstDifferentBit(mask, graph.trieNodes[leafIndex].mask)
  assert branchBit >= 0

  let newLeafIndex = graph.trieNodes.len
  graph.trieNodes.add(ArchetypeTrieNode(mask: mask, id: id, isLeaf: true))

  var parentIndex = -1
  var subtreeIndex = graph.trieRoot
  while not graph.trieNodes[subtreeIndex].isLeaf and
      graph.trieNodes[subtreeIndex].branchBit < branchBit:
    parentIndex = subtreeIndex
    let direction = ord(mask.maskBit(graph.trieNodes[subtreeIndex].branchBit))
    subtreeIndex = graph.trieNodes[subtreeIndex].children[direction]

  var branch = ArchetypeTrieNode(branchBit: branchBit)
  let direction = ord(mask.maskBit(branchBit))
  branch.children[direction] = newLeafIndex
  branch.children[1 - direction] = subtreeIndex
  let branchIndex = graph.trieNodes.len
  graph.trieNodes.add(branch)

  if parentIndex < 0:
    graph.trieRoot = branchIndex
  else:
    let parentDirection = ord(mask.maskBit(graph.trieNodes[parentIndex].branchBit))
    graph.trieNodes[parentIndex].children[parentDirection] = branchIndex

func addRequired(m: var ArchetypeMask, comps: set[ComponentId], registry {.byref.}: CSparseSet[set[ComponentId]]) =
  for c in comps:
    if not m.hasComponent(c):
      m.withComponentInPlace(c)
      m.addRequired(registry.getOrDefault(c), registry)

func hasEdge(node: ArchetypeNode, comp: ComponentId): bool =
  comp in node.edges
func hasRemoveEdge(node: ArchetypeNode, comp: ComponentId): bool =
  comp in node.removeEdges

func setEdge(node: var ArchetypeNode, comp: ComponentId) =
  let idx = comp shr BIT_DIVIDER
  let bit = comp and BIT_REMAINDER
  node.edgeMask[idx] = node.edgeMask[idx] or (1'u shl bit.uint)

func getEdge(node: ArchetypeNode, comp: ComponentId): ArchetypeId =
  node.edges.getOrDefault(comp.int)

func setEdgePtr(node: var ArchetypeNode, comp: ComponentId, target: ArchetypeId) =
  node.edges[comp] = target

func getRemoveEdge(node: ArchetypeNode, comp: ComponentId): ArchetypeId =
  node.removeEdges.getOrDefault(comp.int)

func setRemoveEdgePtr(node: var ArchetypeNode, comp: ComponentId, target: ArchetypeId) =
  node.removeEdges[comp] = target
  
func setRequired(g: var ArchetypeGraph, comp: ComponentId, req: ComponentId) =
  var reqs = g.requiredComps.getOrDefault(comp.int)
  reqs.incl(req)
  g.requiredComps[comp] = reqs

func isValidMask(g: ArchetypeGraph, m: ArchetypeMask): bool =
  for i in m.getComponents:
    for j in g.requiredComps.getOrDefault(i.int):
      if not m.hasComponent(j): return false

  return true

func createNode(graph: var ArchetypeGraph, mask: ArchetypeMask, i:int = -1): ArchetypeId {.inline.} =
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
  graph.insertTrie(mask, id.ArchetypeId)
  graph.version += 1
  result = id.ArchetypeId

func initArchetypeGraph*(): ArchetypeGraph =
  result = ArchetypeGraph()
  var emptyMask = default(ArchetypeMask)
  discard result.createNode(emptyMask, 0)

func addComponent*(graph: var ArchetypeGraph, 
                   node: ArchetypeId, 
                   comp: ComponentId): ArchetypeId {.inline.} =
  result = default(ArchetypeId)
  # ArchetypeId is assumed valid within this ArchetypeGraph
  let nodeIdx = node.int
  {.assume: nodeIdx >= 0 and nodeIdx < graph.nodes.len.}
  if graph.nodes[nodeIdx].hasEdge(comp):
    result = getEdge(graph.nodes[nodeIdx], comp)
    return
  
  var newMask = graph.nodes[nodeIdx].mask.withComponent(comp)
  let reqs = graph.requiredComps.getOrDefault(comp.int)
  newMask.addRequired(reqs, graph.requiredComps)
  
  if not graph.tryFindArchetype(newMask, result):
    result = graph.createNode(newMask).ArchetypeId

  var remNode: uint16 = node.uint16

  if reqs.len > 0:
    newMask.withoutComponentInPlace(comp)
    var requiredBase = default(ArchetypeId)
    if graph.tryFindArchetype(newMask, requiredBase):
      remNode = requiredBase.uint16
    else:
      remNode = graph.createNode(newMask).uint16
  
  # nodeIdx and result are valid indices in graph.nodes
  {.assume: nodeIdx >= 0 and nodeIdx < graph.nodes.len and result.int >= 0 and result.int < graph.nodes.len.}
  graph.nodes[nodeIdx].setEdgePtr(comp, result)
  graph.nodes[result.int].setRemoveEdgePtr(comp, remNode.ArchetypeId)
  graph.nodes[nodeIdx].lastEdge = comp

func addComponent*(graph: var ArchetypeGraph, 
                   node: ArchetypeId, 
                   comps: openArray[ComponentId]): ArchetypeId =
  var res = node
  for id in comps:
    res = graph.addComponent(res, id)

  return res

func removeComponent*(graph: var ArchetypeGraph, 
                      node: ArchetypeId, 
                      comp: ComponentId): ArchetypeId {.inline.} =
  result = default(ArchetypeId)
  # ArchetypeId is assumed valid within this ArchetypeGraph
  let nodeIdx = node.int
  {.assume: nodeIdx >= 0 and nodeIdx < graph.nodes.len.}
  if not graph.nodes[nodeIdx].mask.hasComponent(comp):
    return node

  if hasRemoveEdge(graph.nodes[nodeIdx], comp):
    result = getRemoveEdge(graph.nodes[nodeIdx], comp)
    graph.nodes[nodeIdx].lastRemEdge = comp
    return
  
  let newMask = graph.nodes[nodeIdx].mask.withoutComponent(comp)
  
  if not graph.tryFindArchetype(newMask, result):
    assert graph.isValidMask(newMask), "Cannot remove components because some still require it."
    result = graph.createNode(newMask)
  
  # node and result are valid indices in graph.nodes
  {.assume: nodeIdx >= 0 and nodeIdx < graph.nodes.len and int(result) >= 0 and int(result) < graph.nodes.len.}
  graph.nodes[nodeIdx].setRemoveEdgePtr(comp, result)
  graph.nodes[result.int].setEdgePtr(comp, node)
  graph.nodes[nodeIdx].lastRemEdge = comp

func removeComponent*(graph: var ArchetypeGraph, node: ArchetypeId, comps: openArray[ComponentId]): ArchetypeId =
  var res = node
  for id in comps:
    res = graph.removeComponent(res, id)

  return res

func findArchetype*(graph: var ArchetypeGraph, mask: ArchetypeMask): ArchetypeId =
  result = default(ArchetypeId)
  if graph.tryFindArchetype(mask, result):
    return

  var m = mask
  for c in mask.getComponents():
    m.addRequired(graph.requiredComps.getOrDefault(c.int), graph.requiredComps)
  if graph.tryFindArchetype(m, result):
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
    {.assume: uint64(result) < uint64(graph.nodes.len).}
    return result
  
  result = graph.findArchetype(mask)
  graph.lru_active = true
  graph.lastMask = mask
  graph.lastNode = result
  {.assume: uint64(result) < uint64(graph.nodes.len).}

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

func getNode*(graph: ArchetypeGraph, id: ArchetypeId): ArchetypeNode =
  # Caller passes a valid node ID created by this ArchetypeGraph
  {.assume: id.int >= 0 and id.int < graph.nodes.len.}
  graph.nodes[id.int]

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

