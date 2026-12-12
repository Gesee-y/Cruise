# ##################################################################################################################################### #
# ##################################################### DENSE ECS LOGICS ############################################################## #
# ##################################################################################################################################### #

template denseNodeAt(nodes: seq[ArchetypeNode], idx: int): var ArchetypeNode {.inline.} =
  # ArchetypeId is assumed valid within archGraph.nodes
  {.assume: idx >= 0 and idx < nodes.len.}
  nodes[idx]

func denseSetPartition(nodes: var seq[ArchetypeNode], idx: int, p: TablePartition) {.inline.} =
  # ArchetypeId is assumed valid within archGraph.nodes
  {.assume: idx >= 0 and idx < nodes.len.}
  nodes[idx].partition = p

template denseZone(zones: var seq[TableRange], idx: int): var TableRange {.inline.} =
  # fill_index is maintained within partition.zones bounds
  {.assume: idx >= 0 and idx < zones.len.}
  zones[idx]

func denseZonePtr(zones: var seq[TableRange], idx: int): ptr TableRange {.inline.} =
  # fill_index is maintained within partition.zones bounds
  {.assume: idx >= 0 and idx < zones.len.}
  addr zones[idx]

func denseSetZone(zones: var seq[TableRange], idx: int, v: TableRange) {.inline.} =
  # Zone index is within pre-resized partition.zones
  {.assume: idx >= 0 and idx < zones.len.}
  zones[idx] = v

func denseSetRes(res: var seq[(uint, Range)], c: int, v: (uint, Range)) {.inline.} =
  # Allocation result seq is pre-sized for the number of blocks needed
  {.assume: c >= 0 and c < res.len.}
  res[c] = v

template denseEntryAt(entries: seq[ComponentEntry], id: int): var ComponentEntry {.inline.} =
  # ComponentId in partition/archetype is assumed registered
  {.assume: id >= 0 and id < entries.len.}
  entries[id]

template denseHandleAt(handles: seq[uint32], idx: int): uint32 {.inline.} =
  # Dense slot index is within allocated handles capacity
  {.assume: idx >= 0 and idx < handles.len.}
  handles[idx]

func denseSetHandle(handles: var seq[uint32], idx: int, widx: uint32) {.inline.} =
  # Dense slot index is within allocated handles capacity
  {.assume: idx >= 0 and idx < handles.len.}
  handles[idx] = widx

func denseGenAt(gens: seq[uint16], idx: int): uint16 {.inline.} =
  # DenseHandle widx is within generations capacity
  {.assume: idx >= 0 and idx < gens.len.}
  gens[idx]

func denseSetEntityId(entities: var seq[Entity], idx: int, id: EntityId) {.inline.} =
  # World entity index stored in handles is within entities capacity
  {.assume: idx >= 0 and idx < entities.len.}
  entities[idx].id = id

# Ensures that an archetype has an associated table partition.
# If none exists, a new partition is created and attached to the archetype node.
proc createPartition(table: var ECSWorld, arch: ArchetypeId): TablePartition =
  let archIdx = arch.int
  template node: untyped = denseNodeAt(table.archGraph.nodes, archIdx)
  var part = node.partition
  if part == nil:
    result = TablePartition()
    result.components = @[]
    for cid in uncheckedBorrow(node).componentIds:
      result.components.add(cid.int)
    denseSetPartition(table.archGraph.nodes, archIdx, result)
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

  # `s = count div DEFAULT_BLK_SIZE` is non-negative and well below `high(int)`
  {.assume: s >= 0 and s < high(int).}
  for i in 0..s:
    var trange = default(TableRange)
    let e = min(n, DEFAULT_BLK_SIZE)

    # Register allocated range
    denseSetRes(res, c, ((bc.uint, Range(s: 0, e: e))))
    trange.r.s = 0
    trange.r.e = e
    trange.block_idx = bc
    denseSetZone(partition.zones, pl + i, trange)

    # Advance fill index if the block is fully occupied
    if n >= DEFAULT_BLK_SIZE:
      partition.fill_index += 1

    for id in uncheckedBorrow(partition).components:
      if id < table.registry.entries.len:
        let blk = table.blockCount
        # blockCount is monotonically non-negative
        {.assume: blk >= 0.}
        denseEntryAt(table.registry.entries, id).raw.newBlockAt(blk)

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
  template node: untyped = denseNodeAt(table.archGraph.nodes, archIdx)
  if node.partition == nil:
    var partition = createPartition(table, archNode)
    allocateNewBlocks(table, n, result, 0, partition)
  else:
    var m = n
    var partition = node.partition

    if partition != nil:
      var current = 0

      # Fill existing blocks
      while m > 0 and partition.fill_index < partition.zones.len:
        template z: untyped = denseZone(partition.zones, partition.fill_index)
        let id = z.block_idx
        let e = z.r.e
        let r = min(e + m, DEFAULT_BLK_SIZE)

        z.r.e = r
        denseSetRes(result, current, ((id.uint, Range(s: e, e: r))))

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
        let blk = table.blockCount
        # blockCount is monotonically non-negative
        {.assume: blk >= 0.}
        denseEntryAt(table.registry.entries, id).raw.newBlockAt(blk)

    denseZone(partition.zones, fill_index).block_idx = table.blockCount
    table.blockCount += 1
    table.handles.setLen((table.blockCount + 1) * DEFAULT_BLK_SIZE)

  template zone: untyped = denseZone(partition.zones, fill_index)
  let id = zone.block_idx
  let e = zone.r.e

  zone.r.e += 1

  if isFull(zone):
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
  let partition = denseNodeAt(table.archGraph.nodes, archIdx).partition
  check(partition != nil,
    "deleteRow: archetype " & $arch & " has no partition. " &
    "Entity does not belong to this archetype or was never allocated in it.")
   
  if partition == nil:
    return 

  if partition.zones.len <= partition.fill_index or isEmpty(denseZone(partition.zones, partition.fill_index)):
    check(partition.fill_index > 0,
      "deleteRow: fill_index would underflow (currently 0) for archetype " & $arch &
      ". The partition is empty, possible double-delete or entity count corruption.")
    partition.fill_index -= 1

  template zone: untyped = denseZone(partition.zones, partition.fill_index)
  check(zone.r.e > 0,
    "deleteRow: active zone is empty (r.e=0) for archetype " & $arch &
    " at fill_index=" & $partition.fill_index &
    ". Cannot swap-remove from an empty zone.")

  let last = zone.r.e - 1
  let bid = zone.block_idx.uint
  let lid = makeEntityId(bid, last)

  # Move last entity into the deleted slot and carry its change state.
  let comps = partition.components
  for ci in 0 ..< comps.len:
    let id = comps[ci]
    if id < table.registry.entries.len:
      template raw: untyped = denseEntryAt(table.registry.entries, id).raw
      if lid != i:
        raw.overrideVals(i, lid)
        raw.moveDenseChange(i, lid)
      else:
        raw.clearDenseChange(i)

  zone.r.e -= 1
  result = lid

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

  let oldPartition = cast[TablePartition](denseNodeAt(table.archGraph.nodes, oldArchIdx).partition)
  let newPartition = createPartition(table, newArch)
  let oldComponents = addr oldPartition.components

  # Remove entity from old partition
  if oldPartition.zones.len <= oldPartition.fill_index or
     isEmpty(denseZonePtr(oldPartition.zones, oldPartition.fill_index)[]):
    check(oldPartition.fill_index > 0,
      "changePartition: source fill_index would underflow for archetype " & $oldArch &
      ". Source partition is empty, entity may not exist here.")
    oldPartition.fill_index -= 1

  check(oldPartition.fill_index >= 0,
    "changePartition: source partition underflow (fill_index=" &
    $oldPartition.fill_index & ") for archetype " & $oldArch & ".")
  let oldZone = denseZonePtr(oldPartition.zones, oldPartition.fill_index)
  let last = oldZone.r.e - 1
  let blast = oldZone.block_idx

  oldZone.r.e -= 1

  # Ensure destination has space
  if newPartition.zones.len <= newPartition.fill_index:
    let fi = newPartition.fill_index
    newPartition.zones.setLen(fi + 1)
    let bc = table.blockCount
    let nZone = denseZonePtr(newPartition.zones, fi)
    nZone.block_idx = bc
    nZone.r.s = 0
    nZone.r.e = 0

    for id in uncheckedBorrow(newPartition).components:
      if id < table.registry.entries.len:
        let blk = table.blockCount
        # blockCount is monotonically non-negative
        {.assume: blk >= 0.}
        denseEntryAt(table.registry.entries, id).raw.newBlockAt(blk)

    table.blockCount += 1
    table.handles.setLen((table.blockCount) * DEFAULT_BLK_SIZE)

  let newZone = denseZonePtr(newPartition.zones, newPartition.fill_index)
  let new_id = newZone.r.e.uint
  let bid = newZone.block_idx.uint

  # Copy only components common to both old and new archetypes
  let oldNode = denseNodeAt(table.archGraph.nodes, oldArchIdx)
  let newNode = denseNodeAt(table.archGraph.nodes, newArchIdx)
  let oldMask = oldNode.mask
  let newMask = newNode.mask
  let intersection = oldMask and newMask
  let destBase = makeEntityId(bid, new_id)

  if intersection == oldMask:
    # Fast Path: New archetype contains all old components (e.g. addComponent)
    for id in oldNode.componentIds:
      if id < table.registry.entries.len:
        denseEntryAt(table.registry.entries, id.int).raw.overrideVals(destBase, i)
  elif intersection == newMask:
    # Fast Path: Old archetype contains all new components (e.g. removeComponent)
    for id in newNode.componentIds:
      if id < table.registry.entries.len:
        denseEntryAt(table.registry.entries, id.int).raw.overrideVals(destBase, i)
  else:
    # Slow Path: Partial intersection (unlikely for direct edges)
    for id in oldNode.componentIds:
      if id < table.registry.entries.len:
        if newMask.hasComponent(id):
          denseEntryAt(table.registry.entries, id.int).raw.overrideVals(destBase, i)

  # Fix swap-remove in source partition
  if i.slotIndex.int != last:
    for id in oldNode.componentIds:
      if id < table.registry.entries.len:
        denseEntryAt(table.registry.entries, id.int).raw.overrideVals(
          i,
          makeEntityId(blast, last)
        )

  newZone.r.e += 1
  if isFull(newZone[]):
    newPartition.fill_index += 1

  (makeEntityId(blast.uint, last.uint), new_id, bid)

# Batch archetype migration for dense entities.
# Moves multiple entities while minimizing component copies.
template changePartition(
  table: var ECSWorld,
  ids: openArray[DenseHandle],
  oldArch: ArchetypeId,
  newArch: ArchetypeId
): (seq[EntityId], seq[EntityId], seq[EntityId]) =
  let oldArchIdx = oldArch.int
  let newArchIdx = newArch.int
  
  check(ids.len > 0, "Batch change with empty handles")

  let oldPartition = cast[TablePartition](denseNodeAt(table.archGraph.nodes, oldArchIdx).partition)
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
  while c < ids.len:
    check(ofil >= 0,
      "changePartition batch: source partition underflow during batch move. " &
      "More entities requested (" & $ids.len & ") than available in partition.")
    let zone = denseZonePtr(oldPartition.zones, ofil)
    let r = max(0, zone.r.e - m)..<zone.r.e
    let bid = zone.block_idx.uint

    m -= r.b - r.a + 1

    let rb = r.b
    # `rb < zone.r.e <= DEFAULT_BLK_SIZE < high(int)`
    {.assume: rb < high(int).}
    for i in r.a..rb:
      # `toSwap` is pre-sized to `ids.len` and `c` advances once per slot up to `ids.len`
      {.assume: c >= 0 and c < toSwap.len.}
      toSwap[c] = makeEntityId(bid, i.uint)
      inc c

    zone.r.e = r.a
    ofil -= 1 * (m > 0).int

  oldPartition.fill_index = ofil

  # Allocate destination slots
  var nfil = newPartition.fill_index
  m = ids.len
  c = 0

  while c < ids.len:
    if nfil >= newPartition.zones.len:
      newPartition.zones.setLen(nfil + 1)
      let nz = denseZonePtr(newPartition.zones, nfil)
      nz.block_idx = table.blockCount

      for id in uncheckedBorrow(newPartition).components:
        if id < table.registry.entries.len:
          let blk = table.blockCount
          # blockCount is monotonically non-negative
          {.assume: blk >= 0.}
          denseEntryAt(table.registry.entries, id).raw.newBlockAt(blk)

      table.blockCount += 1
      table.handles.setLen((table.blockCount + 1) * DEFAULT_BLK_SIZE)

    let zone = denseZonePtr(newPartition.zones, nfil)
    let r = zone.r.e ..< min(zone.r.e + m, DEFAULT_BLK_SIZE)
    zone.r.e = r.b + 1
    let bid = zone.block_idx.uint

    nfil += 1 * (r.b == DEFAULT_BLK_SIZE - 1).int

    let rb = r.b
    # `rb < DEFAULT_BLK_SIZE < high(int)`
    {.assume: rb < high(int).}
    for i in r.a..rb:
      # `toAdd` is pre-sized to `ids.len` and `c` advances once per slot up to `ids.len`
      {.assume: c >= 0 and c < toAdd.len.}
      toAdd[c] = makeEntityId(bid, i.uint)
      inc c

    m -= r.b - r.a + 1

  newPartition.fill_index = nfil

  # Safety checks before raw pointer operations
  for h in ids:
    check(h.gen == denseGenAt(table.generations, h.widx.int), "DenseHandle contains stale handle.")

  # Perform batched component migration (only common components)
  let oldMask = denseNodeAt(table.archGraph.nodes, oldArchIdx).mask
  let commonMask = oldMask and denseNodeAt(table.archGraph.nodes, newArchIdx).mask
  let commonComponents = commonMask.getComponents()
  var eids = newSeqOfCap[EntityId](ids.len)

  var i = 0
  for h in ids:
    # `toSwap` and `toAdd` were allocated with length `ids.len` (prover doesn't track newSeq length)
    {.assume: i >= 0 and i < toSwap.len and i < toAdd.len.}
    let s = toSwap[i].toDenseIdx.int
    let a = toAdd[i].toDenseIdx.int
    let addEid = toAdd[i]
    var e = h.obj
    let eid = e.id.toDenseIdx.int

    eids.add(e.id)
    denseSetHandle(table.handles, a, h.widx)
    let swappedWidx = denseHandleAt(table.handles, s)
    denseSetHandle(table.handles, eid, swappedWidx)
    denseSetEntityId(table.entities, swappedWidx.int, e.id)

    e.id = addEid
    e.archetypeId = newArch
    inc i

  for id in commonComponents:
    if id < table.registry.entries.len:
      denseEntryAt(table.registry.entries, id.int).raw.overrideValsBatch(eids, toSwap, toAdd)

  (eids, toSwap, toAdd)
