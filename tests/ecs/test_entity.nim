import std/[sequtils, bitops]
import ./test_support
include "../../src/ecs/table.nim"

# === DUMMY COMPONENTS ===
type
  Pos = object
    x, y: int

  Vel = object
    vx, vy: int

  Acc = object
    ax, ay: int

# === WORLD SETUP ===
template initWorld(): ECSWorld =
  var w = newECSWorld()
  discard w.registerComponent(Pos)
  discard w.registerComponent(Vel)
  discard w.registerComponent(Acc)
  w

proc myFunc(x: int): int = x+1
# ==========================================================
# ENTITY CREATION
# ==========================================================
suite "ECS Entity creation":

  test "Tuple component values are stored through migration":
    var world = newECSWorld()
    var e = createDenseEntity(world, (Pos(x: 3, y: 4),))
    addComponent(world, e, (Vel(vx: 5, vy: 6),))

    check world.get(Pos, e).x == 3
    check world.get(Vel, e).vx == 5

    removeComponent(world, e, (Vel,))
    check e.obj.archetypeId == world.archGraph.findArchetype(
      [world.registry.toComponentId(Pos)])

  test "Create entity with one component":
    var world = initWorld()
    let e = createDenseEntity(world, (Pos(x: 0, y: 0),))

    let idx = int(e.obj.id and ((1'u shl 32)-1))
    check world.handles[idx] == e.widx
    check e.obj.archetypeID == 1'u

  test "Create entity with multiple components":
    var world = initWorld()
    let e = createDenseEntity(world, (Pos(x: 0, y: 0), Vel(vx: 0, vy: 0)))

    let idx = int(e.obj.id and ((1'u shl 32)-1))
    check world.handles[idx] == e.widx
    check e.obj.archetypeID == world.archGraph.findArchetype([world.registry.toComponentId(Pos), world.registry.toComponentId(Vel)])

  test "Create entity with Dynamic component":
    var world = initWorld()
    let e = createDenseEntity(world, (Pos(x: 0, y: 0), Acc(ax: 0, ay: 0)))

    check e.obj.archetypeID == world.archGraph.findArchetype([world.registry.toComponentId(Pos), world.registry.toComponentId(Acc)])

# ==========================================================
# COMPONENT ACCESS
# ==========================================================
suite "Component access":

  test "Read / write component through entity":
    var world = initWorld()
    let e = createDenseEntity(world, (Pos(x: 0, y: 0),))

    var pos = world.get(Pos)

    pos[e] = Pos(x:42, y:20)
    check pos[e].x == 42
    check pos[e].y == 20

# ==========================================================
# DELETE ENTITY
# ==========================================================
suite "Entity deletion":

  test "Delete entity swaps correctly":
    var world = initWorld()

    let a = createDenseEntity(world, (Pos(x: 0, y: 0),))
    let b = createDenseEntity(world, (Pos(x: 0, y: 0),))
    let c = createDenseEntity(world, (Pos(x: 0, y: 0),))

    let bidB = b.obj.id
    deleteEntity(world, b)

    let idxC = int(c.obj.id and ((1'u shl 32)-1))
    check world.handles[idxC] == c.widx
    check c.obj.id == bidB

  test "Delete last entity":
    var world = initWorld()
    let a = createDenseEntity(world, (Pos(x: 0, y: 0),))
    deleteEntity(world, a)
    check world.archGraph.nodes[a.obj.archetypeID].partition.zones[0].r.e == 0

# ==========================================================
# ADD COMPONENT
# ==========================================================
suite "Add component":

  test "Add new component changes archetype and id":
    var world = initWorld()
    let e = createDenseEntity(world, (Pos(x: 0, y: 0),))
    let oldId = e.obj.id

    addComponent(world, e, (Vel(vx: 0, vy: 0),))
    check e.obj.id != oldId
    check e.obj.archetypeID == 2'u

  test "Add existing component does nothing":
    var world = initWorld()
    let e = createDenseEntity(world, (Pos(x: 0, y: 0),))
    let oldId = e.obj.id

    addComponent(world, e, (Pos(x: 0, y: 0),))
    check e.obj.id == oldId
    check e.obj.archetypeID == 1'u

# ==========================================================
# REMOVE COMPONENT
# ==========================================================
suite "Remove component":

  test "Remove existing component":
    var world = initWorld()
    let e = createDenseEntity(world, (Pos(x: 0, y: 0), Vel(vx: 0, vy: 0)))
    let oldId = e.obj.id

    removeComponent(world, e, (Vel,))
    check e.obj.id != oldId
    check e.obj.archetypeID == world.archGraph.findArchetype([world.registry.toComponentId(Pos)])

  test "Remove absent component does nothing":
    var world = initWorld()
    let e = createDenseEntity(world, (Pos(x: 0, y: 0),))
    let oldId = e.obj.id
    let oldArch = e.obj.archetypeID

    removeComponent(world, e, (Vel,))
    check e.obj.id == oldId
    check e.obj.archetypeID == oldArch

# ==========================================================
# STRESS TESTS
# ==========================================================
suite "Stress tests":

  test "Ping-pong archetype":
    var world = initWorld()
    let e = createDenseEntity(world, (Pos(x: 0, y: 0),))

    for i in 0..<10000:
      addComponent(world, e, (Vel(vx: 0, vy: 0),))
      removeComponent(world, e, (Vel,))

    check e.obj.archetypeID == 1'u

  test "Mass create / delete":
    var world = initWorld()
    var ents: seq[DenseHandle]

    for i in 0..<10000:
      ents.add(createDenseEntity(world, (Pos(x: 0, y: 0),)))

    for i in 0..<5000:
      deleteEntity(world, ents[i])

    var alive = 0
    for e in ents:
      if world.isAlive(e): inc alive

    check alive == 5000

# ==========================================================
# QUERY INTEGRATION
# ==========================================================
suite "Query integration":

  test "Query reflects add/remove":
    var world = initWorld()
    let pid = world.registry.toComponentId(Pos)
    let vid = world.registry.toComponentId(Vel)
    let aid = world.registry.toComponentId(Acc)
    let e = createDenseEntity(world, (Pos(x: 0, y: 0),))

    var q1 = query(world, pid)
    check denseQueryCount(world, q1) == 1

    var q2 = query(world, pid.andq(aid))
    check denseQueryCount(world, q2) == 0

    addComponent(world, e, (Vel(vx: 0, vy: 0),))
    var q3 = query(world, pid.andq(vid))
    check denseQueryCount(world, q3) == 1

    addComponent(world, e, (Acc(ax: 6, ay: 0),))
    var q4 = query(world, pid.andq(aid))
    check denseQueryCount(world, q4) == 1

    removeComponent(world, e, (Acc,))
    check denseQueryCount(world, q4) == 0

    removeComponent(world, e, (Vel,))
    check denseQueryCount(world, q3) == 0
