when not defined(nimony):
  import bitops
import ../support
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
    let pid = w.registerComponent(Pos).ComponentId

    let e = w.createSparseEntity([pid])
    check e.id.toSparseIdx == 0'u

    let entries = w.registry.entries
    check pid.int < entries.len
    if pid.int < entries.len:
      let mask = entries[pid.int].raw.getSparseMask()
      check mask[][0] == true

  test "allocate multiple sparse entities sequential":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId

    let ents = w.createSparseEntities(10, [pid])
    check ents.len == 10

    for i,e in ents:
      check e.id.toSparseIdx == uint(i)

    let entries = w.registry.entries
    check pid.int < entries.len
    if pid.int < entries.len:
      let mask = entries[pid.int].raw.getSparseMask()
      for i in 0..<10:
        check ((mask[].getL0(0) shr i) and 1'u) == 1'u

  test "delete sparse entity and reuse id":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId

    var e1 = w.createSparseEntity([pid])
    var e2 = w.createSparseEntity([pid])

    w.deleteEntity(e1)

    let e3 = w.createSparseEntity([pid])
    check e3.id == e1.id

  test "activate and deactivate sparse component":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId
    let vid = w.registerComponent(Vel).ComponentId

    var e = w.createSparseEntity([pid])
    w.addComponent(e, [vid])

    let entries = w.registry.entries
    check pid.int < entries.len and vid.int < entries.len
    if pid.int < entries.len and vid.int < entries.len:
      var pmask = entries[pid.int].raw.getSparseMask()
      var vmask = entries[vid.int].raw.getSparseMask()

      check pmask[][0] == true
      check vmask[][0] == true
      w.removeComponent(e, [vid])

      check vmask[][0] == false

  test "migrate sparse handle by archetype ID":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId
    let vid = w.registerComponent(Vel).ComponentId
    var e = w.createSparseEntity([pid])
    let posOnly = sparseArchAt(w.sparse_arch, e.id.toSparseIdx.int)
    let withVelocity = w.archGraph.addComponent(posOnly, vid)

    w.migrateEntity(e, withVelocity)
    check w.isAlive(e)
    check sparseArchAt(w.sparse_arch, e.id.toSparseIdx.int) == withVelocity
    let entries = w.registry.entries
    check pid.int < entries.len and vid.int < entries.len
    if pid.int < entries.len and vid.int < entries.len:
      var posMask = entries[pid.int].raw.getSparseMask()
      var velMask = entries[vid.int].raw.getSparseMask()
      check posMask[][0] == true
      check velMask[][0] == true

      w.migrateEntity(e, posOnly)
      check sparseArchAt(w.sparse_arch, e.id.toSparseIdx.int) == posOnly
      check posMask[][0] == true
      check velMask[][0] == false

  test "tuple component values migrate and store directly":
    var w = newECSWorld()
    var e = w.createSparseEntity((Pos(x: 7),))
    w.addComponent(e, (Vel(x: 11),))

    check w.get(Pos, e).x == 7
    check w.get(Vel, e).x == 11

    w.removeComponent(e, (Vel,))
    check sparseArchAt(w.sparse_arch, e.id.toSparseIdx.int) == w.archGraph.findArchetype(
      [w.registry.toComponentId(Pos)])

  test "batch allocate activates all bits":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId

    let ents = w.createSparseEntities(64, [pid])
    let entries = w.registry.entries
    check pid.int < entries.len
    if pid.int < entries.len:
      let mask = entries[pid.int].raw.getSparseMask()
      check mask[].getL0(0) == (not 0'u)

  test "sparse set tracks multiple sparse blocks":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId

    discard w.createSparseEntities(UINT_BITS + 2, [pid])

    let pos = w.get(Pos)
    check pos.sparse.contains(0)
    check pos.sparse.contains(1)

    let mask = w.registry.entries[pid.int].raw.getSparseMask()
    check mask[].getL0(0) == high(uint)
    check mask[].getL0(1) == 3'u

  test "batch activation works":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId
    let vid = w.registerComponent(Vel).ComponentId

    let ents = w.createSparseEntities(32, [pid])
    var ids: seq[EntityId] = @[]
    for e in ents: ids.add(e.id)

    w.activateComponentsSparse(ids, [vid])

    let entries = w.registry.entries
    check vid.int < entries.len
    if vid.int < entries.len:
      let vmask = entries[vid.int].raw.getSparseMask()
      for i in 0..<32:
        check ((vmask[].getL0(0) shr i) and 1'u) == 1'u

  test "batch deactivation works":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId

    let ents = w.createSparseEntities(32, [pid])
    var ids: seq[EntityId] = @[]
    for e in ents: ids.add(e.id)

    w.deactivateComponentsSparse(ids, [pid])

    let entries = w.registry.entries
    check pid.int < entries.len
    if pid.int < entries.len:
      let mask = entries[pid.int].raw.getSparseMask()
      check mask[][0] == false
      check mask[].getL0(0) == 0'u

  test "free_list integrity after deletes":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId

    var ents = w.createSparseEntities(10, [pid])
    for i in 0..<ents.len:
      var e = ents[i]
      w.deleteEntity(e)

    check w.free_list.len == 64

    let e = w.createSparseEntity([pid])
    check e.id.toSparseIdx < 10'u

  test "no ghost bits after delete":
    var w = newECSWorld()
    let pid = w.registerComponent(Pos).ComponentId

    var e = w.createSparseEntity([pid])
    w.deleteEntity(e)

    let entries = w.registry.entries
    check pid.int < entries.len
    if pid.int < entries.len:
      let mask = entries[pid.int].raw.getSparseMask()
      check mask[][0] == false
