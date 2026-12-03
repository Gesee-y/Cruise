# ####################################################################################################################################################### #
# ######################################################## CRUISE HIBITSETS ############################################################################# #

import ./checks
import ./constants
import std/[bitops]
# ####################################################################################################################################################### #

when defined(js):
  type BitBlock* = uint32
else:
  type BitBlock* = uint64

# ============================================================================
# Dense HiBitSet — 3-level
# ============================================================================

type
  HiBitSet* = object
    ## Dense 3-level hierarchical bitset.
    ## Memory usage: O(capacity / 8) bytes, allocated up front.
    layer0: seq[BitBlock]   ## Bottom  — actual bits
    layer1: seq[BitBlock]   ## Middle  — one bit per layer0 block
    layer2: seq[BitBlock]   ## Top     — one bit per layer1 block

proc newHiBitSet*(capacity: int = 4096): HiBitSet =
  ## Creates a new dense HiBitSet able to hold `capacity` bits.
  let l0Size = (capacity + L0_BITS - 1)  shr L0_SHIFT
  let l1Size = (l0Size   + L0_BITS - 1)  shr L0_SHIFT
  let l2Size = (l1Size   + L0_BITS - 1)  shr L0_SHIFT
  result = HiBitSet(
    layer0: newSeq[BitBlock](l0Size),
    layer1: newSeq[BitBlock](l1Size),
    layer2: newSeq[BitBlock](l2Size))

func len*(h: HiBitSet): int {.inline.} =
  ## Total capacity of the bitset in bits.
  h.layer0.len * L0_BITS

# ---------- internal growth helper ----------

func ensureCapacity(h: var HiBitSet, i: int) {.requires: i >= 0.} =
  let idx = i.int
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

func set*(h: var HiBitSet, i: int) {.requires: i >= 0.} =
  ## Sets the bit at `idx` to 1. Grows automatically.
  let idx = i.int
  h.ensureCapacity(idx)
  let l0Idx  = idx   shr L0_SHIFT
  let bitPos = idx   and L0_MASK
  h.layer0[l0Idx] = h.layer0[l0Idx] or (BitBlock(1) shl bitPos)

  let l1Idx  = l0Idx shr L0_SHIFT
  h.layer1[l1Idx] = h.layer1[l1Idx] or (BitBlock(1) shl (l0Idx and L0_MASK))

  let l2Idx  = l1Idx shr L0_SHIFT
  h.layer2[l2Idx] = h.layer2[l2Idx] or (BitBlock(1) shl (l1Idx and L0_MASK))

func unset*(h: var HiBitSet, idx: int) {.requires: idx >= 0.} =
  ## Sets the bit at `idx` to 0.
  ## Propagates the clearing up through layer1 / layer2 when a block empties.
  if idx < h.len:
    let l0Idx  = idx   shr L0_SHIFT
    let bitPos = idx   and L0_MASK
    h.layer0[l0Idx] = h.layer0[l0Idx] and not (BitBlock(1) shl bitPos)

    if h.layer0[l0Idx] == 0:
      let l1Idx = l0Idx shr L0_SHIFT
      h.layer1[l1Idx] = h.layer1[l1Idx] and not (BitBlock(1) shl (l0Idx and L0_MASK))

      if h.layer1[l1Idx] == 0:
        let l2Idx = l1Idx shr L0_SHIFT
        h.layer2[l2Idx] = h.layer2[l2Idx] and not (BitBlock(1) shl (l1Idx and L0_MASK))

func setL0Block*(h: var HiBitSet, l0Idx: int, value: BitBlock) {.inline, requires: l0Idx >= 0.} =
  ## Sets an entire layer0 block and updates layer1 / layer2 accordingly..
  if (l0Idx + 1) > h.layer0.len:
    h.ensureCapacity(l0Idx shl L0_SHIFT)

  h.layer0[l0Idx] = value

  let l1Idx  = l0Idx shr L0_SHIFT
  let l1Bit  = l0Idx and L0_MASK
  if value != 0:
    h.layer1[l1Idx] = h.layer1[l1Idx] or  (BitBlock(1) shl l1Bit)
  else:
    h.layer1[l1Idx] = h.layer1[l1Idx] and not (BitBlock(1) shl l1Bit)

  let l2Idx  = l1Idx shr L0_SHIFT
  let l2Bit  = l1Idx and L0_MASK
  if h.layer1[l1Idx] != 0:
    h.layer2[l2Idx] = h.layer2[l2Idx] or  (BitBlock(1) shl l2Bit)
  else:
    h.layer2[l2Idx] = h.layer2[l2Idx] and not (BitBlock(1) shl l2Bit)

func setBatch*(h: var HiBitSet, idxs: seq[uint]) =
  ## Sets multiple bits at once, grouping layer1/layer2 updates.
  if idxs.len != 0:
    var lastL0Idx = -1
    for idx in idxs:
      let i = idx.int
      h.ensureCapacity(i)
      let l0Idx  = i shr L0_SHIFT
      let bitPos = i and L0_MASK
      h.layer0[l0Idx] = h.layer0[l0Idx] or (BitBlock(1) shl bitPos)
      if l0Idx != lastL0Idx:
        let l1Idx = l0Idx shr L0_SHIFT
        h.layer1[l1Idx] = h.layer1[l1Idx] or (BitBlock(1) shl (l0Idx and L0_MASK))
        let l2Idx = l1Idx shr L0_SHIFT
        h.layer2[l2Idx] = h.layer2[l2Idx] or (BitBlock(1) shl (l1Idx and L0_MASK))
        lastL0Idx = l0Idx

func unsetBatch*(h: var HiBitSet, idxs: seq[uint]) =
  ## Unsets multiple bits at once.
  for idx in idxs:
    h.unset(idx.int)

func get*(h: HiBitSet, idx: int): bool {.inline, requires: idx >= 0.} =
  ## Returns true if the bit at `idx` is set. Time complexity: O(1)
  if idx >= h.len: return false
  let l0Idx  = idx shr L0_SHIFT
  let bitPos = idx and L0_MASK
  (h.layer0[l0Idx] and (BitBlock(1) shl bitPos)) != 0

func getL0*(h: HiBitSet, idx: int): BitBlock {.inline, requires: idx >= 0.} =
  ## Returns the raw block at layer0 index `idx`.
  if idx >= h.layer0.len: return 0
  h.layer0[idx]

func getL1*(h: HiBitSet, idx: int): BitBlock {.inline, requires: idx >= 0.} =
  ## Returns the raw block at layer0 index `idx`.
  if idx >= h.layer1.len: return 0
  h.layer1[idx]

func hasL0*(h: HiBitSet, l0Idx: int): bool {.inline.} =
  l0Idx < h.layer0.len

func `[]`*(h: HiBitSet, idx: int): bool {.inline, requires: idx >= 0.} = h.get(idx)
func `[]=`*(h: var HiBitSet, idx: int, value: bool) {.inline, requires: idx >= 0.} =
  if value: h.set(idx) else: h.unset(idx)

func clear*(h: var HiBitSet) =
  ## Resets all bits to 0. Time complexity: O(n)
  for i in 0..<h.layer0.len: h.layer0[i] = 0
  for i in 0..<h.layer1.len: h.layer1[i] = 0
  for i in 0..<h.layer2.len: h.layer2[i] = 0

# ---------- block-level helpers used by set operations ----------

template rebuildL1L2(res: var HiBitSet) =
  ## Recomputes layer1 and layer2 from scratch based on layer0.
  ## Used after bulk operations that set layer0 directly.
  for l1Idx in 0..<res.layer1.len: res.layer1[l1Idx] = 0
  for l2Idx in 0..<res.layer2.len: res.layer2[l2Idx] = 0
  for l0Idx in 0..<res.layer0.len:
    if res.layer0[l0Idx] != 0:
      let l1Idx = l0Idx shr L0_SHIFT
      # layer1 was allocated for ceil(layer0.len / L0_BITS) words and layer2 for ceil(layer1.len / L0_BITS)
      {.assume: l1Idx >= 0 and l1Idx < res.layer1.len.}
      res.layer1[l1Idx] = res.layer1[l1Idx] or (BitBlock(1) shl (l0Idx and L0_MASK))
      let l2Idx = l1Idx shr L0_SHIFT
      {.assume: l2Idx >= 0 and l2Idx < res.layer2.len.}
      res.layer2[l2Idx] = res.layer2[l2Idx] or (BitBlock(1) shl (l1Idx and L0_MASK))

# ---------- bitwise operators ----------

template `and`*(a, b: var HiBitSet): HiBitSet =
  ## Bitwise AND — result capacity is min(a.len, b.len).
  var res = newHiBitSet()
  let minL0 = min(a.layer0.len, b.layer0.len)
  let minL1 = (minL0 + L0_BITS - 1) shr L0_SHIFT
  let minL2 = (minL1 + L0_BITS - 1) shr L0_SHIFT
  res.layer0.setLen(minL0)
  res.layer1.setLen(minL1)
  res.layer2.setLen(minL2)
  for i in 0..<minL0:
    # minL0 = min(a.layer0.len, b.layer0.len) and res.layer0 was resized to minL0
    {.assume: i >= 0 and i < res.layer0.len and i < a.layer0.len and i < b.layer0.len.}
    res.layer0[i] = a.layer0[i] and b.layer0[i]
  res.rebuildL1L2()
  res

proc `andi`*(a: var HiBitSet, b: HiBitSet) {.inline.} =
  ## In-place AND.
  let minL0 = min(a.layer0.len, b.layer0.len)
  a.layer0.setLen(minL0)
  let minL1 = (minL0 + L0_BITS - 1) shr L0_SHIFT
  let minL2 = (minL1 + L0_BITS - 1) shr L0_SHIFT
  a.layer1.setLen(minL1)
  a.layer2.setLen(minL2)
  for i in 0..<minL0:
    # minL0 = min(old a.layer0.len, b.layer0.len) and a.layer0 was resized to minL0
    {.assume: i >= 0 and i < a.layer0.len and i < b.layer0.len.}
    a.layer0[i] = a.layer0[i] and b.layer0[i]
  a.rebuildL1L2()

template `or`*(a, b: var HiBitSet): HiBitSet =
  ## Bitwise OR — result capacity is max(a.len, b.len).
  var res = newHiBitSet()
  let maxL0 = max(a.layer0.len, b.layer0.len)
  let maxL1 = (maxL0 + L0_BITS - 1) shr L0_SHIFT
  let maxL2 = (maxL1 + L0_BITS - 1) shr L0_SHIFT
  res.layer0.setLen(maxL0)
  res.layer1.setLen(maxL1)
  res.layer2.setLen(maxL2)
  for i in 0..<maxL0:
    let aVal = if i < a.layer0.len: a.layer0[i] else: BitBlock(0)
    let bVal = if i < b.layer0.len: b.layer0[i] else: BitBlock(0)
    res.layer0[i] = aVal or bVal
  res.rebuildL1L2()
  res

proc `ori`*(a: var HiBitSet, b: var HiBitSet) {.inline.} =
  ## In-place OR.
  let maxL0 = max(a.layer0.len, b.layer0.len)
  let maxL1 = (maxL0 + L0_BITS - 1) shr L0_SHIFT
  let maxL2 = (maxL1 + L0_BITS - 1) shr L0_SHIFT
  a.layer0.setLen(maxL0)
  a.layer1.setLen(maxL1)
  a.layer2.setLen(maxL2)
  for i in 0..<maxL0:
    let bVal = if i < b.layer0.len: b.layer0[i] else: BitBlock(0)
    # a.layer0 was resized to maxL0
    {.assume: i >= 0 and i < a.layer0.len.}
    a.layer0[i] = a.layer0[i] or bVal
  a.rebuildL1L2()

proc `xor`*(a, b: var HiBitSet): HiBitSet {.inline.} =
  ## Bitwise XOR — result capacity is max(a.len, b.len).
  var res = newHiBitSet()
  let maxL0 = max(a.layer0.len, b.layer0.len)
  let maxL1 = (maxL0 + L0_BITS - 1) shr L0_SHIFT
  let maxL2 = (maxL1 + L0_BITS - 1) shr L0_SHIFT
  res.layer0.setLen(maxL0)
  res.layer1.setLen(maxL1)
  res.layer2.setLen(maxL2)
  for i in 0..<maxL0:
    let aVal = if i < a.layer0.len: a.layer0[i] else: BitBlock(0)
    let bVal = if i < b.layer0.len: b.layer0[i] else: BitBlock(0)
    # res.layer0 was resized to maxL0
    {.assume: i >= 0 and i < res.layer0.len.}
    res.layer0[i] = aVal xor bVal
  res.rebuildL1L2()
  res

template andNot*(a, b: HiBitSet): HiBitSet =
  ## AND NOT — bits in `a` that are not in `b`.
  var res = newHiBitSet()
  res.layer0.setLen(a.layer0.len)
  res.layer1.setLen(a.layer1.len)
  res.layer2.setLen(a.layer2.len)
  for i in 0..<a.layer0.len:
    let bVal = if i < b.layer0.len: b.layer0[i] else: BitBlock(0)
    res.layer0[i] = a.layer0[i] and not bVal
  res.rebuildL1L2()
  res

proc andNoti*(a: var HiBitSet, b: HiBitSet) {.inline.} =
  ## In-place AND NOT.
  for i in 0..<a.layer0.len:
    # Loop bound 0..<a.layer0.len guarantees i >= 0 and i < a.layer0.len
    {.assume: i >= 0 and i < a.layer0.len.}
    let bVal = if i < b.layer0.len: b.layer0[i] else: BitBlock(0)
    a.layer0[i] = a.layer0[i] and not bVal
  a.rebuildL1L2()

template `not`*(a: HiBitSet): HiBitSet =
  ## Bitwise NOT — inverts all bits within the allocated range.
  var res = newHiBitSet()
  res.layer0.setLen(a.layer0.len)
  res.layer1.setLen(a.layer1.len)
  res.layer2.setLen(a.layer2.len)
  for i in 0..<a.layer0.len:
    res.layer0[i] = not a.layer0[i]
  res.rebuildL1L2()
  res

template `noti`*(a: var HiBitSet) =
  ## In-place NOT.
  for i in 0..<a.layer0.len:
    a.layer0[i] = not a.layer0[i]
  a.rebuildL1L2()

# ---------- iteration ----------

iterator items*(h: HiBitSet): int =
  ## Iterates over all set bit indices using trailing-zero-count skipping.
  for l2Idx in 0..<h.layer2.len:
    var l2Block = h.layer2[l2Idx]
    while l2Block != 0:
      let l2Tz  = trailingZeroBits(l2Block)
      let l1Idx = (l2Idx shl L0_SHIFT) or l2Tz

      if l1Idx < h.layer1.len:
        var l1Block = h.layer1[l1Idx]
        while l1Block != 0:
          let l1Tz  = trailingZeroBits(l1Block)
          let l0Idx = (l1Idx shl L0_SHIFT) or l1Tz

          if l0Idx < h.layer0.len:
            var l0Block = h.layer0[l0Idx]
            while l0Block != 0:
              let l0Tz = trailingZeroBits(l0Block)
              yield (l0Idx shl L0_SHIFT) or l0Tz
              l0Block = l0Block and (l0Block - 1)

          l1Block = l1Block and (l1Block - 1)

      l2Block = l2Block and (l2Block - 1)

iterator blkIter*(h: HiBitSet): int {.ensures: result >= 0.} =
  ## Iterates over layer0 block indices that contain at least one set bit.
  for l2Idx in 0..<h.layer2.len:
    var l2Block = h.layer2[l2Idx]
    while l2Block != 0:
      let l2Tz  = trailingZeroBits(l2Block)
      let l1Idx = (l2Idx shl L0_SHIFT) or l2Tz

      if l1Idx < h.layer1.len:
        var l1Block = h.layer1[l1Idx]
        while l1Block != 0:
          let l1Tz  = trailingZeroBits(l1Block)
          let l0Idx = (l1Idx shl L0_SHIFT) or l1Tz
          # l2Idx >= 0, l1Idx >= 0, l1Tz in 0..63 => l0Idx >= 0
          {.assume: l0Idx >= 0.}
          yield l0Idx
          l1Block = l1Block and (l1Block - 1)

      l2Block = l2Block and (l2Block - 1)

proc card*(h: HiBitSet): int =
  ## Returns the number of set bits (cardinality).
  result = 0
  for blk in h.layer0: result += popcount(blk)

proc isEmpty*(h: HiBitSet): bool =
  ## Returns true when no bits are set.
  h.card == 0

proc `$`*(h: HiBitSet): string =
  result = "HiBitSet["
  var first = true
  for idx in h:
    if not first: result.add(", ")
    result.add($idx)
    first = false
  result.add("]")

type HiBitSetType* = HiBitSet
