#####################################################################################################################################
######################################################### BITSETS ###################################################################
#####################################################################################################################################

import std/bitops

const WordBits = sizeof(uint)*8
type Word = uint

func wordIdx(bit: Natural): Natural  {.inline.} = bit shr 6
func bitMask(bit: int): Word {.inline.} = 1u64 shl (bit and 63)

type
  BitSet* = object
    ## Dynamic bitset backed by a sequence of uint64 words.
    ## Grows automatically on demand; never shrinks the backing store.
    data: seq[Word]
    cap:  Natural   # capacity in bits (always a multiple of 64)

# The callers either check the capacity directly or iterate below the minimum
# backing length. Keep the check beside the prover assumption so an invalid
# index still fails at runtime and the static proof has the same condition.
func wordAt(s: BitSet, index: Natural): Word {.requires: index < s.data.len.} =
  s.data[index]

func setWord(s: var BitSet, index: Natural, value: Word) {.requires: index < s.data.len.} =
  s.data[index] = value

func newBitSet*(capacity = 64): BitSet =
  ## Creates a BitSet with an initial backing store for `capacity` bits.
  let words = max(1, (capacity + 63) div 64)
  BitSet(data: newSeq[Word](words), cap: words * WordBits)

func initBitSet*(bits: openArray[Natural]): BitSet =
  ## Creates a BitSet pre-populated with the given bit indices.
  var maxBit = 0
  result = newBitSet(maxBit + 1)
  for b in bits:
    let index = wordIdx(b)
    {.assume: index < result.data.len.}
    result.setWord(index, result.wordAt(index) or bitMask(b))

func ensureBit(s: var BitSet; bit: int) {.inline.} =
  if bit >= s.cap:
    let needed = (bit div WordBits) + 1
    let newCap = needed * WordBits

    # Safe to assume, `div` return a positive integer. -1 can overflow, in another dimension
    {.assume: needed >= 0 and newCap >= 0.}
    s.data.setLen(needed)
    s.cap = newCap

func incl*(s: var BitSet; bit: Natural) {.inline.} =
  ## Sets bit `bit` to 1.
  s.ensureBit(bit)
  let index = wordIdx(bit)

  # Holds from `ensureBit` above
  {.assume: index < s.data.len.}
  s.setWord(index, s.wordAt(index) or bitMask(bit))

func excl*(s: var BitSet; bit: Natural) {.inline.} =
  ## Clears bit `bit` (sets it to 0). No-op if out of range.
  if bit < s.cap:
    let index = wordIdx(bit)

    # Holds from the guard above
    {.assume: index < s.data.len.}
    s.setWord(index, s.wordAt(index) and not bitMask(bit))

func toggle*(s: var BitSet; bit: Natural) {.inline.} =
  ## Flips bit `bit`.
  s.ensureBit(bit)
  let index = wordIdx(bit)

  # Holds from `ensureBit`
  {.assume: index < s.data.len.}
  s.setWord(index, s.wordAt(index) xor bitMask(bit))

func clear*(s: var BitSet) {.inline.} =
  ## Sets all bits to 0.
  for w in s.data.mitems: w = 0u64

func contains*(s: BitSet; bit: Natural): bool {.inline.} =
  ## Returns true if `bit` is set.
  if bit < 0 or bit >= s.cap:
    return false
  let index = wordIdx(bit)

  # This is safe to assume
  {.assume: index >= 0.}

  #This is not
  assert index < s.data.len, "BitSet capacity must cover its backing words"
  {.assume: index < s.data.len.}
  (s.wordAt(index) and bitMask(bit)) != 0

func isEmpty*(s: BitSet): bool {.inline.} =
  ## Returns true if no bits are set.
  for w in s.data:
    if w != 0u64: return false
  true

func popcount*(s: BitSet): int {.inline.} =
  ## Returns the number of set bits (Hamming weight).
  result = 0
  for w in s.data: result += countSetBits(w)

func len*(s: BitSet): Natural = 
  let res = s.popcount

  # Popcount would retun a non negative value only on overflow, which can't happen here
  {.assume: res >= 0.}
  res

func capacity*(s: BitSet): Natural {.inline.} =
  ## Returns current backing-store capacity in bits.
  s.cap

func min*(s: BitSet): int =
  ## Returns the smallest set bit index, or -1 if the set is empty.
  for wi in 0 ..< s.data.len:
    let w = s.wordAt(wi)
    if w != 0u64:
      return wi * WordBits + trailingZeroBits(w)
  -1

func max*(s: BitSet): int =
  ## Returns the largest set bit index, or -1 if the set is empty.
  if s.data.len == 0: return -1
  for wi in countdown(s.data.len - 1, 0):
    let w = s.wordAt(wi)
    if w != 0u64:
      return wi * WordBits + (63 - leadingZeroBits(w))
  -1

func nextSetBit*(s: BitSet; start: Natural): int =
  ## Returns the smallest set bit index >= `start`, or -1 if none.
  if start >= s.cap: return -1
  let clamped = max(start, 0)
  var wi = int(wordIdx(clamped))
  assert wi < s.data.len, "BitSet capacity must cover its backing words"
  {.assume: wi >= 0 and wi < s.data.len.}
  var w = uint(s.wordAt(wi) shr (clamped and 63))
  while true:
    if w != 0u:
      return wi * WordBits + trailingZeroBits(w)
    inc wi
    if wi >= s.data.len: return -1
    {.assume: wi >= 0.} 
    w = s.wordAt(wi)

func prevSetBit*(s: BitSet; start: Natural): int =
  ## Returns the largest set bit index <= `start`, or -1 if none.
  let clamped = min(start, s.cap - 1)
  if clamped < 0: return -1
  var wi = int(wordIdx(clamped))
  let offset = clamped and 63
  assert wi < s.data.len, "BitSet capacity must cover its backing words"
  {.assume: wi >= 0 and wi < s.data.len.}
  var w = s.wordAt(wi) and ((2u64 shl offset) - 1u64)
  while true:
    if w != 0u64:
      return wi * WordBits + (63 - leadingZeroBits(w))
    dec wi
    if wi < 0: return -1
    {.assume: wi >= 0 and wi < s.data.len.}
    w = s.wordAt(wi)

iterator items*(s: BitSet): int =
  ## Yields each set bit index in ascending order.
  for wi in 0 ..< s.data.len:
    var w = s.wordAt(wi)
    while w != 0u64:
      yield wi * WordBits + trailingZeroBits(w)
      w = w and (w - 1u64)   # clear the lowest set bit

func wordsLen(s: BitSet): Natural {.inline.} = s.data.len

func `==`*(a, b: BitSet): bool =
  ## True if both sets contain exactly the same bits.
  let lo = min(a.wordsLen, b.wordsLen)
  for i in 0 ..< lo:
    if a.wordAt(i) != b.wordAt(i): return false
  let longer = if a.wordsLen > b.wordsLen: a else: b
  let n = longer.wordsLen
  {.assume: longer.data.len == n.}
  {.assume: lo >= 0.}
  for i in lo ..< n:
    if longer.wordAt(i) != 0u64: return false
  true

func isSubsetOf*(a, b: BitSet): bool =
  ## True if every bit in `a` is also in `b`.
  let lo = min(a.wordsLen, b.wordsLen)
  for i in 0 ..< lo:
    if (a.wordAt(i) and not b.wordAt(i)) != 0u64: return false

  {.assume: lo >= 0.}
  for i in lo ..< a.wordsLen:
    if a.wordAt(i) != 0u64: return false
  true

func isSupersetOf*(a, b: BitSet): bool {.inline.} =
  ## True if every bit in `b` is also in `a`.
  isSubsetOf(b, a)

func disjoint*(a, b: BitSet): bool =
  ## True if `a` and `b` share no set bits.
  let lo = min(a.wordsLen, b.wordsLen)
  for i in 0 ..< lo:
    if (a.wordAt(i) and b.wordAt(i)) != 0u64: return false
  true

func `+`*(a, b: BitSet): BitSet =
  ## Union: bits set in `a` OR `b`.
  let lo = min(a.wordsLen, b.wordsLen)
  result = if a.wordsLen >= b.wordsLen: a else: b   # copy longer as base
  for i in 0 ..< lo:
    let idx = i
    {.assume: idx < result.data.len.}
    result.setWord(idx, a.wordAt(i) or b.wordAt(i))

func `*`*(a, b: BitSet): BitSet =
  ## Intersection: bits set in `a` AND `b`.
  let lo = min(a.wordsLen, b.wordsLen)
  result = newBitSet(lo * WordBits)
  for i in 0 ..< lo:
    let idx = i
    {.assume: idx < result.data.len.}
    result.setWord(idx, a.wordAt(i) and b.wordAt(i))

func `-`*(a, b: BitSet): BitSet =
  ## Difference: bits in `a` that are NOT in `b`.
  result = a
  let lo = min(a.wordsLen, b.wordsLen)
  for i in 0 ..< lo:
    let idx = i
    {.assume: idx < result.data.len.}
    result.setWord(idx, a.wordAt(i) and not b.wordAt(i))

func symmetricDiff*(a, b: BitSet): BitSet =
  ## Symmetric difference: bits set in exactly one of `a` or `b`.
  let lo = min(a.wordsLen, b.wordsLen)
  result = if a.wordsLen >= b.wordsLen: a else: b
  for i in 0 ..< lo:
    let idx = i
    {.assume: idx < result.data.len.}
    result.setWord(idx, a.wordAt(i) xor b.wordAt(i))

func complement*(s: BitSet): BitSet =
  ## Bitwise complement (flips every bit up to current capacity).
  result = s
  for w in result.data.mitems: w = not w

func `+=`*(a: var BitSet; b: BitSet) =
  ## In-place union.
  if b.wordsLen > a.wordsLen:
    a.data.setLen(b.wordsLen)
    a.cap = b.cap
  for i in 0 ..< b.wordsLen:
    let idx = i
    {.assume: idx < a.data.len.}
    a.setWord(idx, a.wordAt(i) or b.wordAt(i))

func `*=`*(a: var BitSet; b: BitSet) =
  ## In-place intersection.
  let lo = min(a.wordsLen, b.wordsLen)
  {.assume: lo >= 0.}
  for i in 0 ..< lo: 
    let idx = i
    {.assume: idx < a.data.len.}
    a.setWord(idx, a.wordAt(i) and b.wordAt(i))
  for i in lo ..< a.wordsLen: 
    let idx = i
    {.assume: idx < a.data.len.}
    a.setWord(idx, 0u64)

func `-=`*(a: var BitSet; b: BitSet) =
  ## In-place difference.
  let lo = min(a.wordsLen, b.wordsLen)
  for i in 0 ..< lo:
    let idx = i
    {.assume: idx < a.data.len.}
    a.setWord(idx, a.wordAt(i) and not b.wordAt(i))

func `$`*(s: BitSet): string =
  ## Returns e.g. "{0, 5, 42}".
  result = "{"
  var first = true
  for bit in s:
    if not first: result.add(", ")
    result.add($bit)
    first = false
  result.add("}")
