import bitops
import ./test_support
include "../../src/ecs/table.nim"

type
  Pos = object
    x:int
  Vel = object
    x:int
  Acc = object
    x:int

suite "Sparse ECS logic":

  test "allocate single sparse entity":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)

    let e = w.createSparseEntity([pid])
    check e.id == 0

    let mask = w.registry.entries[pid].raw.getSparseMask()

    check mask[][0] == true

  test "allocate multiple sparse entities sequential":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)

    let ents = w.createSparseEntities(10, [pid])
    check ents.len == 10

    for i,e in ents:
      check e.id == uint(i)

    let mask = w.registry.entries[pid].raw.getSparseMask()

    for i in 0..<10:
      check ((mask[].getL0(0) shr i) and 1'u) == 1'u

  test "delete sparse entity and reuse id":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)

    var e1 = w.createSparseEntity([pid])
    var e2 = w.createSparseEntity([pid])

    w.deleteEntity(e1)

    let e3 = w.createSparseEntity([pid])
    check e3.id == e1.id

  test "activate and deactivate sparse component":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)
    let vid = w.registerComponent(Vel)

    var e = w.createSparseEntity([pid])
    w.addComponent(e, [vid])

    var pmask = w.registry.entries[pid].raw.getSparseMask()
    var vmask = w.registry.entries[vid].raw.getSparseMask()

    check pmask[][0] == true
    check vmask[][0] == true
    w.removeComponent(e, [vid])

    check vmask[][0] == false

  test "migrate sparse handle by archetype ID":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)
    let vid = w.registerComponent(Vel)
    var e = w.createSparseEntity([pid])
    let posOnly = w.sparse_arch[e.id]
    let withVelocity = w.archGraph.addComponent(posOnly, vid)

    w.migrateEntity(e, withVelocity)
    check w.isAlive(e)
    check w.sparse_arch[e.id] == withVelocity
    var posMask = w.registry.entries[pid].raw.getSparseMask()
    var velMask = w.registry.entries[vid].raw.getSparseMask()
    check posMask[][0] == true
    check velMask[][0] == true

    w.migrateEntity(e, posOnly)
    check w.sparse_arch[e.id] == posOnly
    check posMask[][0] == true
    check velMask[][0] == false

  test "tuple component values migrate and store directly":
    var w = newECSWorld()
    var e = w.createSparseEntity((Pos(x: 7),))
    w.addComponent(e, (Vel(x: 11),))

    check w.get(Pos, e).x == 7
    check w.get(Vel, e).x == 11

    w.removeComponent(e, (Vel,))
    check w.sparse_arch[e.id] == w.archGraph.findArchetype(
      [w.registry.toComponentId(Pos)])

  test "batch allocate activates all bits":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)

    let ents = w.createSparseEntities(64, [pid])
    let mask = w.registry.entries[pid].raw.getSparseMask()

    check mask[].getL0(0) == (not 0'u)

  test "batch activation works":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)
    let vid = w.registerComponent(Vel)

    let ents = w.createSparseEntities(32, [pid])
    var ids: seq[uint]
    for e in ents: ids.add(e.id)

    w.activateComponentsSparse(ids, [vid])

    let vmask = w.registry.entries[vid].raw.getSparseMask()

    for i in 0..<32:
      check ((vmask[].getL0(0) shr i) and 1'u) == 1'u

  test "batch deactivation works":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)

    let ents = w.createSparseEntities(32, [pid])
    var ids: seq[uint]
    for e in ents: ids.add(e.id)

    w.deactivateComponentsSparse(ids, [pid])

    let mask = w.registry.entries[pid].raw.getSparseMask()

    check mask[][0] == false
    check mask[].getL0(0) == 0'u

  test "free_list integrity after deletes":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)

    var ents = w.createSparseEntities(10, [pid])
    for i in 0..<ents.len:
      var e = ents[i]
      w.deleteEntity(e)

    check w.free_list.len == 64

    let e = w.createSparseEntity([pid])
    check e.id < 10

  test "no ghost bits after delete":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos)

    var e = w.createSparseEntity([pid])
    w.deleteEntity(e)

    let mask = w.registry.entries[pid].raw.getSparseMask()

    check mask[][0] == false
