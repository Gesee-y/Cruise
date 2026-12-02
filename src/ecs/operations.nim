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

# ################################################################################################################################################# #
# ########################################################### DENSE OPERATIONS #################################################################### #
# ################################################################################################################################################# #

proc createDenseEntity*(w: ECSWorld, arch: ArchetypeId): DenseHandle =
  var world = w
  let pid = world.getStableEntity()
  let (bid, id) = allocateEntity(world, arch)
  let idx = id.uint mod DEFAULT_BLK_SIZE.uint + bid.uint * DEFAULT_BLK_SIZE.uint
  var e = addr world.entities[pid]

  world.handles[idx] = pid
  e.id = makeId(bid, id)
  e.archetypeId = arch

  var d = DenseHandle(widx: pid, gen: world.generations[pid], world: world)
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
  var world = w
  result = newSeqOfCap[DenseHandle](n)
  let pids = getStableEntities(world, n)
  let res = allocateEntities(world, n, arch)
  var current = 0

  for (bid, r) in res:
    for id in r.s..<r.e:
      let pid = pids[current]
      let idx = id.uint mod DEFAULT_BLK_SIZE.uint + bid * DEFAULT_BLK_SIZE.uint
      var e = addr world.entities[pid]

      world.handles[idx] = pid
      e.id = makeId(bid, id)
      e.archetypeId = arch

      result.add(DenseHandle(world: world, widx: pid, gen: world.generations[pid]))
      current += 1

proc createDenseEntities*(w: ECSWorld, n: int, comps: openArray[ComponentId]): seq[DenseHandle] =
  let arch = w.archGraph.findArchetype(comps)
  result = w.createDenseEntities(n, arch)

proc createDenseEntities*[C: tuple](w: var ECSWorld, n: int,
    components: C): seq[DenseHandle] =
  result = newSeqOfCap[DenseHandle](n)
  for _ in 0..<n:
    result.add(w.createDenseEntity(components))

template deleteEntity*(world: var ECSWorld, d: DenseHandle) =
  ## Immediately deletes an entity from the dense storage.
  ##
  ## This operation performs a "swap-and-pop" at the block level to maintain memory contiguity.
  ## The generation counter is incremented to invalidate existing handles (stale references).
  ##
  ## Parameter:
  ## - world: The mutable `ECSWorld` instance.
  ## - d: The `DenseHandle` of the entity to delete.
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
  let (bid, id) = e.id.getDenseMeta
  # Both the deleted slot (id + bid*DEFAULT_BLK_SIZE) and swapped slot `l` are within allocated handles,
  # and handles[l] points to a valid entity index in world.entities
  #{.assume: l < world.handles.len.uint and (id + bid*DEFAULT_BLK_SIZE.uint) < world.handles.len.uint.}
  world.handles[id + bid*DEFAULT_BLK_SIZE.uint] = world.handles[l.int]

  # Update the ID of the moved entity so it matches its new memory location.
  #{.assume: world.handles[l].int < world.entities.len.}
  world.entities[world.handles[l.int]].id = e.id

  # Increment the generation to mark the old ID as "dead" and invalidate handles.
  world.generations[d.widx] += 1.uint16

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
  check(world.generations[d.wid] == d.gen,
    "migrateEntity: stale handle. Stored gen=" & $world.generations[d.wid] &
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
    world.handles[id+bid*DEFAULT_BLK_SIZE.uint] = world.handles[e.id.uint32.toIdx]

    # The handle at the *old* location (now occupied by the swapped entity) must point to that entity.
    world.handles[eid+beid*DEFAULT_BLK_SIZE.uint] = world.handles[lst.int]

    # Update the ID of the swapped entity to reflect its new physical position (the old spot).
    world.entities[world.handles[lst.int]].id = e.id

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
    "removeComponent: component list is empty — no structural change will occur.")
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
  var componentIds: seq[ComponentId]
  for _, component in fieldPairs(components):
    componentIds.add(world.registerComponent(typeof(component)))
  world.addComponent(d, componentIds)
  for _, component in fieldPairs(components):
    world.set(d, component)

proc removeComponent*[C: tuple](world: var ECSWorld, d: DenseHandle,
    components: typedesc[C]) =
  var componentIds: seq[ComponentId]
  for _, component in fieldPairs(default(C)):
    componentIds.add(world.registry.toComponentId(typeof(component)))
  world.removeComponent(d, componentIds)

# ################################################################################################################################################# #
# ######################################################### SPARSE OPERATIONS ##################################################################### #
# ################################################################################################################################################# #

proc createSparseEntity*(world: var ECSWorld, arch: ArchetypeId): SparseHandle =
  let id = allocateSparseEntity(world, world.archGraph.nodes[arch.uint16].componentIds)
  let idx = id.uint32.toIdx
  let gen = world.sparse_gens[idx]

  var s = SparseHandle()
  s.id = id
  s.gen = gen
  world.sparse_arch[idx] = arch
  var ev = world.events
  ev.emitSparseEntityCreated(s)
  s

proc createSparseEntity*(world: var ECSWorld,
    comps: openArray[int]): SparseHandle =
  let archID = world.archGraph.findArchetype(comps)
  world.createSparseEntity(archID)

proc createSparseEntity*[C: tuple](world: var ECSWorld,
    components: C): SparseHandle =
  var componentIds: seq[int]
  for _, component in fieldPairs(components):
    componentIds.add(world.registerComponent(typeof(component)))
  result = world.createSparseEntity(componentIds)
  for _, component in fieldPairs(components):
    world.set(result, component)

proc createSparseEntities*(world: ECSWorld, n: int, archID: ArchetypeId): seq[SparseHandle] =
  let ranges = allocateSparseEntities(world, n, world.archGraph.nodes[archID.uint16].componentIds)

  result = newSeq[SparseHandle](n)
  var current = 0
  for id in ranges:
    let idx = id.uint.toIdx
    let gen = world.sparse_gens[idx]
    world.sparse_arch[idx] = archID
    result[current] = SparseHandle(id: id, gen: gen)
    current += 1

proc createSparseEntities*(world: ECSWorld, n: int,
    comps: openArray[ComponentId]): seq[SparseHandle] =
  let archID = world.archGraph.findArchetype(comps)
  world.createSparseEntities(n, archID)

proc createSparseEntities*[C: tuple](world: var ECSWorld, n: int,
    components: C): seq[SparseHandle] =
  result = newSeqOfCap[SparseHandle](n)
  for _ in 0..<n:
    result.add(world.createSparseEntity(components))

proc addComponent*(world: var ECSWorld, s: SparseHandle,
    addedComps: openArray[ComponentId]) =
  ## Adds sparse components by migrating the entity to the resulting archetype.
  let currentArch = world.sparse_arch[s.id.uint32.toIdx]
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
  let currentArch = world.sparse_arch[s.id.uint32.toIdx]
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

proc removeComponent*[C: tuple](world: var ECSWorld, s: SparseHandle,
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

proc removeComponent*[C: tuple](world: var ECSWorld,
    entities: openArray[SparseHandle], components: typedesc[C]) =
  for entity in entities:
    world.removeComponent(entity, components)

proc deleteEntity*(w: var ECSWorld, s: SparseHandle) =
  ## Deletes an entity from the sparse storage.
  ##
  ## Parameters:
  ## - w: The mutable `ECSWorld` instance.
  ## - s: The `SparseHandle` of the entity to delete.
  var ev = w.events
  ev.emitSparseEntityDestroyed(s)
  let comps = w.archGraph.nodes[w.sparse_arch[s.id.uint32.toIdx].int].componentIds
  w.deleteSparseRow(s.id, comps)
  # Increment generation to invalidate handles.
  w.sparse_gens[s.id.uint32.toIdx] += 1

proc migrateEntity*(w: var ECSWorld, s: SparseHandle, newArch: ArchetypeId) =
  ## Migrates a sparse entity by activating and deactivating the component
  ## slots that differ between its current archetype and `newArch`.
  check(s.id.uint32.toIdx.uint32 < w.sparse_arch.len.uint32,
    "migrateEntity: sparse entity ID is out of bounds.")
  check(s.gen == w.sparse_gens[s.id.uint32.toIdx],
    "migrateEntity: stale sparse handle.")
  check(newArch.uint16 < w.archGraph.nodes.len.uint16,
    "migrateEntity: target archetype ID is out of bounds.")
  # s.id, oldArch, and newArch were validated by the checks above
  #{.assume: uint64(s.id) < uint64(w.sparse_arch.len) and uint64(newArch) < uint64(w.archGraph.nodes.len).}
  let oldArch = w.sparse_arch[s.id.uint32.toIdx]
  if newArch == oldArch: return

  #{.assume: uint64(oldArch) < uint64(w.archGraph.nodes.len).}
  let oldMask = w.archGraph.nodes[oldArch.int].mask
  let newMask = w.archGraph.nodes[newArch.int].mask
  let toActivate = newMask and not oldMask
  let toDeactivate = oldMask and not newMask

  #{.assume: s.id.int >= 0.}
  w.deactivateComponentsSparse(s.id, toDeactivate)
  w.sparse_arch[s.id.uint32.toIdx] = newArch
  w.activateComponentsSparse(s.id, toActivate)

proc migrateEntity*(w: var ECSWorld, entities: openArray[SparseHandle],
    newArch: ArchetypeId) =
  for entity in entities:
    w.migrateEntity(entity, newArch)

proc isAlive*(w: ECSWorld, s: SparseHandle): bool =
  s.id.uint32.toIdx.uint32 < w.sparse_gens.len.uint32 and s.gen == w.sparse_gens[s.id.uint32.toIdx.uint32]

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
  # s.id is a live sparse handle within sparse_arch and references a valid archetype node
  #{.assume: uint64(s.id) < uint64(world.sparse_arch.len).}
  let sArch = world.sparse_arch[s.id.uint32.toIdx]
  #{.assume: uint64(sArch) < uint64(world.archGraph.nodes.len).}
  world.migrateEntity(d, sArch)

  # Iterate through the component mask to find active components.
  let comps = world.archGraph.nodes[sArch.int].componentIds
  for ci in 0 ..< comps.len:
    #{.assume: ci >= 0 and ci < comps.len.}
    let id = comps[ci]
    #{.assume: id.int >= 0 and id.int < world.registry.entries.len.}
    var entry = world.registry.entries[id]

    # Invoke the specific copy operation (Sparse to Dense).
    entry.raw.overrideDS(d.id, s.id)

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
  # d is a live DenseHandle pointing to a valid entity and archetype node
  #{.assume: uint64(d.widx) < uint64(world.entities.len).}
  let dArch = d.obj.archetypeId
  #{.assume: uint64(dArch) < uint64(world.archGraph.nodes.len).}
  var comps = world.archGraph.nodes[dArch.int].componentIds
  var s = world.createSparseEntity(ArchetypeId(0'u16))
  world.migrateEntity(s, dArch)

  # Iterate through the component mask.
  for id in comps:
    # Archetype componentIds only contain registered component IDs
    #{.assume: id.int >= 0 and id.int < world.registry.entries.len.}
    var entry = world.registry.entries[id]

    # Invoke the specific copy operation (Dense to Sparse).
    entry.raw.overrideSD(s.id, d.id)

  # Cleanup the original Dense entity.
  var ev = world.events
  ev.emitSparsified(d, s)
  # d.widx remains valid until deleteEntity(d) completes
  #{.assume: uint64(d.widx) < uint64(world.entities.len).}
  world.deleteEntity(d)

  return s
