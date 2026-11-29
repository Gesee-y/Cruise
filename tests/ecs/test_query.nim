import sequtils
import ./test_support
include "../../src/ecs/table.nim"

type
  Position = object
    x, y: float32
  Velocity = object
    x, y: float32
  Health = object
    hp: int
  Dead = object

proc newPosition(x,y:float32):Position = Position()
proc setComponent[T](blk: var T, i:uint, v:Position) =
  blk.data.x[i] = v.x*2
  blk.data.y[i] = v.y/2

proc initTestWorld(): ECSWorld =
  var w = newECSWorld()
  discard w.registerComponent(Position, true)
  discard w.registerComponent(Velocity)
  discard w.registerComponent(Health)
  discard w.registerComponent(Dead)

  #discard w.createDenseEntity((Position(x: 0, y: 0),))
  #discard w.createEntity(Position,1)
  #discard w.createEntity(Position,2)
  #discard w.createEntity(1,2)
  #discard w.createEntity(Position,1)
  #discard w.createEntity(1,2,3)
  #discard w.createEntity(Position,3)

  #discard w.createSparseEntity((Position(x: 0, y: 0),))
  #discard w.createSparseEntity(Position,1)
  #discard w.createSparseEntity(Position,2)
  #discard w.createSparseEntity(Velocity,2)
  #discard w.createSparseEntity(Position,1)
  #discard w.createSparseEntity(Velocity,2,3)
  #discard w.createSparseEntity(Position,3)

  return w

var w = initTestWorld()

suite "QueryFilter":

  test "dense and sparse set/get":
    var q = newQueryFilter()

    q.dSet(3)
    q.sSet(7)

    check q.dGet(3)
    check q.sGet(7)
    check not q.dGet(2)

  test "logic ops":
    var a = newQueryFilter()
    var b = newQueryFilter()

    a.dSet(1); b.dSet(2)
    a.sSet(1); b.sSet(2)

    let c = a or b
    check c.dGet(1)
    check c.dGet(2)
    check c.sGet(1)
    check c.sGet(2)

suite "QuerySignature building":

  test "include only":
    let sig = buildQuerySignature[(Position, Velocity)](w, @[
      includeComp(w.registry.toComponentId(Position)),
      includeComp(w.registry.toComponentId(Velocity))
    ])

    check sig.modified.len == 0
    check sig.notModified.len == 0
    check sig.includeMask[0] != 0
    check sig.excludeMask[0] == 0

  test "exclude only":
    let sig = buildQuerySignature[()](w, @[
      excludeComp(w.registry.toComponentId(Dead))
    ])

    check sig.excludeMask[0] != 0

  test "modified implies include":
    let pid = w.registry.toComponentId(Position)
    let sig = buildQuerySignature[(Position,)](w, @[
      modifiedComp(pid)
    ])

    check pid in sig.modified
    check (sig.includeMask and maskOf(pid))[0] != 0

suite "matchesArchetype":

  test "matches include":
    let arch = maskOf(0, 1)
    let sig = buildQuerySignature[(Position,)](w, @[includeComp(w.registry.toComponentId(Position)) ])
    check matchesArchetype(sig, arch)

  test "fails exclude":
    let arch = maskOf(0, 3)
    let sig = buildQuerySignature[()](w, @[excludeComp(w.registry.toComponentId(Dead)) ])
    check not matchesArchetype(sig, arch)

suite "Dense query basic":

  test "dense include":
    let e1 = w.createDenseEntity((Position(x: 0, y: 0), Velocity(x: 0, y: 0)))
    let e2 = w.createDenseEntity((Position(x: 0, y: 0),))
    let e3 = w.createDenseEntity((Velocity(x: 0, y: 0),))

    let sig = query(w, w.registry.toComponentId(Position))
    check denseQueryCount(w, sig) == 2

  test "dense filter":
    var q = newQueryFilter()
    let e = w.createDenseEntity((Position(x: 0, y: 0),))
    q.set(e)

    var sig = query(w, w.registry.toComponentId(Position))
    sig.addFilter(q)
    check denseQueryCount(w, sig) == 1

  test "dense include + exclude":
    let pid = w.registry.toComponentId(Position)
    let vid = w.registry.toComponentId(Velocity)
    let sig = query(w, pid.queryExpr and not vid.queryExpr)
    check denseQueryCount(w, sig) == 2

  test "dense query sugar":
    let pid = w.registry.toComponentId(Position)
    let vid = w.registry.toComponentId(Velocity)
    var sig = w.query(pid and not vid.queryExpr)
    var cnt = 0

    for (bid, r) in w.denseQuery(sig):
      for i in r:
        cnt += 1

    check cnt == 2

suite "Dense query change tracking":

  test "modified component only":
    let e1 = w.createDenseEntity((Position(x: 0, y: 0),))
    let e2 = w.createDenseEntity((Position(x: 0, y: 0),))
    var pos = w.get(Position, true)
    var c = 0

    pos[e1] = Position(x:1, y:2)
    #w.clearChanges()

    pos[e2] = Position(x:3, y:4)

    let sig = query(w, modified(w.registry.toComponentId(Position)))
    for (bid, r) in denseQuery(w, sig):
      for _ in r:
        c += 1

    check c == 2

  test "not modified":
    let pid = w.registry.toComponentId(Position)
    let sig = query(w, pid and not (modified(pid)))
    var c = 0
    for (bid, r) in denseQuery(w, sig):
      for _ in r:
        c += 1

    check c == 3

suite "Sparse query basic":

  test "sparse include":
    let s1 = w.createSparseEntity((Position(x: 0, y: 0),))
    let s2 = w.createSparseEntity((Position(x: 0, y: 0), Velocity(x: 0, y: 0)))
    let s3 = w.createSparseEntity((Velocity(x: 0, y: 0),))

    let sig = query(w, w.registry.toComponentId(Position))
    check sparseQueryCount(w, sig) == 2

  test "sparse exclude":
    let pid = w.registry.toComponentId(Position)
    let vid = w.registry.toComponentId(Velocity)
    let sig = query(w, pid and not vid.queryExpr)
    check sparseQueryCount(w, sig) == 1

  test "sparse query sugar":
    let pid = w.registry.toComponentId(Position)
    let vid = w.registry.toComponentId(Velocity)
    var sig = w.query(pid and not vid.queryExpr)
    var cnt = 0

    for (bid, r) in w.sparseQuery(sig):
      for i in r:
        cnt += 1

    check cnt == 1

suite "Sparse query change tracking":

  test "modified sparse":
    let s1 = w.createSparseEntity((Position(x: 0, y: 0),))
    let s2 = w.createSparseEntity((Position(x: 0, y: 0),))
    var pos = w.get(Position, true)
    var c = 0

    #w.clearChanges()
    pos[s2] = Position(x:5, y:6)

    let sig = query(w, modified(w.registry.toComponentId(Position)))
    check sparseQueryCount(w, sig) == 1

suite "Dense / Sparse equivalence":

  test "same semantic result":
    var d = w.createDenseEntity((Position(x: 0, y: 0), Velocity(x: 0, y: 0)))
    var s = w.makeSparse(d)
    var c = 0

    let sig = query(w, modified(w.registry.toComponentId(Position)))
    check sparseQueryCount(w, sig) == 1

    let d2 = w.makeDense(s)
    for (bid, r) in denseQuery(w, sig):
      for _ in r:
        c += 1

    check c == 2

suite "Query DSL":

  test "complex expression":
    let pid = w.registry.toComponentId(Position)
    let vid = w.registry.toComponentId(Velocity)
    let did = w.registry.toComponentId(Dead)
    let sig = query(w, pid.queryExpr and modified(vid) and not did.queryExpr)

    check sig.components.len == 3

suite "Typed QueryExpr API":

  test "andq, orq, xorq, not , modified":
    var w2 = newECSWorld()
    let pid = w2.registerComponent(Position)
    let vid = w2.registerComponent(Velocity)
    let hid = w2.registerComponent(Health)

    discard w2.createDenseEntity((Position(x: 0, y: 0),))
    discard w2.createDenseEntity((Velocity(x: 0, y: 0),))
    discard w2.createDenseEntity((Position(x: 0, y: 0), Velocity(x: 0, y: 0)))
    discard w2.createDenseEntity((Position(x: 0, y: 0), Health(hp: 0)))

    let sigAnd = w2.buildQuerySignature(pid and vid.queryExpr)
    check denseQueryCount(w2, sigAnd) == 1

    let sigAndNot = w2.buildQuerySignature(pid and not vid.queryExpr)
    check denseQueryCount(w2, sigAndNot) == 2

    let sigOr = w2.buildQuerySignature(vid or hid.queryExpr)
    check denseQueryCount(w2, sigOr) == 3

    let sigXor = w2.buildQuerySignature(pid xor vid.queryExpr)
    check denseQueryCount(w2, sigXor) == 3

    # Sparse queries with QueryExpr
    discard w2.createSparseEntity([pid])
    discard w2.createSparseEntity([vid])
    discard w2.createSparseEntity([pid, vid])
    discard w2.createSparseEntity([pid, hid])

    check w2.sparseQueryCount(pid and vid.queryExpr) == 1
    check w2.sparseQueryCount(pid and not vid.queryExpr) == 2
    check w2.sparseQueryCount(vid or hid.queryExpr) == 3
    check w2.sparseQueryCount(pid xor vid.queryExpr) == 3

    # Backtick infix / method syntax
    check w2.denseQueryCount(pid and vid.queryExpr) == 1
    check w2.denseQueryCount(pid and not vid.queryExpr) == 2
    check w2.denseQueryCount(vid or hid.queryExpr) == 3
    check w2.denseQueryCount(pid xor vid.queryExpr) == 3
    check w2.sparseQueryCount(pid and not vid.queryExpr) == 2
    check w2.sparseQueryCount(vid or hid.queryExpr) == 3
