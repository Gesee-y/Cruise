# ##################################################################################################################################### #
# ##################################################### DENSE ECS LOGICS ############################################################## #
# ##################################################################################################################################### #

# Ensures that an archetype has an associated table partition.
# If none exists, a new partition is created and attached to the archetype node.
proc createPartition(table: var ECSWorld, arch: ArchetypeId): TablePartition =
  let archIdx = arch.int
  var part = table.archGraph.nodes[archIdx].partition
  if part == nil:
    result = TablePartition()
    result.components = @[]
    for cid in table.archGraph.nodes[archIdx].componentIds:
      result.components.add(cid.int)
    table.archGraph.nodes[archIdx].partition = result
  else:
    result = part
  
# Allocates new dense blocks for a partition.
# Each block corresponds to DEFAULT_BLK_SIZE contiguous entity slots.
# The resulting ranges describe which block indices and offsets were allocated.
proc allocateNewBlocks(
  table: var ECSWorld,
  count: int,
  res: var seq[(uint, Range)],
  current: int,
  partition: TablePartition
) =
  check(count >= 0,
    "allocateNewBlocks: count cannot be negative (got " & $count & ").")
  checkWarn(table.blockCount < 60000,
    "allocateNewBlocks: dense blockCount=" & $table.blockCount &
    " is growing very large. Review entity density and archetype fragmentation.")
  var n = count
  let s = n div DEFAULT_BLK_SIZE
  var bc = table.blockCount
  let pl = partition.zones.len
  var c = current

  partition.zones.setLen(pl + s + 1)

  for i in 0..s:
    var trange = default(TableRange)
    let e = min(n, DEFAULT_BLK_SIZE)

    # Register allocated range
    res[c] = ((bc.uint, Range(s: 0, e: e)))
    trange.r.s = 0
    trange.r.e = e
    trange.block_idx = bc
    partition.zones[pl + i] = trange

    # Advance fill index if the block is fully occupied
    if n >= DEFAULT_BLK_SIZE:
      partition.fill_index += 1

    for id in uncheckedBorrow(partition).components:
      if id < table.registry.entries.len:
        table.registry.entries[id].raw.newBlockAt(table.blockCount)

    table.blockCount += 1
    n -= DEFAULT_BLK_SIZE
    inc bc
    inc c

  table.handles.setLen((table.blockCount + 1) * DEFAULT_BLK_SIZE)

# Allocates `n` entities for a given archetype node.
# Reuses partially-filled blocks before allocating new ones.
proc allocateEntities(
  table: var ECSWorld,
  n: int,
  archNode: ArchetypeId
): seq[(uint, Range)] =
  let archIdx = archNode.int
  result = newSeq[(uint, Range)](n div DEFAULT_BLK_SIZE + 1)
  # First allocation for this archetype
  if table.archGraph.nodes[archIdx].partition == nil:
    var partition = createPartition(table, archNode)
    allocateNewBlocks(table, n, result, 0, partition)
  else:
    var m = n
    var partition = table.archGraph.nodes[archIdx].partition

    if partition != nil:
      var current = 0

      # Fill existing blocks
      while m > 0 and partition.fill_index < partition.zones.len:
        let id = partition.zones[partition.fill_index].block_idx
        let e = partition.zones[partition.fill_index].r.e
        let r = min(e + m, DEFAULT_BLK_SIZE)

        partition.zones[partition.fill_index].r.e = r
        result[current] = ((id.uint, Range(s: e, e: r)))

        if r >= DEFAULT_BLK_SIZE:
          partition.fill_index += 1

        m -= r - e
        current += 1

      # Allocate new blocks if necessary
      if m > 0:
        allocateNewBlocks(table, m, result, current, partition)

# Allocates a single dense entity and returns:
# (block index, offset inside block)
proc allocateEntity(
  table: var ECSWorld,
  archNode: ArchetypeId
): (uint, int) =
  var partition = createPartition(table, archNode)
  var fill_index = partition.fill_index

  # Allocate a new block if required
  if fill_index >= partition.zones.len:
    partition.zones.setLen(fill_index + 1)

    for id in uncheckedBorrow(partition).components:
      if id < table.registry.entries.len:
        table.registry.entries[id].raw.newBlockAt(table.blockCount)

    partition.zones[fill_index].block_idx = table.blockCount
    table.blockCount += 1
    table.handles.setLen((table.blockCount + 1) * DEFAULT_BLK_SIZE)

  var zone = addr partition.zones[fill_index]
  let id = zone.block_idx
  let e = zone.r.e

  zone.r.e += 1

  if isFull(zone[]):
    partition.fill_index += 1

  (id.uint, e)

# Deletes a dense entity row.
# Performs swap-remove within the archetype partition.
proc deleteRow(table: var ECSWorld, i: EntityId, arch: ArchetypeId): EntityId =
  result = (0'u).EntityId
  let archIdx = arch.int
  check(arch.int < table.archGraph.nodes.len,
    "deleteRow: archetypeId=" & $arch & " is out of bounds (nodes.len=" &
    $table.archGraph.nodes.len & "). Entity archetypeId field is corrupted.")
  let partition = table.archGraph.nodes[archIdx].partition
  check(partition != nil,
    "deleteRow: archetype " & $arch & " has no partition. " &
    "Entity does not belong to this archetype or was never allocated in it.")
   
  if partition == nil:
    return 

  if partition.zones.len <= partition.fill_index or isEmpty(partition.zones[partition.fill_index]):
    check(partition.fill_index > 0,
      "deleteRow: fill_index would underflow (currently 0) for archetype " & $arch &
      ". The partition is empty — possible double-delete or entity count corruption.")
    partition.fill_index -= 1

  let zone = addr partition.zones[partition.fill_index]
  check(zone.r.e > 0,
    "deleteRow: active zone is empty (r.e=0) for archetype " & $arch &
    " at fill_index=" & $partition.fill_index &
    ". Cannot swap-remove from an empty zone.")

  let last = zone.r.e - 1
  let bid = zone.block_idx.uint
  let lid = makeEntityId(bid, last)

  # Move last entity into the deleted slot
  if lid != i:
    for ci in 0 ..< partition.components.len:
      let id = partition.components[ci]
      if id < table.registry.entries.len:
        let entry = table.registry.entries[id]
        entry.raw.overrideVals(i, lid)

  zone.r.e -= 1
  result = makeEntityId(last.uint, bid)

# Moves a single entity from one archetype partition to another.
# Returns:
# (old swapped entity id, new offset, new block id)
template changePartition(
  table: var ECSWorld,
  i: EntityId,
  oldArch: ArchetypeId,
  newArch: ArchetypeId
): (EntityId, uint, uint) =
  let oldArchIdx = oldArch.int
  let newArchIdx = newArch.int
  check(oldArch.int < table.archGraph.nodes.len,
    "changePartition: source archetypeId=" & $oldArch & " is out of bounds (nodes.len=" &
    $table.archGraph.nodes.len & ").")

  let oldPartition = cast[TablePartition](table.archGraph.nodes[oldArchIdx].partition)
  let newPartition = createPartition(table, newArch)
  let oldComponents = addr oldPartition.components

  # Remove entity from old partition
  if oldPartition.zones.len <= oldPartition.fill_index or
     isEmpty(oldPartition.zones[oldPartition.fill_index]):
    check(oldPartition.fill_index > 0,
      "changePartition: source fill_index would underflow for archetype " & $oldArch &
      ". Source partition is empty — entity may not exist here.")
    oldPartition.fill_index -= 1

  check(oldPartition.fill_index >= 0,
    "changePartition: source partition underflow (fill_index=" &
    $oldPartition.fill_index & ") for archetype " & $oldArch & ".")
  let oldZone = addr oldPartition.zones[oldPartition.fill_index]
  let last = oldZone.r.e - 1
  let blast = oldZone.block_idx

  oldZone.r.e -= 1

  # Ensure destination has space
  if newPartition.zones.len <= newPartition.fill_index:
    let fi = newPartition.fill_index
    newPartition.zones.setLen(fi + 1)
    let bc = table.blockCount
    let nZone = addr newPartition.zones[fi]
    nZone.block_idx = bc
    nZone.r.s = 0
    nZone.r.e = 0

    for id in uncheckedBorrow(newPartition).components:
      if id < table.registry.entries.len:
        let entry = table.registry.entries[id]
        entry.raw.newBlockAt(table.blockCount)

    table.blockCount += 1
    table.handles.setLen((table.blockCount) * DEFAULT_BLK_SIZE)

  let newZone = addr newPartition.zones[newPartition.fill_index]
  let new_id = newZone.r.e.uint
  let bid = newZone.block_idx.uint

  # Copy only components common to both old and new archetypes
  let oldNode = addr table.archGraph.nodes[oldArchIdx]
  let oldMask = oldNode.mask
  let newMask = table.archGraph.nodes[newArchIdx].mask
  let intersection = oldMask and newMask
  let destBase = makeEntityId(bid, new_id)

  if intersection == oldMask:
    # Fast Path: New archetype contains all old components (e.g. addComponent)
    for id in oldNode.componentIds:
      if id < table.registry.entries.len:
        let entry = table.registry.entries[id]
        entry.raw.overrideVals(destBase, i)
  elif intersection == newMask:
    # Fast Path: Old archetype contains all new components (e.g. removeComponent)
    for id in uncheckedBorrow(table.archGraph).nodes[newArchIdx].componentIds:
      if id < table.registry.entries.len:
        let entry = table.registry.entries[id]
        entry.raw.overrideVals(destBase, i)
  else:
    # Slow Path: Partial intersection (unlikely for direct edges)
    for id in oldNode.componentIds:
      if id < table.registry.entries.len:
        if newMask.hasComponent(id):
          let entry = table.registry.entries[id]
          entry.raw.overrideVals(destBase, i)

  # Fix swap-remove in source partition
  if i.slotIndex.int != last:
    for id in oldNode.componentIds:
      if id < table.registry.entries.len:
        let entry = table.registry.entries[id]
        entry.raw.overrideVals(
          i,
          makeEntityId(blast, last)
        )

  newZone.r.e += 1
  if isFull(newZone[]):
    newPartition.fill_index += 1

  (makeEntityId(last.uint, blast.uint), new_id, bid)

# Batch archetype migration for dense entities.
# Moves multiple entities while minimizing component copies.
template changePartition(
  table: var ECSWorld,
  ids: openArray[DenseHandle],
  oldArch: ArchetypeId,
  newArch: ArchetypeId
):(seq[EntityId], seq[EntityId], seq[EntityId]) =
  let oldArchIdx = oldArch.int
  let newArchIdx = newArch.int
  
  check(ids.len > 0, "Batch change with empty handles")

  let oldPartition = cast[TablePartition](table.archGraph.nodes[oldArchIdx].partition)
  let newPartition = createPartition(table, newArch)

  if oldPartition.zones.len <= oldPartition.fill_index:
    check(oldPartition.fill_index > 0,
      "changePartition batch: source fill_index would underflow for archetype " & $oldArch &
      ". Batch is larger than the number of entities in the source partition.")
    oldPartition.fill_index -= 1

  var m = ids.len
  var ofil = oldPartition.fill_index
  var c = 0
  var toSwap = newSeq[EntityId](m)
  var toAdd  = newSeq[EntityId](m)

  # Collect entities to remove from old partition
  while toSwap.len < ids.len:
    check(ofil >= 0,
      "changePartition batch: source partition underflow during batch move. " &
      "More entities requested (" & $ids.len & ") than available in partition.")
    let zone = addr oldPartition.zones[ofil]
    let r = max(0, zone.r.e - m)..<zone.r.e
    let bid = zone.block_idx.uint

    m -= r.b - r.a + 1

    for i in r.a..r.b:
      toSwap[c] = makeId(bid, i)
      inc c

    zone.r.e = r.a
    ofil -= 1 * (m > 0).int

  oldPartition.fill_index = ofil

  # Allocate destination slots
  var nfil = newPartition.fill_index
  m = ids.len
  c = 0

  while toAdd.len < ids.len:
    if nfil >= newPartition.zones.len:
      newPartition.zones.setLen(nfil + 1)
      newPartition.zones[nfil].block_idx = table.blockCount

      for id in uncheckedBorrow(newPartition).components:
        if id < table.registry.entries.len:
          let entry = table.registry.entries[id]
          entry.raw.newBlockAt(table.blockCount)

      table.blockCount += 1
      table.handles.setLen((table.blockCount + 1) * DEFAULT_BLK_SIZE)

    let zone = addr newPartition.zones[nfil]
    let r = zone.r.e ..< min(zone.r.e + m, DEFAULT_BLK_SIZE)
    zone.r.e = r.b + 1
    let bid = zone.block_idx.uint

    nfil += 1 * (r.b == DEFAULT_BLK_SIZE - 1).int

    for i in r.a..r.b:
      toAdd[c] = makeId(bid, i)
      inc c

    m -= r.b - r.a + 1

  newPartition.fill_index = nfil

  # Safety checks before raw pointer operations
  for h in ids:
    check(h.gen == table.generations[h.widx], "DenseHandle contains stale handle.")

  # Perform batched component migration (only common components)
  let oldMask = table.archGraph.nodes[oldArchIdx].mask
  let commonMask = oldMask and table.archGraph.nodes[newArchIdx].mask
  let commonComponents = commonMask.getComponents()
  var eids = newSeq[EntityId](ids.len)

  for i in 0..<ids.len:
    var e = ids[i].obj
    let s = toSwap[i].uint32.toIdx
    let a = toAdd[i].uint32.toIdx
    let eid = e.id.uint32.toIdx 

    eids[i] = e.id
    table.handles[a] = ids[i].widx
    table.handles[eid] = table.handles[s]
    table.entities[table.handles[s]].id = e.id

    e.id = toAdd[i]
    e.archetypeId = newArch

  for id in commonComponents:
    if id < table.registry.entries.len:
      let entry = table.registry.entries[id]
      entry.raw.overrideValsBatch(eids, toSwap, toAdd)

  (eids, toSwap, toAdd)
