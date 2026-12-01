# Sparse-indexed storage for fragment blocks.

import ./checks
import unsafeSeqV3
import std/[assertions]

{.feature: "staticContracts".}

type
  CSparseSet*[T] = object
    sparse: VSeq[int]                 # Dense position + 1; zero means absent.
    dense: VSeq[T]
    denseIds: seq[uint16]
    actives: set[uint16]

  RawSparseSet* = object
    ## Type-erased view over a `CSparseSet[T]`, sharing identical field layout.
    sparse*: VSeq[int] 
    dense*: VSeq[byte] # Just a placeholder to match the memory layout of the typed sparse set
    denseIds*: seq[uint16]
    actives*: set[uint16]

func initCSparseSet*[T](): CSparseSet[T] =
  result = CSparseSet[T](
    sparse: newVSeq[int](),
    dense: newVSeq[T](),
    denseIds: @[],
    actives: {})

func contains*[T](s: CSparseSet[T], i: int): bool
    {.ensures: not result or (i >= 0 and i <= high(uint16).int).} =
  if i < 0 or i > high(uint16).int:
    return false
  uint16(i) in s.actives

func denseIndexOf[T](s: CSparseSet[T], i: int): int {.requires: i >= 0 and i < s.sparse.len,
    ensures: result >= 0 and result < s.dense.len.} =

  result = s.sparse[i] - 1
  {.assume: result >= 0 and result < s.dense.len.}

func `[]`*[T](s: CSparseSet[T], i: int): var T {.requires: i >= 0 and i < s.sparse.len.} =
  assert i in s, "Can't get a value that's not included in the sparse set, i = " & $i
  s.dense[s.denseIndexOf(i)]
func getOrDefault*[T: HasDefault](s: CSparseSet[T], i: int, def = default(T)): T =
  if i in s:
    return s[i]

  return def

proc rawDenseData*[T](s: var CSparseSet[T]): pointer =
  result = cast[pointer](addr s.dense)

proc rawSparseMap*[T](s: var CSparseSet[T]): pointer =
  result = cast[pointer](addr s.sparse)

func denseLen*[T](s: CSparseSet[T]): int = s.dense.len
func sparseLen*[T](s: CSparseSet[T]): int = s.sparse.len

func `[]=`*[T: HasDefault](s: var CSparseSet[T], index: int, value: T)
    {.requires: index >= 0 and index <= high(uint16).int.} =
  if index >= s.sparse.len:
    s.sparse.setLen(index + 1)
  if s.sparse[index] == 0:
    s.sparse[index] = s.dense.len + 1
    s.dense.add(value)
    s.denseIds.add(uint16(index))
    s.actives.incl(uint16(index))
  else:
    s.dense[s.sparse[index] - 1] = value

template len*[T](s: CSparseSet[T]): int = s.dense.len

func unset*[T: HasDefault](s: var CSparseSet[T], index: int) =
  if index >= 0 and index < s.sparse.len and s.sparse[index] != 0:
    let denseIndex = s.sparse[index] - 1
    let last = s.dense.high
    if denseIndex != last:
      s.dense[denseIndex] = s.dense[last]
      let movedId = s.denseIds[last]
      s.denseIds[denseIndex] = movedId
      s.sparse[movedId.int] = denseIndex + 1
    discard s.dense.pop()
    discard s.denseIds.pop()
    s.sparse[index] = 0
    s.actives.excl(uint16(index))

func setLen*[T: HasDefault](s: var CSparseSet[T], n: int)
    {.requires: n >= 0 and n <= high(uint16).int + 1.} =
  check(n >= 0 and n <= high(uint16).int + 1, "CSparseSet length is out of range")
  for i in countdown(s.sparse.high, n):
    s.unset(i)
  for i in 0 ..< n:
    if not s.contains(i):
      s[i] = default(T)

iterator items*[T](s: CSparseSet[T]): T =
  for id in s.actives:
    yield s.dense[s.sparse[id.int] - 1]

iterator mitems*[T](s: var CSparseSet[T]): var T =
  for i in 0 ..< s.dense.len:
    yield s.dense[i]

iterator pairs*[T](s: CSparseSet[T]): (int, T) =
  for id in s.actives:
    yield (id.int, s.dense[s.sparse[id.int] - 1])

func clear*[T: HasDefault](s: var CSparseSet[T]) =
  s.dense.setLen(0)
  s.denseIds.setLen(0)
  s.sparse.setLen(0)
  s.actives = {}

# ############################################################################################################################## #
# ####################################################### UNSAFE SPARSESET ##################################################### #
# ############################################################################################################################## #

# Pointer refes to the start of a buffer
func rawByteOffset(p: pointer, offset: int): pointer {.inline, requires: offset >= 0.} =
  {.cast(noSideEffect).}:
    return cast[pointer](cast[uint](p) + uint(offset))

# Zero should only happens on move
func ensureSlotZeroed*(s: var RawSparseSet, index: int, stride: int) {.requires: stride >= 0 and index >= 0.} =
  {.cast(noSideEffect).}:
    if index >= s.sparse.len:
      # Handle wrapping for the integer
      assert index + 1 > index, "Sparse set Map size exceeded integer capacity, len = " & $index
      s.sparse.setLen(max(0, index + 1))

    # Safe to assume, if the index exceeded the len, we would have extended the seq to be greater in the previous step
    {.assume: index < s.sparse.len.}
    if max(0, s.sparse[index]) == 0:
      let densePtr = addr s.dense
      let denseIdx = max(0, seqLenPtr(densePtr)[])
      let cap = max(1, unsafeSeqCap(densePtr))
      if denseIdx >= cap:
        let newLen = denseIdx + 1

        # An OOM would happens way before this integer wraps
        {.assume: newLen >= 1.}
        growPayload(densePtr, stride, newLen)
      
      let data = unsafeSeqDataPtr(densePtr)
      let offset = denseIdx * stride

      # We assume that for offset to wrap, there would be an OOM way before it
      # Since they directly address memory 
      {.assume: offset >= 0.}
      zeroMem(rawByteOffset(data, offset), stride)
      seqLenPtr(densePtr)[] = denseIdx + 1

      # `index` and `s.sparse` haven't been modified since the guard above
      # So it's safe to assume `index` < `s.sparse.len` still hold
      {.assume: index < s.sparse.len.}
      s.sparse[index] = denseIdx + 1
      s.denseIds.add(uint16(index))
      s.actives.incl(uint16(index))
    else:
      let denseIdx = s.sparse[index] - 1
      let data = unsafeSeqDataPtr(addr s.dense)
      let offset = denseIdx * stride

      {.assume: offset >= 0.}
      zeroMem(rawByteOffset(data, offset), stride)

func unsetRaw*(s: var RawSparseSet, index: int, stride: int) {.requires: stride >= 0 and index >= 0.} =
  {.cast(noSideEffect).}:

    if index >= 0 and index < s.sparse.len and s.sparse[index] != 0:
      s.sparse[index] = 0
      s.actives.excl(uint16(index))

func setLenRaw*(s: var RawSparseSet, n: int, stride: int) {.requires: stride >= 0 and n >= 0 and n <= high(uint16).int + 1.} =
  {.cast(noSideEffect).}:
    for i in countdown(s.sparse.high, n):
      s.unsetRaw(i, stride)
    for i in 0 ..< n:
      if uint16(i) notin s.actives:
        s.ensureSlotZeroed(i, stride)

func clearRaw*(s: var RawSparseSet) =
  {.cast(noSideEffect).}:
    seqLenPtr(addr s.dense)[] = 0
    s.denseIds.setLen(0)
    s.sparse.setLen(0)
    s.actives = {}

func getDensePtrRaw*(s: var RawSparseSet, blockId: int, stride: int): pointer {.inline, requires: blockId >= 0 and 
    blockId < s.sparse.len and stride >= 0.} =
  {.cast(noSideEffect).}:
    let denseIdx = max(0, s.sparse[blockId] - 1)
    let offset = denseIdx * stride
    {.assume: offset >= 0.}
    return rawByteOffset(unsafeSeqDataPtr(addr s.dense), offset)
