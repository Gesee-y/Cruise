# ##################################################################################################################################### #
# ####################################################### SPARSE ECS LOGICS ########################################################### #
# ##################################################################################################################################### #

template sparseEntryAt(entries: seq[ComponentEntry], cid: int): ComponentEntry {.inline.} =
  # ComponentId in sparse operations/masks is assumed registered
  {.assume: cid >= 0 and cid < entries.len.}
  entries[cid]

func popFreeEntity(freeList: var seq[EntityId]): EntityId {.inline.} =
  # Caller checks `table.free_list.len > 0`, which nimsem cannot track across the ref `table`
  {.assume: freeList.len > 0.}
  assert freeList.len > 0
  freeList.pop()

func freeEntityAt(freeList: seq[EntityId], idx: int): EntityId {.inline.} =
  # Cursor is within freeList bounds
  {.assume: idx >= 0 and idx < freeList.len.}
  freeList[idx]

func setFreeEntityAt(freeList: var seq[EntityId], idx: int, eid: EntityId) {.inline.} =
  # Index is within pre-resized freeList
  {.assume: idx >= 0 and idx < freeList.len.}
  freeList[idx] = eid

# Activates a set of components for a single sparse entity index.
# This marks the entity as owning those components without allocating dense storage.
template activateComponentsSparse(table: var ECSWorld, id: EntityId, components:openArray[int]) =
  for cid in components:
    sparseEntryAt(table.registry.entries, cid).raw.activateSparseBit(id)

# Activates components described by an archetype mask.
# Uses bit iteration for fast traversal of active component IDs.
template activateComponentsSparse(table: var ECSWorld, id: EntityId, components:ArchetypeMask) =
  for m in components:
    var mask = m
    while mask != 0:
      let cid = trailingZeroBits(mask)
      sparseEntryAt(table.registry.entries, cid).raw.activateSparseBit(id)
      mask = mask and (mask - 1)

# Batch version of sparse activation.
# Efficiently activates the same set of components for multiple entity indices.
proc activateComponentsSparse(table: var ECSWorld, idxs:openArray[EntityId], components:openArray[ComponentId]) =
  for cid in components:
    sparseEntryAt(table.registry.entries, cid.int).raw.activateSparseBit(idxs)

# Deactivates a set of components for a single sparse entity index.
# This does NOT reclaim entity IDs, only clears component ownership.
template deactivateComponentsSparse(table: var ECSWorld, id: EntityId, components:openArray[ComponentId]) =
  for cid in components:
    sparseEntryAt(table.registry.entries, cid.int).raw.deactivateSparseBit(id)

# Deactivates components described by an archetype mask.
# Uses bit iteration for fast traversal of active component IDs.
template deactivateComponentsSparse(table: var ECSWorld, id: EntityId, components:ArchetypeMask) =
  for m in components:
    var mask = m
    while mask != 0:
      let cid = trailingZeroBits(mask)
      sparseEntryAt(table.registry.entries, cid).raw.deactivateSparseBit(id)
      mask = mask and (mask - 1)

proc allocateSparseEntity*(
  table: ECSWorld,
  compIds: openArray[ComponentId]
): EntityId =
  if table.free_list.len > 0:
    result = popFreeEntity(table.free_list)
    for cid in compIds:
      sparseEntryAt(table.registry.entries, cid.int).raw.activateSparseBit(result)
    table.sparseAlive.set(result.toSparseIdx.int)
  else:
    let blkId = table.max_index shr BIT_DIVIDER
    for cid in compIds:
      sparseEntryAt(table.registry.entries, cid.int).raw.newSparseBlock(blkId, 1'u)

    let count  = UINT_BITS - 1
    let curLen = table.free_list.len
    table.free_list.setLen(curLen + count)
    for i in 0..<count:
      setFreeEntityAt(table.free_list, curLen + i, makeEntityId(blkId, 1 + i))

    result = makeEntityId(blkId, 0)
    table.sparseAlive.set(result.toSparseIdx.int)
    checkWarn(table.max_index < int(high(uint32)) - UINT_BITS * 100,
      "allocateSparseEntity: sparse entity pool nearing uint32 limit " &
      "(max_index=" & $table.max_index & "). " &
      "Recycle sparse entities to avoid exhaustion.")
    table.max_index += UINT_BITS
    table.sparse_gens.setLen(table.max_index)
    table.sparse_arch.setLen(table.max_index)

    for cid in compIds:
      sparseEntryAt(table.registry.entries, cid.int).raw.activateSparseBit(result)

proc allocateSparseEntities*(
  table: ECSWorld,
  count: int,
  compIds: openArray[ComponentId]
): seq[EntityId] =
  result = newSeqOfCap[EntityId](count)
  var free_cursor = table.free_list.len - 1
  var toActivate  = newSeqOfCap[EntityId](count)
  var n           = count

  while n > 0 and free_cursor >= 0:
    let eid = freeEntityAt(table.free_list, free_cursor)
    result.add(eid)
    toActivate.add(eid)
    dec free_cursor
    dec n

  if toActivate.len > 0:
    for cid in compIds:
      sparseEntryAt(table.registry.entries, cid.int).raw.activateSparseBit(toActivate)
    for id in toActivate:
      table.sparseAlive.set(id.toSparseIdx.int)

  table.free_list.setLen(free_cursor + 1)

  var masks: seq[uint] = @[]
  let baseOffset = table.max_index

  while n > 0:
    let toAdd = min(n, UINT_BITS)
    let m     = table.max_index
    let blkId = m shr BIT_DIVIDER
    for i in 0 ..< toAdd:
      let id = makeEntityId(blkId, i)
      result.add(id)
      table.sparseAlive.set(id.toSparseIdx.int)

    let mask = if toAdd == UINT_BITS: high(uint)
               else: (1'u shl toAdd) - 1'u
    masks.add(mask)

    n -= toAdd
    table.max_index += UINT_BITS

    if n <= 0:
      let spare = UINT_BITS - toAdd
      if spare > 0:
        let curLen = table.free_list.len
        table.free_list.setLen(curLen + spare)
        for i in 0..<spare:
          setFreeEntityAt(table.free_list, curLen + i, makeEntityId(blkId, toAdd + i))

  if masks.len > 0:
    for cid in compIds:
      sparseEntryAt(table.registry.entries, cid.int).raw.newSparseBlocks(baseOffset, masks)

  table.sparse_gens.setLen(table.max_index)
  table.sparse_arch.setLen(table.max_index)

# Overrides component values from entity j into entity i
# for all components present in the archetype mask.
# Used during entity migration or structural transformations.
proc overrideComponents(table: var ECSWorld, i, j: EntityId, components: ArchetypeMask) =
  for m in components:
    var mask = m
    while mask != 0:
      let id = trailingZeroBits(mask)
      sparseEntryAt(table.registry.entries, id).raw.overrideVals(i, j)
      mask = mask and (mask - 1)

# Batch deactivation of sparse components for multiple entity indices.
proc deactivateComponentsSparse(table: var ECSWorld, idxs: openArray[EntityId], components: openArray[ComponentId]) =
  for cid in components:
    sparseEntryAt(table.registry.entries, cid.int).raw.deactivateSparseBit(idxs)


# Deletes a sparse entity row.
# The entity ID is recycled and all components are deactivated.
proc deleteSparseRow(table: var ECSWorld, i: EntityId, components: openArray[ComponentId]) =
  table.free_list.add(i)
  table.sparseAlive.unset(i.toSparseIdx.int)
  deactivateComponentsSparse(table, i, components)


