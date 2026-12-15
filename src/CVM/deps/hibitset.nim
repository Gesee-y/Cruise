  # ######################################################################################################################################### #
 # ########################################################### ALLOCATOR HIBITSET ########################################################## #
# ######################################################################################################################################### #

{.feature: "staticContracts".}
import std/[assertions]

const
  L0_BITS*  = 4
  L0_SHIFT* = 2
  L0_MASK*  = 3
  L1_MASK* = L0_BITS*L0_BITS - 1
  L2_MASK* = L0_BITS*L0_BITS*L0_BITS - 1
  L0_FULL*  = 0xF.uint8
  MAX_IDX* = high(int)
  MAX_L0 = MAX_IDX shr L0_SHIFT 

type
  ## A 4-bit Hierarchical bitset for allocation
  ## Allows us to quickly get an available memory chuck when allocating
  BitBlock = uint8
  CAHiBitSet* = object
    layer0: seq[uint8] # Get to know if 4 bits are used
    layer1: seq[uint8] # Get to know if 16 bits are used
    layer2: seq[uint8] # Get to know if 64 bits are used
  AllocPos* = range[0..MAX_IDX-1]

func firstSetBit(v: BitBlock): int {.inline.} =
  ## Returns the index of the least significant set bit. `v` must be non-zero.
  var bits = v
  result = 0
  while (bits and BitBlock(1)) == 0:
    inc result
    bits = bits shr 1

func len*(h: CAHiBitSet): int {.inline.} =
  ## Total capacity of the bitset in bits.
  result = h.layer0.len * L0_BITS

# ---------- internal growth helper ----------

func ensureCapacity(h: var CAHiBitSet, idx: Natural) {.requires: idx < MAX_IDX.} =
  let neededL0 = (idx shr L0_SHIFT) + 1
  if neededL0 > h.layer0.len:
    h.layer0.setLen(neededL0)
  let neededL1 = (neededL0 + L0_BITS - 1) shr L0_SHIFT
  if neededL1 > h.layer1.len:
    h.layer1.setLen(neededL1)
  let neededL2 = (neededL1 + L0_BITS - 1) shr L0_SHIFT
  if neededL2 > h.layer2.len:
    h.layer2.setLen(neededL2)

# ---------- bit manipulation ----------

func unsafeSet*(h: var CAHiBitSet, idx: Natural) {.requires: idx < MAX_IDX.} =
  ## Sets the bit at `idx` to 1 without checking len or growing.
  let l0Idx  = idx shr L0_SHIFT
  let bitPos = idx and L0_MASK

  assert l0Idx < h.layer0.len, "unsafeSet: `idx` is out of bound"
  {.assume: l0Idx < h.layer0.len.}
  h.layer0[l0Idx] = h.layer0[l0Idx] or (BitBlock(1) shl bitPos)

  let l1Idx  = l0Idx shr L0_SHIFT
  assert l1Idx < h.layer1.len, "unsafeSet: `idx` is out of bound"
  {.assume: l1Idx < h.layer1.len.}
  h.layer1[l1Idx] = h.layer1[l1Idx] or (BitBlock(1) shl (l0Idx and L0_MASK))

  let l2Idx  = l1Idx shr L0_SHIFT
  assert l2Idx < h.layer2.len, "unsafeSet: `idx` is out of bound"
  {.assume: l2Idx < h.layer2.len.}
  h.layer2[l2Idx] = h.layer2[l2Idx] or (BitBlock(1) shl (l1Idx and L0_MASK))

func set*(h: var CAHiBitSet, idx: Natural) {.requires: idx < MAX_IDX.} =
  ## Sets the bit at `idx` to 1. Grows automatically.
  h.ensureCapacity(idx)
  h.unsafeSet(idx)
  
func unset*(h: var CAHiBitSet, idx: Natural) {.requires: idx < MAX_IDX.} =
  ## Sets the bit at `idx` to 0.
  ## Propagates the clearing up through layer1 / layer2 when a block empties.
  if idx < h.len:
    # Since `idx < h.len` then all the following assumptions hold
    let l0Idx  = idx   shr L0_SHIFT
    let bitPos = idx   and L0_MASK

    {.assume: l0Idx < h.layer0.len.}
    h.layer0[l0Idx] = h.layer0[l0Idx] and not (BitBlock(1) shl bitPos)

    if h.layer0[l0Idx] == 0:
      let l1Idx = l0Idx shr L0_SHIFT
      
      {.assume: l1Idx < h.layer1.len.}
      h.layer1[l1Idx] = h.layer1[l1Idx] and not (BitBlock(1) shl (l0Idx and L0_MASK))

      if h.layer1[l1Idx] == 0:
        let l2Idx = l1Idx shr L0_SHIFT

        {.assume: l2Idx < h.layer2.len.}
        h.layer2[l2Idx] = h.layer2[l2Idx] and not (BitBlock(1) shl (l1Idx and L0_MASK))

func setL0Block*(h: var CAHiBitSet, l0Idx: Natural, value: BitBlock) {.requires: l0Idx < MAX_L0, inline.} =
  ## Sets an entire layer0 block and updates layer1 / layer2 accordingly..
  
  # This check assure us that l0Idx is always in bounds
  # So we can safely assume afterward
  if (l0Idx + 1) > h.layer0.len:
    h.ensureCapacity(l0Idx shl L0_SHIFT)

  {.assume: l0Idx < h.layer0.len.}
  h.layer0[l0Idx] = value

  let l1Idx  = l0Idx shr L0_SHIFT
  let l1Bit  = l0Idx and L0_MASK

  {.assume: l1Idx < h.layer1.len.}
  if value != 0:
    h.layer1[l1Idx] = h.layer1[l1Idx] or  (BitBlock(1) shl l1Bit)
  else:
    h.layer1[l1Idx] = h.layer1[l1Idx] and not (BitBlock(1) shl l1Bit)

  let l2Idx  = l1Idx shr L0_SHIFT
  let l2Bit  = l1Idx and L0_MASK
  
  {.assume: l2Idx < h.layer2.len.}
  if h.layer1[l1Idx] != 0:
    h.layer2[l2Idx] = h.layer2[l2Idx] or  (BitBlock(1) shl l2Bit)
  else:
    h.layer2[l2Idx] = h.layer2[l2Idx] and not (BitBlock(1) shl l2Bit)

func get*(h: CAHiBitSet, idx: Natural): bool {.requires: idx < MAX_IDX, inline.} =
  ## Returns true if the bit at `idx` is set. Time complexity: O(1)
  if idx >= h.len: return false
  let l0Idx  = idx shr L0_SHIFT
  let bitPos = idx and L0_MASK
  let mask = BitBlock(1) shl bitPos

  # From the early return above, this can safely be assumed
  {.assume: l0Idx < h.layer0.len.}
  (h.layer0[l0Idx] and mask) != 0

func getL0*(h: CAHiBitSet, l0Idx: Natural): BitBlock {.requires: l0Idx < MAX_L0, inline.} =
  ## Returns the raw block at layer0 index `l0Idx`.
  if l0Idx >= h.layer0.len: return 0

  {.assume: l0Idx < h.layer0.len.}
  h.layer0[l0Idx]

func clear*(h: var CAHiBitSet) =
  ## Resets all bits to 0. Time complexity: O(n)
  for i in 0..<h.layer0.len: h.layer0[i] = 0
  for i in 0..<h.layer1.len: h.layer1[i] = 0
  for i in 0..<h.layer2.len: h.layer2[i] = 0

func getSpace*(c: var CAHiBitSet, size: Natural = 4, elemSize: Natural = 0): AllocPos =
  ## Return the starting point of the index with enough space for the request.
  ## `size` in words (needed slots = size * 2)
  if size <= 0: return 0
  var slot = 0
  var count = 0
  let alignment = max(1, if elemSize <= 0: size else: elemSize)

  while true:
    # This is a structural invariant, `slot` is persistent while `count` reset at each loop
    assert slot >= count, "getSpace: Invariant `slot >= count violated"
    {.assume: slot >= 0 and slot >= count.}
    if slot >= c.len:

      # We ensure slot is aligned with the size
      while slot mod alignment != 0:
        slot += 1

      let required = slot + size

      assert required < MAX_IDX and required > 0, "getSpace: `required` slot overflowed"
      {.assume: required < MAX_IDX and required >= 0.}
      c.ensureCapacity(required)
      return slot

    # Hierarchy acceleration when count == 0:
    # Checks if the current layer is full to skip 64 slot at once
    if count == 0 and (slot and L2_MASK) == 0:
      let l2Idx = slot shr (L0_SHIFT*3)
      if l2Idx < c.layer2.len and c.layer2[l2Idx] == L0_FULL:
        slot += L0_BITS*L0_BITS*L0_BITS
        continue

    if count == 0 and (slot and L1_MASK) == 0:
      let l1Idx = slot shr (L0_SHIFT*2)
      if l1Idx < c.layer1.len and c.layer1[l1Idx] == L0_FULL:
        slot += L0_BITS*L0_BITS
        continue

    if count == 0 and (slot and L0_MASK) == 0:
      let l0Idx = slot shr L0_SHIFT
      if l0Idx < c.layer0.len and c.layer0[l0Idx] == L0_FULL:
        slot += L0_BITS
        continue

    # Fast forward full free blocks when aligned and fitting into needed size:
    if (slot and L1_MASK) == 0 and count + L0_BITS*L0_BITS <= size:
      let l1Idx = slot shr (L0_SHIFT*2)
      if l1Idx < c.layer1.len and c.layer1[l1Idx] == 0:
        count += L0_BITS*L0_BITS
        slot += L0_BITS*L0_BITS
        if count >= size:
          return slot - count
        continue

    if (slot and L0_MASK) == 0 and count + L0_BITS <= size:
      let l0Idx = slot shr 2
      if l0Idx < c.layer0.len and c.layer0[l0Idx] == 0:
        count += L0_BITS
        slot += L0_BITS
        if count >= size:
          return slot - count
        continue

    # Single-slot check
    # Will simply loop until done
    let l0Idx = slot shr L0_SHIFT
    let bitPos = slot and L0_MASK

    # this function would have already returned if `slot > c.len`
    # So this is safe to assume
    {.assume: l0Idx < c.layer0.len.} 
    let isOccupied = (c.layer0[l0Idx] and (BitBlock(1) shl bitPos)) != 0
    inc slot

    if isOccupied or ((slot - count - 1) mod alignment != 0):
      count = 0
    else:
      inc count
      if count >= size:
        return slot - count

# Fills a space in an allocator with one in order to make it unavailave for future allocations
# until freed
func fillAlloc*(h: var CAHiBitSet, startSlot: Natural, size: Natural) =
  if size <= 0: return
  let stop = startSlot+size - 1

  assert stop >= 0 and stop < MAX_IDX, "fillAlloc: `stop` index overflowed"
  {.assume: stop < MAX_IDX.}
  h.set(stop)
  
  for i in startSlot..<stop:
    h.unsafeSet(i)

##########################################################################################################################################################
################################################################## FREE RANGE ############################################################################
##########################################################################################################################################################

func freeRange*(h: var CAHiBitSet, startSlot: Natural, size: Natural) =
  let stop = startSlot+size
  
  assert stop >= 0 and stop < MAX_IDX, "freeRange: `stop` index overflowed"
  {.assume: stop < MAX_IDX.}
  for i in startSlot..<stop:
    h.unset(i)
