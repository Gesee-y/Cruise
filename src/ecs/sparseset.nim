# Sparse-indexed storage for fragment blocks.

import ./checks
when defined(nimony):
  import unsafeSeqV3
else:
  import unsafeSeqV2

type
  CSparseSet*[T: object] = object
    sparse: VSeq[int]                 # Dense position + 1; zero means absent.
    dense: VSeq[T]
    denseIds: seq[uint16]
    actives: set[uint16]

proc initCSparseSet*[T: object](): CSparseSet[T] =
  result = CSparseSet[T](
    sparse: newVSeq[int](),
    dense: newVSeq[T](),
    denseIds: @[],
    actives: {})

func contains*[T: object](s: CSparseSet[T], i: int): bool
    {.ensures: not result or (i >= 0 and i <= high(uint16).int).} =
  if i < 0 or i > high(uint16).int:
    return false
  uint16(i) in s.actives

when defined(nimony):
  func denseIndexOf[T: object](s: CSparseSet[T], i: int): int
      {.ensures: result >= 0 and result < s.dense.len.} =
    result = s.sparse[i] - 1
    {.assume: result >= 0 and result < s.dense.len.}

  func `[]`*[T: object](s: CSparseSet[T], i: int): var T =
    s.dense[s.denseIndexOf(i)]

else:
  func `[]`*[T: object](s: CSparseSet[T], i: SomeInteger): T =
    s.dense[s.sparse[i.int] - 1]

  func `[]`*[T: object](s: var CSparseSet[T], i: SomeInteger): var T =
    s.dense[s.sparse[i.int] - 1]

when defined(nimony):
  func getMut*[T: object](s: var CSparseSet[T], i: int): var T
      {.requires: s.contains(i).} =
    {.cast(noSideEffect).}:
      return s.dense.payload.data[s.denseIndexOf(i)]
else:
  template getMut*[T: object](s: CSparseSet[T], i: SomeInteger): T =
    s.dense[s.sparse[i.int] - 1]

proc rawDenseData*[T: object](s: var CSparseSet[T]): pointer =
  result = cast[pointer](addr s.dense)

proc rawSparseMap*[T: object](s: var CSparseSet[T]): pointer =
  result = cast[pointer](addr s.sparse)

proc denseLen*[T: object](s: CSparseSet[T]): int = s.dense.len
proc sparseLen*[T: object](s: CSparseSet[T]): int = s.sparse.len

when defined(nimony):
  proc `[]=`*[T: object](s: var CSparseSet[T], index: int, value: T)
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
else:
  proc `[]=`*[T: object](s: var CSparseSet[T], index: SomeInteger, value: T) =
    let index = index.int
    check(index >= 0 and index <= high(uint16).int, "CSparseSet index is out of range")
    if index >= s.sparse.len:
      s.sparse.setLen(index + 1)
    if s.sparse[index] == 0:
      s.sparse[index] = s.dense.len + 1
      s.dense.add(value)
      s.denseIds.add(uint16(index))
      s.actives.incl(uint16(index))
    else:
      s.dense[s.sparse[index] - 1] = value

template len*[T: object](s: CSparseSet[T]): int = s.dense.len

proc unset*[T: object](s: var CSparseSet[T], index: int) =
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

when not defined(nimony):
  proc setLen*[T: object](s: var CSparseSet[T], n: int) =
    check(n >= 0 and n <= high(uint16).int + 1, "CSparseSet length is out of range")
    for i in countdown(s.sparse.high, n):
      s.unset(i)
    for i in 0 ..< n:
      if not s.contains(i):
        s[i] = default(T)
else:
  proc setLen*[T: object and HasDefault](s: var CSparseSet[T], n: int)
      {.requires: n >= 0 and n <= high(uint16).int + 1.} =
    check(n >= 0 and n <= high(uint16).int + 1, "CSparseSet length is out of range")
    for i in countdown(s.sparse.high, n):
      s.unset(i)
    for i in 0 ..< n:
      if not s.contains(i):
        s[i] = default(T)

iterator items*[T: object](s: CSparseSet[T]): T =
  for id in s.actives:
    yield s.dense[s.sparse[id.int] - 1]

iterator mitems*[T: object](s: var CSparseSet[T]): var T =
  for i in 0 ..< s.dense.len:
    yield s.dense[i]

iterator pairs*[T: object](s: CSparseSet[T]): (int, T) =
  for id in s.actives:
    yield (id.int, s.dense[s.sparse[id.int] - 1])


proc clear*[T: object](s: var CSparseSet[T]) =
  s.dense.setLen(0)
  s.denseIds.setLen(0)
  s.sparse.setLen(0)
  s.actives = {}

type
  RawSparseSet* = object
    ## Type-erased view over a `CSparseSet[T]`, sharing identical field layout.
    sparse*: VSeq[int]
    dense*: VSeq[byte]
    denseIds*: seq[uint16]
    actives*: set[uint16]

proc rawByteOffset(p: pointer, offset: int): pointer {.inline.} =
  cast[pointer](cast[uint](p) + uint(offset))

proc ensureSlotZeroed*(s: var RawSparseSet, index: int, stride: int) =
  check(index >= 0 and index <= high(uint16).int, "RawSparseSet index is out of range")
  if index >= s.sparse.len:
    s.sparse.setLen(index + 1)
  if s.sparse[index] == 0:
    let densePtr = addr s.dense
    let denseIdx = seqLenPtr(densePtr)[]
    let cap = unsafeSeqCap(densePtr)
    if denseIdx >= cap:
      growPayload(densePtr, stride, denseIdx + 1)
    let data = unsafeSeqDataPtr(densePtr)
    zeroMem(rawByteOffset(data, denseIdx * stride), stride)
    seqLenPtr(densePtr)[] = denseIdx + 1
    s.sparse[index] = denseIdx + 1
    s.denseIds.add(uint16(index))
    s.actives.incl(uint16(index))
  else:
    let denseIdx = s.sparse[index] - 1
    let data = unsafeSeqDataPtr(addr s.dense)
    zeroMem(rawByteOffset(data, denseIdx * stride), stride)

proc unsetRaw*(s: var RawSparseSet, index: int, stride: int) =
  if index >= 0 and index < s.sparse.len and s.sparse[index] != 0:
    let denseIndex = s.sparse[index] - 1
    let densePtr = addr s.dense
    let last = seqLenPtr(densePtr)[] - 1
    if denseIndex != last:
      let data = unsafeSeqDataPtr(densePtr)
      copyMem(rawByteOffset(data, denseIndex * stride),
        rawByteOffset(data, last * stride), stride)
      let movedId = s.denseIds[last]
      s.denseIds[denseIndex] = movedId
      s.sparse[movedId.int] = denseIndex + 1
    seqLenPtr(densePtr)[] = last
    discard s.denseIds.pop()
    s.sparse[index] = 0
    s.actives.excl(uint16(index))

proc setLenRaw*(s: var RawSparseSet, n: int, stride: int) =
  check(n >= 0 and n <= high(uint16).int + 1, "RawSparseSet length is out of range")
  for i in countdown(s.sparse.high, n):
    s.unsetRaw(i, stride)
  for i in 0 ..< n:
    if uint16(i) notin s.actives:
      s.ensureSlotZeroed(i, stride)

proc clearRaw*(s: var RawSparseSet) =
  seqLenPtr(addr s.dense)[] = 0
  s.denseIds.setLen(0)
  s.sparse.setLen(0)
  s.actives = {}

proc getDensePtrRaw*(s: var RawSparseSet, blockId: int, stride: int): pointer {.inline.} =
  check(blockId >= 0 and blockId < s.sparse.len, "RawSparseSet blockId out of range")
  let denseIdx = s.sparse[blockId] - 1
  check(denseIdx >= 0 and denseIdx < seqLenPtr(addr s.dense)[], "RawSparseSet missing block")
  rawByteOffset(unsafeSeqDataPtr(addr s.dense), denseIdx * stride)
