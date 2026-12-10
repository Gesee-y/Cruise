# ################################################################################################################################################## #
# ############################################################ COMPONENT REGISTRY ################################################################## #
# ################################################################################################################################################## #

import std/typetraits
import ./fragment, ./checks, ./constants
export fragment, checks, constants

{.feature: "staticContracts".}

when IS_NIM3:
  import std/[assertions]

type
  ComponentNameTrieNode = object
    name: string
    children: array[63, int32]
    componentId: ComponentId
    hasComponentId: bool

  ComponentNameTrie* = object
    nodes: seq[ComponentNameTrieNode]

  ComponentBox*[N: static int, P: static bool, B: object, T, S: AllFragment[B]] = ref object of RootObj
    frag*: FragmentArray[N, P, B, T, S]

  ComponentEntry* = object
    ## Type-erased component pool entry backed by byte-level RawFragmentInterface.
    ## Holds zero function pointers; lifetime is managed automatically via `owner`.
    owner*: RootRef
    raw*: RawFragmentInterface
    isVec*: bool
    hasTracking*: bool

  ComponentRegistry* = object
    ## Global registry holding all component types indexed by ComponentId (int).
    entries*: seq[ComponentEntry]
    cmap*: ComponentNameTrie

func componentCharIndex(character: char): int =
  let value = ord(character)
  if value >= ord('A') and value <= ord('Z'):
    return value - ord('A')
  if value >= ord('a') and value <= ord('z'):
    return 26 + value - ord('a')
  if value >= ord('0') and value <= ord('9'):
    return 52 + value - ord('0')
  if character == '_':
    return 62
  -1 # Can't never happen except tampering

func newComponentNameTrieNode(name: string): ComponentNameTrieNode =
  result = default(ComponentNameTrieNode)
  result.name = name
  for index in 0..<result.children.len:
    result.children[index] = -1'i32

func tryGet(
  trie: ComponentNameTrie,
  name: string,
  componentId: var ComponentId
): bool =
  result = false
  if trie.nodes.len == 0:
    return false

  var nodeIndex = 0
  for nameIndex in 0..<name.len:
    {.assume: nameIndex >= 0 and nameIndex < name.len.}
    let character = name[nameIndex]
    let characterIndex = componentCharIndex(character)
    if characterIndex < 0:
      return false
    {.assume: nodeIndex >= 0 and nodeIndex < trie.nodes.len.}
    {.assume: characterIndex >= 0 and characterIndex < 63.}
    let childIndex = trie.nodes[nodeIndex].children[characterIndex]
    if childIndex < 0:
      return false
    nodeIndex = childIndex.int

  {.assume: nodeIndex >= 0 and nodeIndex < trie.nodes.len.}
  let node = trie.nodes[nodeIndex]
  if not node.hasComponentId or node.name != name:
    return false
  componentId = node.componentId
  true

func getPrefixComponentId(
  trie: ComponentNameTrie,
  name: string,
  defaultValue: ComponentId
): ComponentId =
  result = defaultValue
  if trie.nodes.len == 0:
    return

  var nodeIndex = 0
  for nameIndex in 0..<name.len:
    let character = name[nameIndex]
    let characterIndex = componentCharIndex(character)
    if characterIndex < 0:
      return
    {.assume: nodeIndex >= 0 and nodeIndex < trie.nodes.len.}
    {.assume: characterIndex >= 0 and characterIndex < 63.}
    let childIndex = trie.nodes[nodeIndex].children[characterIndex]
    if childIndex < 0:
      {.assume: nodeIndex >= 0 and nodeIndex < trie.nodes.len.}
      if trie.nodes[nodeIndex].hasComponentId:
        result = trie.nodes[nodeIndex].componentId
      return
    nodeIndex = childIndex.int

  {.assume: nodeIndex >= 0 and nodeIndex < trie.nodes.len.}
  if trie.nodes[nodeIndex].hasComponentId:
    result = trie.nodes[nodeIndex].componentId

proc initComponentNameTrie*(): ComponentNameTrie =
  result = default(ComponentNameTrie)
  result.nodes.add(newComponentNameTrieNode(""))

proc insert*(trie: var ComponentNameTrie, name: string, componentId: ComponentId) =
  if trie.nodes.len == 0:
    trie.nodes.add(newComponentNameTrieNode(""))

  var nodeIndex = 0
  for nameIndex in 0..<name.len:
    {.assume: nameIndex >= 0 and nameIndex < name.len.}
    let character = name[nameIndex]
    let characterIndex = componentCharIndex(character)
    assert characterIndex >= 0,
      "Component names may contain only ASCII letters, digits, and underscores."
    {.assume: nodeIndex >= 0 and nodeIndex < trie.nodes.len.}
    {.assume: characterIndex >= 0 and characterIndex < 63.}
    let childIndex = trie.nodes[nodeIndex].children[characterIndex]
    if childIndex < 0:
      let childIndex = trie.nodes.len
      let childName = trie.nodes[nodeIndex].name & character
      trie.nodes.add(newComponentNameTrieNode(childName))
      {.assume: nodeIndex >= 0 and nodeIndex < trie.nodes.len.}
      trie.nodes[nodeIndex].children[characterIndex] = childIndex.int32
      nodeIndex = childIndex
    else:
      nodeIndex = childIndex.int

  {.assume: nodeIndex >= 0 and nodeIndex < trie.nodes.len.}
  var node = trie.nodes[nodeIndex]
  node.componentId = componentId
  node.hasComponentId = true
  trie.nodes[nodeIndex] = node

func hasKey*(trie: ComponentNameTrie, name: string): bool =
  var componentId = default(ComponentId)
  trie.tryGet(name, componentId)

func contains*(trie: ComponentNameTrie, name: string): bool =
  trie.hasKey(name)

func getOrDefault*(
  trie: ComponentNameTrie,
  name: string,
  defaultValue: ComponentId = default(ComponentId)
): ComponentId =
  trie.getPrefixComponentId(name, defaultValue)

func `[]`*(trie: ComponentNameTrie, name: string): ComponentId =
  result = default(ComponentId)
  result = trie.getPrefixComponentId(name, result)

proc `[]=`*(trie: var ComponentNameTrie, name: string, componentId: ComponentId) =
  trie.insert(name, componentId)

proc initComponentRegistry*(): ComponentRegistry =
  ComponentRegistry(entries: @[], cmap: initComponentNameTrie())

template getEntry*(r: ComponentRegistry, i: int): ComponentEntry =
  r.entries[i]

template getRaw*(r: ComponentRegistry, i: int): RawFragmentInterface =
  r.entries[i].raw

proc toComponentId*[T](r: ComponentRegistry, t: typedesc[T]): int =
  let key = $T
  assert key in r.cmap,
    "Component type '" & key & "' is not registered in ComponentRegistry."
  r.cmap[key]

proc hasComponentType*[T](r: ComponentRegistry, t: typedesc[T]): bool {.inline.} =
  $T in r.cmap

proc registerComponent*[T: object and HasDefault, P: static bool, L: AllFragment[T] and HasLayoutConfig](
    registry: var ComponentRegistry): ComponentId =
  ## Register component type `T` in `registry` using `$T` as its runtime key.
  ## Returns the component's integer ID. Idempotent if already registered.
  block:
    let key = $T
    if registry.cmap.hasKey(key):
      let existing = registry.cmap.getOrDefault(key)
      existing
    else:
      let id = registry.entries.len
      const maxComp = MAX_COMPONENT_LAYER * UINT_BITS
      assert id >= 0 and id < maxComp, "Failed to add " & key & ". Can't have more than " & $maxComp & " components."
      {.assume: id >= 0 and id < maxComp.}
      registry.cmap[key] = id.ComponentId

      when L is VecFragment:
        let box = ComponentBox[DEFAULT_BLK_SIZE, P, T,
          VecFragment[DEFAULT_BLK_SIZE, P, T],
          VecFragment[UINT_BITS, P, T]](
          frag: newVecFragArr[DEFAULT_BLK_SIZE, P, T]()
        )
        registry.entries.add(ComponentEntry(
          owner: cast[RootRef](box), raw: box.frag.getRawInterface(), isVec: true,
          hasTracking: P
        ))
      else:
        let box = ComponentBox[DEFAULT_BLK_SIZE, P, T,
          SoAFragment[DEFAULT_BLK_SIZE, P, T],
          SoAFragment[SPARSE_BLOCK_SIZE, P, T]](
          frag: newSoAFragArr[T, DEFAULT_BLK_SIZE, P]()
        )
        registry.entries.add(ComponentEntry(
          owner: cast[RootRef](box), raw: box.frag.getRawInterface(), isVec: false,
          hasTracking: P
        ))
      
      id.ComponentId

template registerComponent*(
    registry: var ComponentRegistry, t: typedesc,
    P: static bool = false, layout: untyped = SoAFragment): ComponentId {.untyped.} =
  registerComponent[t, P, layout[DEFAULT_BLK_SIZE, P, t]](registry)

func toComponentId*[T: object](registry: ComponentRegistry,
    t: typedesc[T]): ComponentId =
  ## Nimony uses explicit registration; this only looks up an existing ID.
  let key = $T
  assert key in registry.cmap, "Failed to get component id for `" & key & "`."
  let id = registry.cmap.getOrDefault(key)
  id

func toComponentId*(r: ComponentRegistry, t: string): ComponentId =
  assert t in r.cmap, "Component type '" & t & "' is not registered in ComponentRegistry."
  result = r.cmap.getOrDefault(t)

template getValue*[B: object, P: static bool](entry: ComponentEntry): untyped =
  ## Cast `entry.raw.rawPointer` to `ptr FragmentArray[..., B]`.
  ## Note: `entry.isVec` tells whether the storage is VecFragment or SoAFragment.
  cast[ptr FragmentArray[DEFAULT_BLK_SIZE, P, B,
    SoAFragment[DEFAULT_BLK_SIZE, P, B],
    SoAFragment[SPARSE_BLOCK_SIZE, P, B]]](entry.raw.rawPointer)

template getVecValue*[B: object, P: static bool](entry: ComponentEntry): untyped =
  cast[ptr FragmentArray[DEFAULT_BLK_SIZE, P, B, VecFragment[DEFAULT_BLK_SIZE, P, B], VecFragment[UINT_BITS, P, B]]](entry.raw.rawPointer)

template `[]`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](
    f: ptr FragmentArray[N, P, B, T, S], i: untyped): untyped =
  f[][i]

template `[]=`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](
    f: ptr FragmentArray[N, P, B, T, S], i: untyped, v: B) =
  f[][i] = v
