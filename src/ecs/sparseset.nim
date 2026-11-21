# Sparse-indexed storage for fragment blocks.

import ./checks

type
  CSparseSet*[T: object] = object
    sparse: seq[int]                 # Dense position + 1; zero means absent.
    dense: seq[T]
    denseIds: seq[uint16]
    actives: set[uint16]

proc contains*[T: object](s: CSparseSet[T], i: int): bool
    {.ensures: not result or (i >= 0 and i <= high(uint16).int).} =
  if i < 0 or i > high(uint16).int:
    return false
  uint16(i) in s.actives

when defined(nimony):
  proc denseIndexOf[T: object](s: CSparseSet[T], i: int): int
      {.requires: s.contains(i),
        ensures: result >= 0 and result < s.dense.len.} =
    result = s.sparse[i] - 1
    {.assume: result >= 0 and result < s.dense.len.}

  proc `[]`*[T: object](s: CSparseSet[T], i: int): var T
      {.requires: s.contains(i).} =
    s.dense[s.denseIndexOf(i)]
else:
  proc `[]`*[T: object](s: CSparseSet[T], i: SomeInteger): T =
    s.dense[s.sparse[i.int] - 1]

  proc `[]`*[T: object](s: var CSparseSet[T], i: SomeInteger): var T =
    s.dense[s.sparse[i.int] - 1]

when defined(nimony):
  proc getMut*[T: object](s: var CSparseSet[T], i: int): var T
      {.requires: s.contains(i).} =
    s.dense[s.denseIndexOf(i)]
else:
  proc getMut*[T: object](s: var CSparseSet[T], i: SomeInteger): var T =
    s.dense[s.sparse[i.int] - 1]

proc rawDenseData*[T: object](s: var CSparseSet[T]): pointer =
  if s.dense.len > 0:
    result = cast[pointer](addr s.dense[0])

proc rawSparseMap*[T: object](s: var CSparseSet[T]): pointer =
  if s.sparse.len > 0:
    result = cast[pointer](addr s.sparse[0])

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
      s.dense[denseIndex] = move(s.dense[last])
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
