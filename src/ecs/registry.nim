# ################################################################################################################################################## #
# ############################################################ COMPONENT REGISTRY ################################################################## #
# ################################################################################################################################################## #

import std/[tables, typetraits]
import ./fragment, ./checks, ./constants
export fragment, checks, constants

when IS_NIM3:
  import std/[assertions]

type
  ComponentBox*[N: static int, P: static bool, B: object, T, S: AllFragment[B]] = ref object of RootObj
    frag*: FragmentArray[N, P, B, T, S]

  ComponentEntry* = ref object
    ## Type-erased component pool entry backed by byte-level RawFragmentInterface.
    ## Holds zero function pointers; lifetime is managed automatically via `owner`.
    owner*: RootRef
    raw*: RawFragmentInterface
    isVec*: bool
    hasTracking*: bool

  ComponentRegistry* = object
    ## Global registry holding all component types indexed by ComponentId (int).
    entries*: seq[ComponentEntry]
    cmap*: Table[string, ComponentId]

proc initComponentRegistry*(): ComponentRegistry =
  ComponentRegistry(entries: @[], cmap: initTable[string, ComponentId]())

template getEntry*(r: ComponentRegistry, i: int): ComponentEntry =
  r.entries[i]

template getRaw*(r: ComponentRegistry, i: int): RawFragmentInterface =
  r.entries[i].raw

proc toComponentId*[T](r: ComponentRegistry, t: typedesc[T]): int =
  let key = $T
  check(key in r.cmap, "Component type '" & key & "' is not registered in ComponentRegistry.")
  r.cmap[key]

proc hasComponentType*[T](r: ComponentRegistry, t: typedesc[T]): bool {.inline.} =
  $T in r.cmap

proc registerComponent*[T: object and HasDefault, P: static bool, L: AllFragment[T] and HasLayoutConfig](
    registry: var ComponentRegistry): ComponentId =
  ## Register component type `T` in `registry` using `$T` as its runtime key.
  ## Returns the component's integer ID. Idempotent if already registered.
  block:
    let key = $T
    if key in registry.cmap:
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
  when layout is VecFragment:
    registerComponent[t, P, VecFragment[DEFAULT_BLK_SIZE, P, t]](registry)
  else:
    registerComponent[t, P, SoAFragment[DEFAULT_BLK_SIZE, P, t]](registry)

func toComponentId*[T: object](registry: ComponentRegistry,
    t: typedesc[T]): ComponentId =
  ## Nimony uses explicit registration; this only looks up an existing ID.
  let key = $T
  assert key in registry.cmap, "Failed to get component id for `" & key & "`."
  let id = registry.cmap.getOrDefault(key)
  id

func toComponentId*(r: ComponentRegistry, t: string): ComponentId =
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
