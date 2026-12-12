# ################################################################################################################################################# #
# ############################################################ ECS OPERATIONS ##################################################################### #
# ################################################################################################################################################# #

type
  ECSOpCode = enum
    ## Defines the operation codes used for deferred execution within the Command Buffer.
    ## These codes indicate whether a deferred operation is intended to delete an entity
    ## or migrate (move) it to a different archetype.
    DeleteOp = 0
    MigrateOp = 1

template nodeAt(nodes: seq[ArchetypeNode], arch: ArchetypeId): ArchetypeNode {.inline.} =
  # ArchetypeId is assumed valid within archGraph.nodes
  {.assume: arch.int >= 0 and arch.int < nodes.len.}
  nodes[arch.int]

template entryAt(entries: seq[ComponentEntry], cid: ComponentId): ComponentEntry {.inline.} =
  # Registered ComponentId is assumed valid within registry.entries
  {.assume: cid.int >= 0 and cid.int < entries.len.}
  entries[cid.int]

func sparseArchAt(arr: seq[ArchetypeId], sIdx: int): ArchetypeId {.inline.} =
  # Sparse EntityId linear index is assumed valid within sparse_arch
  {.assume: sIdx >= 0 and sIdx < arr.len.}
  arr[sIdx]

func setSparseArchAt(arr: var seq[ArchetypeId], sIdx: int, v: ArchetypeId) {.inline.} =
  # Sparse EntityId linear index is assumed valid within sparse_arch
  {.assume: sIdx >= 0 and sIdx < arr.len.}
  arr[sIdx] = v

func sparseGenAt(arr: seq[uint16], sIdx: int): uint16 {.inline.} =
  # Sparse EntityId linear index is assumed valid within sparse_gens
  {.assume: sIdx >= 0 and sIdx < arr.len.}
  arr[sIdx]

func incSparseGenAt(arr: var seq[uint16], sIdx: int) {.inline.} =
  # Sparse EntityId linear index is assumed valid within sparse_gens
  {.assume: sIdx >= 0 and sIdx < arr.len.}
  arr[sIdx] += 1

template handleAt(handles: seq[uint32], idx: int): uint32 {.inline.} =
  # Dense slot index is assumed valid within allocated handles
  {.assume: idx >= 0 and idx < handles.len.}
  handles[idx]

func setHandleAt(handles: var seq[uint32], idx: int, v: uint32) {.inline.} =
  # Dense slot index is assumed valid within allocated handles
  {.assume: idx >= 0 and idx < handles.len.}
  handles[idx] = v

func setEntityIdAt(entities: var seq[Entity], idx: uint32, id: EntityId) {.inline.} =
  # Entity widx is assumed valid within world.entities
  {.assume: idx.int >= 0 and idx.int < entities.len.}
  entities[idx.int].id = id

func incGenAt(gens: var seq[uint16], idx: uint32) {.inline.} =
  # Entity widx is assumed valid within world.generations
  {.assume: idx.int >= 0 and idx.int < gens.len.}
  gens[idx.int] += 1'u16

func genAt(gens: seq[uint16], idx: uint32): uint16 {.inline.} =
  # Entity widx is assumed valid within world.generations
  {.assume: idx.int >= 0 and idx.int < gens.len.}
  gens[idx.int]

# ################################################################################################################################################# #
# ########################################################### DENSE OPERATIONS #################################################################### #
# ################################################################################################################################################# #

proc createDenseEntity*(w: ECSWorld, arch: ArchetypeId): DenseHandle =
  var world = w
  let pid = world.getStableEntity()
  let (bid, id) = allocateEntity(world, arch)
  let idx = (id.uint mod DEFAULT_BLK_SIZE.uint + bid.uint * DEFAULT_BLK_SIZE.uint).int
  var e = getEntityPtr(world.entities, pid)

  setHandleAt(world.handles, idx, pid)
  e.id = makeId(bid, id)
  e.archetypeId = arch

  var d = DenseHandle(widx: pid, gen: genAt(world.generations, pid), world: world)
  if EVENT_ACTIVE:
    var ev = world.events
    ev.emitDenseEntityCreated(d)

  d

proc createDenseEntity*(w: ECSWorld, comps: openArray[ComponentId]): DenseHandle =
  let arch = w.archGraph.findArchetype(comps)
  result = w.createDenseEntity(arch)

proc createDenseEntity*[C: tuple](w: var ECSWorld,
    components: C): DenseHandle =
  var componentIds: seq[int] = @[]
  for _, component in fieldPairs(components):
    componentIds.add(w.registerComponent(typeof(component)))
  result = w.createDenseEntity(w.archGraph.findArchetype(componentIds))
  for _, component in fieldPairs(components):
    w.set(result, component)

proc createDenseEntities*(w: ECSWorld, n: int, arch: ArchetypeId): seq[DenseHandle] =
  assert n >= 0, "createDenseEntities: count cannot be negative."
  if n == 0:
    return @[]
  var world = w
  result = newSeqOfCap[DenseHandle](n)
  let pids = getStableEntities(world, n)
  let res = allocateEntities(world, n, arch)
  var current = 0

  for (bid, r) in res:
    for id in r.s..<r.e:
      # `pids` was allocated with `n` entities matching total allocated range slots
      {.assume: current >= 0 and current < pids.len.}
      let pid = pids[current]
      let idx = (id.uint mod DEFAULT_BLK_SIZE.uint + bid * DEFAULT_BLK_SIZE.uint).int
      var e = getEntityPtr(world.entities, pid)

      setHandleAt(world.handles, idx, pid)
      e.id = makeId(bid, id)
      e.archetypeId = arch

      result.add(DenseHandle(world: world, widx: pid, gen: genAt(world.generations, pid)))
      current += 1

proc createDenseEntities*(w: ECSWorld, n: int, comps: openArray[ComponentId]): seq[DenseHandle] =
  let arch = w.archGraph.findArchetype(comps)
  result = w.createDenseEntities(n, arch)

proc createDenseEntities*[C: tuple](w: var ECSWorld, n: int,
    components: C): seq[DenseHandle] =
  result = newSeqOfCap[DenseHandle](n)
  for _ in 0..<n:
    result.add(w.createDenseEntity(components))

proc deleteEntity*(world: var ECSWorld, d: DenseHandle) =
  ## Immediately deletes an entity from the dense storage.
  ##
  ## This operation performs a "swap-and-pop" at the block level to maintain memory contiguity.
  ## The generation counter is incremented to invalidate existing handles (stale references).
  ##
  ## Parameter:
  ## - world: The mutable `ECSWorld` instance.
  ## - d: The `DenseHandle` of the entity to delete.
  assert world.isAlive(d), "deleteEntity: dense handle is stale or belongs to another world."
  check(d.widx < world.entities.len.uint32,
    "deleteEntity: handle widx=" & $d.widx &
    " is out of bounds for entities array (len=" & $world.entities.len &
    "). The DenseHandle is corrupted or belongs to a different ECSWorld.")
  let e = d.obj

  check(world.generations[d.wid] == d.gen,
    "deleteEntity: stale handle detected. Stored gen=" & $world.generations[d.wid] &
    " but handle gen=" & $d.gen & " (widx=" & $d.widx &
    "). Entity was already deleted or the slot was recycled.")

  # Remove the entity's data row from its archetype block.
  # Returns the index of the last row that was swapped into the deleted position ('l').
  # d is a live DenseHandle, so d.widx < world.entities.len and d.widx < world.generations.len
  {.assume: d.widx.int < world.entities.len and d.widx.int < world.generations.len.}
  let l = deleteRow(world, e.id, e.archetypeId)
  var ev = world.events
  ev.emitDenseEntityDestroyed(d, l, cast[pointer](world))

  # Update the handle lookup table.
  # The handle at the deleted entity's position now points to the entity that was moved.
  let delIdx = e.id.toDenseIdx.int
  let movedWidx = handleAt(world.handles, l.toDenseIdx.int)
  setHandleAt(world.handles, delIdx, movedWidx)

  # Update the ID of the moved entity so it matches its new memory location.
  setEntityIdAt(world.entities, movedWidx, e.id)

  # Increment the generation to mark the old ID as "dead" and invalidate handles.
  incGenAt(world.generations, d.widx)

  # Recycle the stable ID (widx) back to the free list.
  world.free_entities.add(d.widx)

proc migrateEntity*(world: var ECSWorld, d: DenseHandle, archNode: ArchetypeId) =
  ## Immediately migrates an entity to a new archetype (Dense storage).
  ##
  ## Migration is the process of moving an entity from one memory layout (Archetype A) to another
  ## (Archetype B), typically because components were added or removed.
  ##
  ## Parameters:
  ## - world: The mutable `ECSWorld` instance.
  ## - d: The `DenseHandle` of the entity to migrate.
  ## - archNode: The target `ArchetypeNode` (destination archetype).
  check(d.widx < world.entities.len.uint32,
    "migrateEntity: handle widx=" & $d.widx &
    " is out of bounds (entities.len=" & $world.entities.len & ").")
  let e = d.obj
  check(genAt(world.generations, d.wid) == d.gen,
    "migrateEntity: stale handle. Stored gen=" & $genAt(world.generations, d.wid) &
    " but handle gen=" & $d.gen & " (widx=" & $d.widx & "). Entity already deleted.")
  checkWarn(archNode != e.archetypeId,
    "migrateEntity: target archetype id=" & $archNode &
    " is the same as the current archetype id=" & $e.archetypeId &
    ". Migration is a no-op. Verify addComponent/removeComponent logic.")

  # Only perform migration if the target archetype is different from the current one.
  if archNode != e.archetypeId:
    let oldId = e.id # Keep this for events

    # Move the data.
    # changePartition moves component data from old archetype to new archetype.
    # Returns: index of the swapped-in last element (lst), new ID, new Block ID.
    let (lst, id, bid) = changePartition(world, e.id, e.archetypeId, archNode)

    # Decode the old Entity ID into local indices.
    let (beid, eid) = e.id.getDenseMeta

    # Fix the handle pointers.
    # The handle at the *new* location must point to our entity.
    let newSlotIdx = (id + bid * DEFAULT_BLK_SIZE.uint).int
    let oldSlotIdx = (eid + beid * DEFAULT_BLK_SIZE.uint).int
    let movedWidx = handleAt(world.handles, lst.int)
    setHandleAt(world.handles, newSlotIdx, handleAt(world.handles, e.id.toDenseIdx.int))

    # The handle at the *old* location (now occupied by the swapped entity) must point to that entity.
    setHandleAt(world.handles, oldSlotIdx, movedWidx)

    # Update the ID of the swapped entity to reflect its new physical position (the old spot).
    setEntityIdAt(world.entities, movedWidx, e.id)

    # Update the migrating entity's ID to its new physical position.
    let oldArchId = e.archetypeId
    let newId = makeId(bid, id)

    e.id = newId
    e.archetypeId = archNode
    var ev = world.events
    ev.emitDenseEntityMigrated(d, oldId, lst, oldArchId, archNode)

proc migrateEntity*(world: var ECSWorld, ents: openArray[DenseHandle],
    archNode: ArchetypeId) =
  ## Batch migration for multiple entities (Dense storage).
  ##
  ## Optimizes moving a group of entities to a new archetype.
  ##
  ## Parameters:
  ## - world: The mutable `ECSWorld` instance.
  ## - ents: An open array of `DenseHandle` to migrate.
  ## - archNode: The target `ArchetypeNode`.
  if ents.len != 0:
    # Assume all entities in the batch share the same source archetype.
    let e = ents[0].obj
    let oldArchId = e.archetypeId
    when not defined(release) and not defined(danger):
      for batchCheckIdx in 1..<ents.len:
        let batchEnt = ents[batchCheckIdx].obj
        checkWarn batchEnt.archetypeId != oldArchId, "migrateEntity batch: entity[" & $batchCheckIdx &
            "] has archetype " & $batchEnt.archetypeId &
            " but entity[0] has archetype " & $oldArchId &
            ". Mixed-archetype batches produce undefined behaviour."
    if archNode != oldArchId:
      # Perform batch partition change.
      let (ids, toSwap, toAdd) = changePartition(world, ents, oldArchId, archNode)
      var ev = world.events
      ev.emitDenseEntityMigratedBatch(ids, toSwap, toAdd, oldArchId, archNode)

proc addComponent*(world: var ECSWorld, d: DenseHandle, components: openArray[ComponentId]) =
  ## Adds components to an existing entity (Dense storage).
  ##
  ## This effectively changes the entity's archetype, triggering a migration.
  ##
  ## Parameters:
  ## - world: The mutable `ECSWorld` instance.
  ## - d: The `DenseHandle` of the entity.
  ## - components: Variadic list of Component IDs to add.
  var archNode = d.obj.archetypeId
  for id in components:
    archNode = world.archGraph.addComponent(archNode, id)

  world.migrateEntity(d, archNode)
  var ev = world.events
  ev.emitDenseComponentAdded(d, components)

proc removeComponent*(world: var ECSWorld, d: DenseHandle, components: openArray[ComponentId]) =
  ## Removes components from an existing entity (Dense storage).
  ##
  ## This effectively changes the entity's archetype, triggering a migration.
  ##
  ## Parameters:
  ## - world: The mutable `ECSWorld` instance.
  ## - d: The `DenseHandle` of the entity.
  ## - components: Variadic list of Component IDs to remove.
  check(components.len > 0,
    "removeComponent: component list is empty, no structural change will occur.")
  let e = d.obj
  for cid in components:
    check(cid >= 0 and cid < MAX_COMPONENTS,
      "removeComponent: component ID=" & $cid &
      " is out of valid range [0, " & $MAX_COMPONENTS & ").")
  var archNode = e.archetypeId

  # Traverse the archetype graph, removing components one by one to find the target node.
  for id in components:
    archNode = world.archGraph.removeComponent(archNode, id)

  # Perform the migration to the new archetype.
  migrateEntity(world, d, archNode)
  var ev = world.events
  ev.emitDenseComponentRemoved(d, components)

proc addComponent*[C: tuple](world: var ECSWorld, d: DenseHandle,
    components: C) =
  var componentIds: seq[ComponentId] = @[]
  for _, component in fieldPairs(components):
    componentIds.add(world.registerComponent(typeof(component)).ComponentId)
  world.addComponent(d, componentIds)
  for _, component in fieldPairs(components):
    world.set(d, component)

proc removeComponent*[C: tuple and HasDefault](world: var ECSWorld, d: DenseHandle,
    components: typedesc[C]) =
  var componentIds: seq[ComponentId] = @[]
  for _, component in fieldPairs(default(C)):
    componentIds.add(world.registry.toComponentId(typeof(component)).ComponentId)
  world.removeComponent(d, componentIds)

# ################################################################################################################################################# #
# ######################################################### SPARSE OPERATIONS ##################################################################### #
# ################################################################################################################################################# #

proc createSparseEntity*(world: var ECSWorld, arch: ArchetypeId): SparseHandle =
  let id = allocateSparseEntity(world, nodeAt(world.archGraph.nodes, arch).componentIds)
  let idx = id.toSparseIdx.int
  let gen = sparseGenAt(world.sparse_gens, idx)

  var s = SparseHandle(id: id, gen: gen)
  setSparseArchAt(world.sparse_arch, idx, arch)
  var ev = world.events
  ev.emitSparseEntityCreated(s)
  s

proc createSparseEntity*(world: var ECSWorld,
    comps: openArray[ComponentId]): SparseHandle =
  let archID = world.archGraph.findArchetype(comps)
  world.createSparseEntity(archID)

proc createSparseEntity*[C: tuple](world: var ECSWorld,
    components: C): SparseHandle =
  var componentIds: seq[ComponentId] = @[]
  for _, component in fieldPairs(components):
    componentIds.add(world.registerComponent(typeof(component)))
  result = world.createSparseEntity(componentIds)
  for _, component in fieldPairs(components):
    world.set(result, component)

proc createSparseEntities*(world: ECSWorld, n: int, archID: ArchetypeId): seq[SparseHandle] =
  let eids = allocateSparseEntities(world, n, nodeAt(world.archGraph.nodes, archID).componentIds)

  result = newSeqOfCap[SparseHandle](eids.len)
  for id in eids:
    let idx = id.toSparseIdx.int
    let gen = sparseGenAt(world.sparse_gens, idx)
    setSparseArchAt(world.sparse_arch, idx, archID)
    result.add(SparseHandle(id: id, gen: gen))

proc createSparseEntities*(world: ECSWorld, n: int,
    comps: openArray[ComponentId]): seq[SparseHandle] =
  let archID = world.archGraph.findArchetype(comps)
  world.createSparseEntities(n, archID)

proc createSparseEntities*[C: tuple](world: var ECSWorld, n: int,
    components: C): seq[SparseHandle] =
  result = newSeqOfCap[SparseHandle](n)
  for _ in 0..<n:
    result.add(world.createSparseEntity(components))

proc migrateEntity*(w: var ECSWorld, s: SparseHandle, newArch: ArchetypeId)

proc addComponent*(world: var ECSWorld, s: SparseHandle,
    addedComps: openArray[ComponentId]) =
  ## Adds sparse components by migrating the entity to the resulting archetype.
  let sIdx = s.id.toSparseIdx.int
  let currentArch = sparseArchAt(world.sparse_arch, sIdx)
  var targetArch = currentArch
  for cid in addedComps:
    check(cid >= 0 and cid < MAX_COMPONENTS,
      "addComponent: component ID=" & $cid & " is out of range.")
    targetArch = world.archGraph.addComponent(targetArch, cid)
  world.migrateEntity(s, targetArch)
  if targetArch != currentArch:
    var ev = world.events
    ev.emitSparseComponentAdded(s, addedComps)

proc addComponent*(
  world: var ECSWorld,
  entities: openArray[SparseHandle],
  addedComps: openArray[ComponentId]) =
  for entity in entities:
    world.addComponent(entity, addedComps)

proc removeComponent*(world: var ECSWorld, s: SparseHandle,
    removedComps: openArray[ComponentId]) =
  ## Removes sparse components by migrating the entity to the resulting archetype.
  check(removedComps.len > 0, "removeComponent: component list is empty.")
  let sIdx = s.id.toSparseIdx.int
  let currentArch = sparseArchAt(world.sparse_arch, sIdx)
  var targetArch = currentArch
  for cid in removedComps:
    check(cid >= 0 and cid < MAX_COMPONENTS,
      "removeComponent: component ID=" & $cid & " is out of range.")
    targetArch = world.archGraph.removeComponent(targetArch, cid)

  world.migrateEntity(s, targetArch)
  if targetArch != currentArch:
    var ev = world.events
    ev.emitSparseComponentRemoved(s, removedComps)

proc addComponent*[C: tuple](world: var ECSWorld, s: SparseHandle,
    components: C) =
  var componentIds: seq[ComponentId] = @[]
  for _, component in fieldPairs(components):
    componentIds.add(world.registerComponent(typeof(component)))
  world.addComponent(s, componentIds)
  for _, component in fieldPairs(components):
    world.set(s, component)

proc removeComponent*[C: tuple and HasDefault](world: var ECSWorld, s: SparseHandle,
    components: typedesc[C]) =
  var componentIds: seq[ComponentId] = @[]
  for _, component in fieldPairs(default(C)):
    componentIds.add(world.registry.toComponentId(typeof(component)))
  world.removeComponent(s, componentIds)

proc removeComponent*(world: var ECSWorld, entities: openArray[SparseHandle],
    removedComps: openArray[ComponentId]) =
  for entity in entities:
    world.removeComponent(entity, removedComps)

proc addComponent*[C: tuple](world: var ECSWorld,
    entities: openArray[SparseHandle], components: C) =
  for entity in entities:
    world.addComponent(entity, components)

proc removeComponent*[C: tuple and HasDefault](world: var ECSWorld,
    entities: openArray[SparseHandle], components: typedesc[C]) =
  for entity in entities:
    world.removeComponent(entity, components)

proc deleteEntity*(w: var ECSWorld, s: SparseHandle) =
  ## Deletes an entity from the sparse storage.
  ##
  ## Parameters:
  ## - w: The mutable `ECSWorld` instance.
  ## - s: The `SparseHandle` of the entity to delete.
  assert w.isAlive(s), "deleteEntity: sparse handle is stale or already deleted."
  var ev = w.events
  ev.emitSparseEntityDestroyed(s)
  let sIdx = s.id.toSparseIdx.int
  let sArch = sparseArchAt(w.sparse_arch, sIdx)
  let comps = nodeAt(w.archGraph.nodes, sArch).componentIds
  w.deleteSparseRow(s.id, comps)
  # Increment generation to invalidate handles.
  incSparseGenAt(w.sparse_gens, sIdx)

proc migrateEntity*(w: var ECSWorld, s: SparseHandle, newArch: ArchetypeId) =
  ## Migrates a sparse entity by activating and deactivating the component
  ## slots that differ between its current archetype and `newArch`.
  let sIdx = s.id.toSparseIdx.int
  check(sIdx < w.sparse_arch.len,
    "migrateEntity: sparse entity ID is out of bounds.")
  check(s.gen == sparseGenAt(w.sparse_gens, sIdx),
    "migrateEntity: stale sparse handle.")
  check(newArch.uint16 < w.archGraph.nodes.len.uint16,
    "migrateEntity: target archetype ID is out of bounds.")
  let oldArch = sparseArchAt(w.sparse_arch, sIdx)
  if newArch == oldArch: return

  let oldMask = nodeAt(w.archGraph.nodes, oldArch).mask
  let newMask = nodeAt(w.archGraph.nodes, newArch).mask
  let toActivate = newMask and not oldMask
  let toDeactivate = oldMask and not newMask

  w.deactivateComponentsSparse(s.id, toDeactivate)
  setSparseArchAt(w.sparse_arch, sIdx, newArch)
  w.activateComponentsSparse(s.id, toActivate)

proc migrateEntity*(w: var ECSWorld, entities: openArray[SparseHandle],
    newArch: ArchetypeId) =
  for entity in entities:
    w.migrateEntity(entity, newArch)

proc isAlive*(w: ECSWorld, s: SparseHandle): bool =
  let sIdx = s.id.toSparseIdx.int
  sIdx >= 0 and sIdx < w.sparse_gens.len and
    w.sparseAlive.get(sIdx) and s.gen == sparseGenAt(w.sparse_gens, sIdx)

# ################################################################################################################################################# #
# ################################################### SPARSE/DENSE OPERATIONS ##################################################################### #
# ################################################################################################################################################# #

proc makeDense*(world: var ECSWorld, s: var SparseHandle): DenseHandle =
  ## Converts a Sparse entity into a Dense entity.
  ##
  ## Parameters:
  ## - world: The mutable `ECSWorld` instance.
  ## - s: The `SparseHandle` to convert.
  ##
  var d = world.createDenseEntity(ArchetypeId(0'u16))
  let sIdx = s.id.toSparseIdx.int
  let sArch = sparseArchAt(world.sparse_arch, sIdx)
  world.migrateEntity(d, sArch)

  # Iterate through the component mask to find active components.
  for ci in 0 ..< nodeAt(world.archGraph.nodes, sArch).componentIds.len:
    let id = nodeAt(world.archGraph.nodes, sArch).componentIds[ci]

    # Invoke the specific copy operation (Sparse to Dense).
    # d is a live DenseHandle so d.widx < world.entities.len
    {.assume: d.widx.int >= 0 and d.widx.int < world.entities.len.}
    entryAt(world.registry.entries, id.int).raw.overrideDS(d.id, s.id)

  # Cleanup the original Sparse entity.
  var ev = world.events
  ev.emitDensified(s, d)
  world.deleteEntity(s)

  return d

proc makeSparse*(world: var ECSWorld, d: DenseHandle): SparseHandle =
  ## Converts a Dense entity into a Sparse entity.
  ##
  ## Parameters:
  ## - world: The mutable `ECSWorld` instance.
  ## - d: The `DenseHandle` to convert.
  ##
  # d is a live DenseHandle pointing to a valid Entity and ArchetypeId
  {.assume: d.widx.int >= 0 and d.widx.int < world.entities.len.}
  let dArch = d.obj.archetypeId
  var s = world.createSparseEntity(ArchetypeId(0'u16))
  world.migrateEntity(s, dArch)

  # Iterate through the component mask.
  for id in uncheckedBorrow(nodeAt(world.archGraph.nodes, dArch)).componentIds:
    # Invoke the specific copy operation (Dense to Sparse).
    # d is a live DenseHandle so d.widx < world.entities.len
    {.assume: d.widx.int >= 0 and d.widx.int < world.entities.len.}
    entryAt(world.registry.entries, id.int).raw.overrideSD(s.id, d.id)

  # Cleanup the original Dense entity.
  var ev = world.events
  ev.emitSparsified(d, s)
  # d.widx remains valid until deleteEntity(d) completes
  {.assume: d.widx.int >= 0 and d.widx.int < world.entities.len.}
  world.deleteEntity(d)

  return s
