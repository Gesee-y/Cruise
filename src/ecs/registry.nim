# ################################################################################################################################################## #
# ############################################################ COMPONENT REGISTRY ################################################################## #
# ################################################################################################################################################## #

import std/[tables, typetraits]
import ./fragment, ./checks, ./constants
export fragment, checks, constants

when IS_NIM3:
  import std/[assertions]

type
  ComponentBox*[N: static int, P: static bool, T: AllFragment, S: AllFragment, B: object] = ref object of RootObj
    frag*: FragmentArray[N, P, T, S, B]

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
    cmap*: Table[string, int]

proc initComponentRegistry*(): ComponentRegistry =
  ComponentRegistry(entries: @[], cmap: initTable[string, int]())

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

proc registerComponent*[T: object, P: static bool, L: AllFragment](
    registry: var ComponentRegistry): int =
  ## Register component type `T` in `registry` using `$T` as its runtime key.
  ## Returns the component's integer ID. Idempotent if already registered.
  block:
    let key = $T
    if key in registry.cmap:
      registry.cmap[key]
    else:
      let id = registry.entries.len
      let maxComp = MAX_COMPONENT_LAYER * UINT_BITS
      check(id < maxComp, "Failed to add " & key & ". Can't have more than " & $maxComp & " components.")
      registry.cmap[key] = id
      registry.entries.setLen(id + 1)

      when L is VecFragment:
        let box = ComponentBox[DEFAULT_BLK_SIZE, P,
          VecFragment[DEFAULT_BLK_SIZE, P, T],
          VecFragment[UINT_BITS, P, T], T](
          frag: newVecFragArr[DEFAULT_BLK_SIZE, P, T]()
        )
        registry.entries[id] = ComponentEntry(
          owner: cast[RootRef](box), raw: box.frag.getRawInterface(), isVec: true,
          hasTracking: P
        )
      else:
        when defined(nimony):
          let box = ComponentBox[DEFAULT_BLK_SIZE, P,
            SoAFragment[DEFAULT_BLK_SIZE, P, toSoATuple(T, DEFAULT_BLK_SIZE), T],
            SoAFragment[SPARSE_BLOCK_SIZE, P, toSoATuple(T, SPARSE_BLOCK_SIZE), T], T](
            frag: newSoAFragArr[T, DEFAULT_BLK_SIZE, P]()
          )
          registry.entries[id] = ComponentEntry(
            owner: cast[RootRef](box), raw: box.frag.getRawInterface(), isVec: false,
            hasTracking: P
          )
        else:
          let box = ComponentBox[DEFAULT_BLK_SIZE, P,
            toSoAFragmentTy(T, DEFAULT_BLK_SIZE, P),
            toSoAFragmentTy(T, SPARSE_BLOCK_SIZE, P), T](
            frag: newSoAFragArr(T, DEFAULT_BLK_SIZE, P)
          )
          registry.entries[id] = ComponentEntry(
            owner: cast[RootRef](box), raw: box.frag.getRawInterface(), isVec: false,
            hasTracking: P
          )
      id

when IS_NIM3:
  proc toComponentId*[T: object](registry: ComponentRegistry,
      t: typedesc[T]): int =
    ## Nimony uses explicit registration; this only looks up an existing ID.
    let key = $T
    assert key in registry.cmap, "Component type '" & key & "' is not registered."
    registry.cmap[key]
else:
  proc toComponentId*[T: object](registry: var ComponentRegistry,
      t: typedesc[T]): int =
    ## Return the component ID for `T`, registering it automatically if not yet registered.
    registerComponent[T, false, toSoAFragmentTy[T, DEFAULT_BLK_SIZE, false]()](registry)

proc toComponentId*(r: ComponentRegistry, t: string): int =
  result = r.cmap.getOrDefault(t, -1)
  assert result >= 0, "Unknown component type `" & t & "`."

template getValue*[B: object, P: static bool](entry: ComponentEntry): untyped =
  ## Cast `entry.raw.rawPointer` to `ptr FragmentArray[..., B]`.
  ## Note: `entry.isVec` tells whether the storage is VecFragment or SoAFragment.
  cast[ptr FragmentArray[DEFAULT_BLK_SIZE, P,
    SoAFragment[DEFAULT_BLK_SIZE, P, toSoATuple(B, DEFAULT_BLK_SIZE), B],
    SoAFragment[SPARSE_BLOCK_SIZE, P, toSoATuple(B, SPARSE_BLOCK_SIZE), B], B]](entry.raw.rawPointer)

template getVecValue*[B: object, P: static bool](entry: ComponentEntry): untyped =
  cast[ptr FragmentArray[DEFAULT_BLK_SIZE, P, VecFragment[DEFAULT_BLK_SIZE, P, B], VecFragment[UINT_BITS, P, B], B]](entry.raw.rawPointer)

template `[]`*[N: static int, P: static bool, T, S: AllFragment, B: object](
    f: ptr FragmentArray[N, P, T, S, B], i: untyped): untyped =
  f[][i]

template `[]=`*[N: static int, P: static bool, T, S: AllFragment, B: object](
    f: ptr FragmentArray[N, P, T, S, B], i: untyped, v: B) =
  f[][i] = v
