# Sparse-indexed storage for fragment blocks.

type
  CSparseSet*[T] = object
    sparse: seq[int]                 # Dense position + 1; zero means absent.
    dense: seq[T]
    denseIds: seq[uint16]
    actives: set[uint16]

template contains*[T](s: CSparseSet[T], i: SomeInteger): bool =
  i >= 0 and i <= high(uint16).int and uint16(i) in s.actives

template `[]`*[T](s: CSparseSet[T], i: SomeInteger): untyped =
  s.dense[s.sparse[i.int] - 1]

template `[]`*[T](s: var CSparseSet[T], i: SomeInteger): untyped =
  s.dense[s.sparse[i.int] - 1]

proc getMut*[T](s: var CSparseSet[T], i: SomeInteger): var T =
  s.dense[s.sparse[i.int] - 1]

template `[]=`*[T](s: var CSparseSet[T], i: SomeInteger, value: T) =
  block:
    let index = i.int
    doAssert index >= 0 and index <= high(uint16).int
    if index >= s.sparse.len:
      s.sparse.setLen(index + 1)
    if s.sparse[index] == 0:
      s.sparse[index] = s.dense.len + 1
      s.dense.add(default(T))
      s.denseIds.add(uint16(index))
      s.actives.incl(uint16(index))
    s.dense[s.sparse[index] - 1] = value

template len*[T](s: CSparseSet[T]): int = s.dense.len

proc unset*[T](s: var CSparseSet[T], index: SomeInteger) =
  let i = index.int
  if i >= 0 and i < s.sparse.len and s.sparse[i] != 0:
    let denseIndex = s.sparse[i] - 1
    let last = s.dense.high
    if denseIndex != last:
      s.dense[denseIndex] = move(s.dense[last])
      let movedId = s.denseIds[last]
      s.denseIds[denseIndex] = movedId
      s.sparse[movedId.int] = denseIndex + 1
    s.dense.setLen(last)
    s.denseIds.setLen(last)
    s.sparse[i] = 0
    s.actives.excl(uint16(i))

proc setLen*[T](s: var CSparseSet[T], n: int) =
  doAssert n >= 0 and n <= high(uint16).int + 1
  for i in countdown(s.sparse.high, n):
    s.unset(i)
  for i in 0 ..< n:
    if not s.contains(i):
      s[i] = default(T)

iterator items*[T](s: CSparseSet[T]): T =
  for value in s.dense:
    yield value

iterator mitems*[T](s: var CSparseSet[T]): var T =
  for i in 0 ..< s.dense.len:
    yield s.dense[i]

iterator pairs*[T](s: CSparseSet[T]): (int, T) =
  for id in s.actives:
    yield (id.int, s.dense[s.sparse[id.int] - 1])

template clear*[T](s: var CSparseSet[T]) =
  s.dense.setLen(0)
  s.denseIds.setLen(0)
  s.sparse.setLen(0)
  s.actives = {}
