# Sparse-indexed storage for fragment blocks.

import ./checks
import unsafeSeqV3
import std/[assertions]

{.feature: "staticContracts".}

type
  CSparseSet*[T] = object
    sparse*: VSeq[int]                 # Dense position + 1; zero means absent.
    dense: VSeq[T]
    denseIds: seq[uint16]
    actives: seq[bool]
    free: seq[int]

  RawSparseSet* = object
    ## Type-erased view over a `CSparseSet[T]`, sharing identical field layout.
    sparse*: VSeq[int] 
    dense*: VSeq[byte] # Just a placeholder to match the memory layout of the typed sparse set
    denseIds*: seq[uint16]
    actives*: seq[bool]
    free*: seq[int]

const MAX_SIZE* = high(uint16).int

type
  SparseSetIndex* = range[0..MAX_SIZE-1]
  SparseSetStride* = range[0..high(int)]

func initCSparseSet*[T](): CSparseSet[T] =
  result = CSparseSet[T](
    sparse: newVSeq[int](),
    dense: newVSeq[T](),
    denseIds: @[],
    actives: @[])

func swapPop[T: HasDefault](s: var seq[T], i: int) {.requires: i >= 0 and i < s.len.} =
  let last = s.len - 1
  if last != i:
    s[i] = move(s[last])

  s.setLen(last)

func setActive[T](s: var CSparseSet[T], i: uint16) =
  if i.int >= s.actives.len:
    s.actives.setLen(i.int+1)

  {.assume: i.int >= 0 and i.int < s.actives.len.}
  s.actives[i.int] = true

func setActive(s: var RawSparseSet, i: uint16) =
  if i.int >= s.actives.len:
    s.actives.setLen(i.int+1)

  {.assume: i.int >= 0 and i.int < s.actives.len.}
  s.actives[i.int] = true

func contains*[T](s: CSparseSet[T], i: int): bool
    {.ensures: not result or (i >= 0 and i <= MAX_SIZE).} =
  if i < 0 or i > MAX_SIZE:
    return false

  if i < s.actives.len:
    {.assume: i >= 0.}
    return s.actives[i]

  return false

func denseIndexOf[T](s: CSparseSet[T], i: int): int {.requires: i >= 0 and i < s.sparse.len,
    ensures: result >= 0 and result < s.dense.len.} =

  result = s.sparse[i] - 1
  {.assume: result >= 0 and result < s.dense.len.}

func `[]`*[T](s: CSparseSet[T], i: int): var T {.requires: i >= 0 and i < s.sparse.len.} =
  assert i in s, "Can't get a value that's not included in the sparse set, i = " & $i
  s.dense[s.denseIndexOf(i)]
func getOrDefault*[T: HasDefault](s: CSparseSet[T], i: int, def = default(T)): T =
  if i in s:
    # An active element in `s.actives` always had `s.sparse` grown to at least `i + 1` on insertion
    {.assume: i >= 0 and i < s.sparse.len.}
    return s[i]

  return def

proc rawDenseData*[T](s: var CSparseSet[T]): pointer =
  result = cast[pointer](addr s.dense)

proc rawSparseMap*[T](s: var CSparseSet[T]): pointer =
  result = cast[pointer](addr s.sparse)

func denseLen*[T](s: CSparseSet[T]): int = s.dense.len
func sparseLen*[T](s: CSparseSet[T]): int = s.sparse.len

func `[]=`*[T: HasDefault](s: var CSparseSet[T], index: int, value: T)
    {.requires: index >= 0 and index <= MAX_SIZE.} =
  if index >= s.sparse.len:
    s.sparse.setLen(index + 1)
  # Either index < s.sparse.len initially or setLen(index + 1) just resized s.sparse to index + 1
  {.assume: index < s.sparse.len.}
  if s.sparse[index] == 0:
    var id: int
    if s.free.len > 0:
      id = s.free.pop()
      let slot = id - 1
      # `free` only stores 1-based slot IDs pushed by `unset`, so `0 <= slot < s.dense.len`
      {.assume: id > 0 and slot >= 0 and slot < s.dense.len.}
      s.dense[slot] = value
      # `s` is a `var` param (barrier after `s.dense[slot] =`), and `denseIds.len == dense.len`
      {.assume: slot >= 0 and slot < s.denseIds.len.}
      s.denseIds[slot] = uint16(index)
    else:
      id = s.dense.len + 1
      s.dense.add(value)
      s.denseIds.add(uint16(index))

    s.setActive(uint16(index))
    # s.dense/denseIds operations do not shrink s.sparse, so index < s.sparse.len still holds
    {.assume: index < s.sparse.len.}
    s.sparse[index] = id
  else:
    s.dense[s.denseIndexOf(index)] = value

template len*[T](s: CSparseSet[T]): int = s.dense.len - s.free.len

func unset*[T: HasDefault](s: var CSparseSet[T], index: int) =
  if index >= 0 and index < s.sparse.len and s.sparse[index] != 0:
    let id = s.sparse[index]
    s.sparse[index] = 0

    {.assume: index < s.actives.len.}
    s.actives[index] = false
    s.free.add(id)

func setLen*[T: HasDefault](s: var CSparseSet[T], n: int)
    {.requires: n >= 0 and n <= MAX_SIZE + 1.} =
  for i in countdown(s.sparse.high, n):
    s.unset(i)
  for i in 0 ..< n:
    if not s.contains(i):
      s[i] = default(T)

iterator items*[T](s: CSparseSet[T]): T =
  for id, active in s.actives:
    if active:
      yield s.dense[s.sparse[id.int] - 1]

iterator mitems*[T](s: var CSparseSet[T]): var T =
  for id, active in s.actives:
    if active:
      yield s.dense[s.sparse[id.int] - 1]

iterator pairs*[T](s: CSparseSet[T]): (int, T) =
  for id, active in s.actives:
    if active:
      yield (id.int, s.dense[s.sparse[id.int] - 1])

func clear*[T: HasDefault](s: var CSparseSet[T]) =
  s.dense.setLen(0)
  s.denseIds.setLen(0)
  s.sparse.setLen(0)
  s.free.setLen(0)
  s.actives = @[]

# ############################################################################################################################## #
# ####################################################### UNSAFE SPARSESET ##################################################### #
# ############################################################################################################################## #

# Pointer refes to the start of a buffer
func rawByteOffset(p: pointer, offset: int): pointer {.inline, requires: offset >= 0.} =
  {.cast(noSideEffect).}:
    return cast[pointer](cast[uint](p) + uint(offset))

# Zero should only happens on move
func ensureSlotZeroed*(s: var RawSparseSet, index: SparseSetIndex, stride: SparseSetStride) =
  let idx = index.int
  let byteStride = stride.int
  {.cast(noSideEffect).}:
    if idx >= s.sparse.len:
      s.sparse.setLen(max(0, idx + 1))

    # Safe to assume, if the index exceeded the len, we would have extended the seq to be greater in the previous step
    {.assume: idx < s.sparse.len.}
    if max(0, s.sparse[idx]) == 0:
      let densePtr = addr s.dense
      var denseIdx = max(0, seqLenPtr(densePtr)[])
      let cap = max(1, unsafeSeqCap(densePtr))
      
      if s.free.len > 0:
        denseIdx = s.free.pop() - 1
        {.assume: denseIdx >= 0 and denseIdx < MAX_SIZE.}
      
      if denseIdx >= cap:
        let newLen = denseIdx + 1

        # An OOM would happens way before this integer wraps
        {.assume: newLen >= 1.}
        growPayload(densePtr, byteStride, newLen)
      
      let data = unsafeSeqDataPtr(densePtr)
      let offset = denseIdx * byteStride

      # We assume that for offset to wrap, there would be an OOM way before it
      # Since they directly address memory 
      {.assume: offset >= 0.}
      zeroMem(rawByteOffset(data, offset), byteStride)

      if denseIdx >= s.denseIds.len:
        seqLenPtr(densePtr)[] = denseIdx + 1
        s.denseIds.setLen(denseIdx+1)

      # The sparse map has not changed since its bounds check above.
      {.assume: idx < s.sparse.len.}
      s.sparse[idx] = denseIdx + 1

      {.assume: denseIdx < s.denseIds.len and denseIdx >= 0.}
      s.denseIds[denseIdx] = uint16(idx)
      s.setActive(uint16(idx))
    else:
      let denseIdx = s.sparse[idx] - 1
      let data = unsafeSeqDataPtr(addr s.dense)
      let offset = denseIdx * byteStride

      {.assume: offset >= 0.}
      zeroMem(rawByteOffset(data, offset), byteStride)

func unsetRaw*(s: var RawSparseSet, index: int, stride: int) {.requires: stride >= 0 and index >= 0 and index < MAX_SIZE.} =
  {.cast(noSideEffect).}:

    if index >= 0 and index < s.sparse.len and s.sparse[index] != 0:
      s.free.add(s.sparse[index])

      # Index has not been altered even though the prover can't see it
      {.assume: index >= 0 and index < s.sparse.len.}
      s.sparse[index] = 0
      {.assume: index < s.actives.len.}
      s.actives[index] = false

func setLenRaw*(s: var RawSparseSet, n: int, stride: int) {.requires: stride >= 0 and n >= 0 and n <= MAX_SIZE.} =
  {.cast(noSideEffect).}:
    for i in n..<s.sparse.len:
      if i >= 0 and i < MAX_SIZE and stride >= 0:
        s.unsetRaw(i, stride)
      
    for i in 0 ..< n:
      if i >= s.actives.len or not s.actives[i]:
        s.ensureSlotZeroed(SparseSetIndex(i), SparseSetStride(stride))

func clearRaw*(s: var RawSparseSet) =
  {.cast(noSideEffect).}:
    seqLenPtr(addr s.dense)[] = 0
    s.denseIds.setLen(0)
    s.sparse.setLen(0)
    s.actives = @[]

func getDensePtrRaw*(s: RawSparseSet, blockId: int, stride: int): pointer {.inline, requires: blockId >= 0 and 
    blockId < s.sparse.len and stride >= 0.} =
  {.cast(noSideEffect).}:
    let denseIdx = max(0, s.sparse[blockId] - 1)
    let offset = denseIdx * stride
    {.assume: offset >= 0.}
    return rawByteOffset(unsafeSeqDataPtr(addr s.dense), offset)
