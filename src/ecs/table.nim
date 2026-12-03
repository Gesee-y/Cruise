# ################################################################################################################################################## #
# ####################################################################### ECS TABLE ################################################################ #
# ################################################################################################################################################## #

import std/[tables, bitops, typetraits, hashes, sequtils, macros]
import ./constants, ./checks
import ./query_filter, ./sparseset, ./hibitset, ./fragment, ./entity, ./mask
export constants, checks, query_filter, sparseset, hibitset, fragment, entity, mask

type
  Range = object
    s,e:int

when IS_NIM3:
  include "unsafeSeqV3.nim"
else:
  include "unsafeSeqV2.nim"
import ./registry
export registry

type
  TableRange* = object
    ## Represent a range of entities for the dense storage, used for patitions
    r:Range
    block_idx:int

  TablePartition* = ref object
    ## Conceptually represent an archetype but in a contiguous storage.
    zones:seq[TableRange]
    components:seq[int]
    fill_index:int

proc clear(t: var TableRange) =
  t.r = default(Range)

proc clear(t: var TablePartition) =
  for z in uncheckedBorrow(t).zones.mitems:
    z.clear()
  t.fill_index = 0

include "archetypes.nim"

type
  QueryKey* = tuple[incl: ArchetypeMask, excl: ArchetypeMask]
  QueryCacheEntry* = object
    version*: int
    archs: seq[ArchetypeId]

  ECSWorld* = ref object
    ## The main object representing the ECSWorld.
    ## Avoid using more than one ECS world at the same time
    ## Since Cruise ECS use static optimization, world shoudl not overlap (in their components layout and stuffs)
    registry:ComponentRegistry
    entities*:seq[Entity]
    evmanager: pointer
    handles*:seq[uint32]
    generations:seq[uint16]
    sparse_gens:seq[uint16]
    sparse_arch:seq[ArchetypeId]
    free_entities:seq[uint32]
    archGraph*:ArchetypeGraph
    free_list:seq[EntityId]
    max_index:int
    blockCount:int
    queryCache*: Table[QueryKey, QueryCacheEntry]
    resources*: Table[string, pointer]

include "handles.nim"
include "events.nim"

template newECSWorld*(max_entities:int=100):ECSWorld =
  ## Build a new world with `max_entities` reserved
  ## Only one world shoud exist at the same time
  var ev = initEventManager()
  GC_ref(ev)
  var w = ECSWorld(
    registry: initComponentRegistry(),
    archGraph: initArchetypeGraph(),
    entities: newSeq[Entity](max_entities),
    handles: newSeq[uint32](max_entities),
    free_list: @[],
    free_entities: @[],
    generations: newSeq[uint16](max_entities),
    sparse_gens: newSeq[uint16](max_entities),
    sparse_arch: newSeq[ArchetypeId](max_entities),
    evmanager: cast[pointer](ev)
  )
  checkWarn(max_entities > 0,
    "newECSWorld: max_entities must be > 0 (got " & $max_entities &
    "). The world will be created but cannot hold any entities.")
  checkWarn(max_entities <= 1_000_000_000,
    "newECSWorld: max_entities=" & $max_entities &
    " exceeds 1 billion. Initial capacities may cause OOM at startup.")
  w

proc clearEntities*(w: var ECSWorld, max_entities:int=100) =
  for node in uncheckedBorrow(w.archGraph).nodes.mitems:
    if node.partition != nil:
      node.partition.clear()

  for entry in uncheckedBorrow(w).registry.entries:
    entry.raw.clear()

  w.entities = newSeq[Entity](max_entities)
  w.free_list = newSeq[EntityId](max_entities div 2)
  w.free_entities = newSeq[uint32](max_entities div 2)
  w.generations = newSeq[uint16](max_entities)
  w.sparse_gens = newSeq[uint16](max_entities)

# ################################################################################################################################################## #
# ###################################################################### OPERATIONS ################################################################ #
# ################################################################################################################################################## #

template events*(w: ECSWorld): EventManager =
  ## Return the event manager of the ECS manager
  cast[EventManager](w.evmanager)

{.push inline.}

proc addResource*[T](w: var ECSWorld, r:T) =
  ## Add the new resource in the ECS world
  ## You can later fetch it with `getResource`
  ## Resorces are registered per types
  w.resources[$T] = cast[pointer](r)

proc getResource*[T](w: ECSWorld): T =
  ## Return a resource of type `T`
  ## Error if not found.
  let t = $T
  check(t in w.resources, "Error: Resource of type " & t & " not found.")
  cast[T](w.resources[$T])

proc unsafeGetResource*[T](w: ECSWorld): T =
  ## Returns a resource but without checking if it actually exist
  cast[T](w.resources[$T])

iterator items(r: Range): int {.requires: r.e < high(int).} =
  for i in r.s..r.e:
    yield i
func isEmpty(t:TableRange):bool {.inline.} = t.r.s == t.r.e
func isFull(t:TableRange):bool {.inline.} = t.r.e - t.r.s == DEFAULT_BLK_SIZE

template getDHandle*(w: ECSWorld, i:untyped): DenseHandle =
  ## Return an handle for entity id `i`
  ## `i` is the global ID of the entity, not the id in the storage
  DenseHandle(widx: i.uint32, gen: w.generations[i], world: w)

template getDHandleFromID*(w: ECSWorld, i:untyped): DenseHandle =
  ## Return a dense handle for the storage id `i` if it exist.
  ## Else it will error.
  var e = w.handles[i.toIdx]
  w.getDHandle(e)

proc getArchetype*(w:ECSWorld, e: Entity):ArchetypeNode =
  ## Return the archetype node of an entity
  let nodes = w.archGraph.nodes
  # Entity archetypeId is assumed valid within archGraph.nodes
  {.assume: e.archetypeId.int >= 0 and e.archetypeId.int < nodes.len.}
  return nodes[e.archetypeId.int]
proc getArchetype*(w:ECSWorld, d:DenseHandle):ArchetypeNode =
  return w.getArchetype(d.obj[])

template makeId*[T: SomeInteger, U: SomeInteger](bid: T, idx: U): EntityId =
  ## Build an entity storage ID from a block id `bid` and intra id `idx`
  makeEntityId(bid, idx)

template makeIdFromLinear*(i: SomeInteger): EntityId =
  let bid = i.uint32 div DEFAULT_BLK_SIZE.uint32
  let idx = i.uint32 mod DEFAULT_BLK_SIZE.uint32

  makeEntityId(bid, idx)

template infoFromID*(i: SomeInteger): tuple[bid, idx: uint32] =
  let bid = i.uint32 div DEFAULT_BLK_SIZE.uint32
  let idx = i.uint32 mod DEFAULT_BLK_SIZE.uint32

  (bid, idx)


func popFreeDense(freeList: var seq[uint32]): uint32 {.inline.} =
  # Caller checks `world.free_entities.len > 0`, which nimsem cannot track across the ref `world`
  {.assume: freeList.len > 0.}
  assert freeList.len > 0
  freeList.pop()

func freeEntityAddr(freeList: var seq[uint32], idx: int): ptr uint32 {.inline.} =
  # `start = max(0, free_len - n)` with `count = free_len - start > 0` guarantees `0 <= start < freeList.len`
  {.assume: idx >= 0 and idx < freeList.len.}
  addr freeList[idx]

proc isAlive*(w:ECSWorld, d:DenseHandle):bool =
  let gens = w.generations
  # Handle wid is within generations capacity
  {.assume: d.wid.int >= 0 and d.wid.int < gens.len.}
  return d.gen == gens[d.wid]

{.pop.}

# Return an entity id
# This is used to allocate new entities
proc getStableEntity(world:ECSWorld):uint32 =
  if world.free_entities.len > 0:
    popFreeDense(world.free_entities)
  else:
    let id = world.entities.len.uint32
    checkWarn(id < high(uint32) - 65535u32,
      "getStableEntity: entity pool nearing uint32 limit (" & $id &
      " / " & $high(uint32) & "). Recycle entities to avoid exhaustion.")
    world.entities.setLen(id.int + 1)
    world.generations.setLen(id.int + 1)
    id

# Same as above but allocate multiple entities
proc getStableEntities(world:ECSWorld, n:int):seq[uint32] =
  result = newSeq[uint32](n)
  let free_len = world.free_entities.len
  let start = max(0, free_len-n)

  if free_len > 0:
    let count = free_len - start
    if count > 0:
      when defined(js):
        for i in 0..<count:
          result[i] = world.free_entities[start + i]
      else:
        # `result` was allocated with `n >= count > 0`
        {.assume: result.len > 0.}
        copyMem(addr result[0], freeEntityAddr(world.free_entities, start), count * sizeof(uint32))
    world.free_entities.setLen(start)

  if world.free_entities.len == 0:
    let L = world.entities.len
    world.entities.setLen(L+(n-free_len))
    world.generations.setLen(L+(n-free_len))

    var c = 0
    for i in L..<world.entities.len:
      let idx = free_len + c
      # `free_len + c < n == result.len`
      {.assume: idx >= 0 and idx < result.len.}
      result[idx] = i.uint32
      inc c

template registerComponent*(world:var ECSWorld, t:typed, P:static bool=false, layout: untyped=SoAFragment):int =
  ## Register a components `t` in the world context (module), `P` is to activate change tracking and `layout is the orrganization of the chunks
  ## This is mostly automated so no need to use it most of the time.
  ## But you can do it to have deterministic component ID (that you can get with `toComponentID(componentType)`)
  registerComponent(world.registry, t, P, layout)

template requireComponent*(w: var ECSWorld, base: typedesc, comps: typedesc, layout: untyped = SoAFragment) =
  ## Allows you to bind to component so `base` require `comps`
  ## This means that if `base` is added then `comps` will be added
  when base isnot comps:
    let bid = w.registerComponent(base, layout = layout)
    let cid = w.registerComponent(comps, layout = layout)
    w.archGraph.requiredComps[bid].add(cid)

template get*[T: object, P: static bool](world: ECSWorld): untyped =
  ## Let you get the components pool for the component `T`
  ## `P` is to enable change tracking on that specific instance.
  let entries = world.registry.entries
  let id = toComponentId(world.registry, T)
  # `toComponentId` returns a registered index within `entries`
  {.assume: id >= 0 and id < entries.len.}
  getValue[T, P](entries[id])

template get*[T: object](world: ECSWorld, t: typedesc[T]): untyped =
  ## Let you get the components pool for the component `T`
  ## `P` is to enable change tracking on that specific instance.
  let entries = world.registry.entries
  let id = toComponentId(world.registry, T)
  # `toComponentId` returns a registered index within `entries`
  {.assume: id >= 0 and id < entries.len.}
  getValue[T, false](entries[id])

template get*[T: object](world: ECSWorld, t: typedesc[T], i: untyped): untyped =
  ## Let you get the components an index `i` for the component `T`
  ## `i` is whethever that can index a `FragmentArray`
  let entries = world.registry.entries
  let id = toComponentId(world.registry, T)
  # `toComponentId` returns a registered index within `entries`
  {.assume: id >= 0 and id < entries.len.}
  let f = getValue[T, false](entries[id])
  f[i]

template set*[T: object, P: static bool](world: var ECSWorld, i: untyped, v: T): untyped =
  ## For handles that possess a reference to the world
  ## You can use this to set one of ther components
  ## `P` enable change tracking if true
  let id = toComponentId(world.registry, T)
  let entries = world.registry.entries
  # `toComponentId` guarantees `id` is a valid index in `world.registry.entries`
  {.assume: id >= 0 and id < entries.len.}
  var f = getValue[T, P](entries[id])
  f[i] = v

template set*[T: object](world: var ECSWorld, i: untyped, v: T): untyped =
  let id = toComponentId(world.registry, T)
  let entries = world.registry.entries
  # `toComponentId` guarantees `id` is a valid index in `world.registry.entries`
  {.assume: id >= 0 and id < entries.len.}
  var f = getValue[T, false](entries[id])
  f[i] = v

include "dense.nim"
include "sparse.nim"
include "query.nim"
include "operations.nim"

proc clearDenseChangesImpl(r: var ComponentRegistry) =
  let n = r.entries.len
  for i in 0 ..< n:
    # `clearDenseChanges` only clears change masks, never modifies `r.entries`
    {.assume: i >= 0 and i < r.entries.len.}
    r.entries[i].raw.clearDenseChanges()

proc clearSparseChangesImpl(r: var ComponentRegistry) =
  let n = r.entries.len
  for i in 0 ..< n:
    # `clearSparseChanges` only clears change masks, never modifies `r.entries`
    {.assume: i >= 0 and i < r.entries.len.}
    r.entries[i].raw.clearSparseChanges()

proc clearDenseChanges*(w: var ECSWorld) =
  clearDenseChangesImpl(w.registry)

proc clearSparseChanges*(w: var ECSWorld) =
  clearSparseChangesImpl(w.registry)

proc clearChanges*(w: var ECSWorld) =
  w.clearDenseChanges()
  w.clearSparseChanges()

proc destroy*(w: var ECSWorld) =
  var ev = w.events
  GC_unref(ev)
