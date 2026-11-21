# Sparse-indexed storage for fragment blocks.

type
  CSparseSet*[T: object] = object
    sparse: seq[int]                 # Dense position + 1; zero means absent.
    dense: seq[T]
    denseIds: seq[uint16]
    actives: set[uint16]

proc contains*[T: object](s: CSparseSet[T], i: int): bool =
  i >= 0 and i <= high(uint16).int and uint16(i) in s.actives

proc `[]`*[T: object](s: CSparseSet[T], i: SomeInteger): T =
  s.dense[s.sparse[i.int] - 1]

proc `[]`*[T: object](s: var CSparseSet[T], i: SomeInteger): var T =
  s.dense[s.sparse[i.int] - 1]

proc getMut*[T: object](s: var CSparseSet[T], i: SomeInteger): var T =
  s.dense[s.sparse[i.int] - 1]

proc `[]=`*[T: object](s: var CSparseSet[T], i: SomeInteger, value: T) =
  let index = i.int
  assert index >= 0 and index <= high(uint16).int
  if index >= s.sparse.len:
    s.sparse.setLen(index + 1)
  if s.sparse[index] == 0:
    s.sparse[index] = s.dense.len + 1
    var empty: T
    s.dense.add(empty)
    s.denseIds.add(uint16(index))
    s.actives.incl(uint16(index))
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

proc setLen*[T: object](s: var CSparseSet[T], n: int) =
  assert n >= 0 and n <= high(uint16).int + 1
  for i in countdown(s.sparse.high, n):
    s.unset(i)
  for i in 0 ..< n:
    if not s.contains(i):
      var empty: T
      s[i] = empty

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
