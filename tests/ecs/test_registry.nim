import ../../src/ecs/registry
import std/tables
import ./test_support

############################################
# TEST COMPONENT TYPE
############################################

type
  Position = object
    x:int
    y:int
  
  Velocity = object
    vx:int
    vy:int

const
  N = 8

############################################
# HELPERS
############################################

proc newRegistry(): ComponentRegistry =
  var r = ComponentRegistry()
  r.entries = @[]
  r.cmap = initTable[string,int]()
  r

############################################
# TESTS
############################################

suite "ComponentRegistry – core behavior":

  test "Register single component":
    var reg = newRegistry()
    discard reg.registerComponent(Position)

    check reg.entries.len == 1
    check reg.cmap.hasKey("Position")
    check reg.cmap.getOrDefault("Position", -1) == 0

  test "Retrieve component entry by index":
    var reg = newRegistry()
    discard reg.registerComponent(Position)

    let entry = reg.getEntry(0)
    check entry.raw.rawPointer != nil

  test "Resize operation affects fragment array":
    var reg = newRegistry()
    discard reg.registerComponent(Position)

    let entry = reg.getEntry(0)
    entry.raw.resize(2)

    let frag = getValue[Position, false](entry)
    check frag.blocks.len == 2

  test "New block at specific index":
    var reg = newRegistry()
    discard reg.registerComponent(Position)

    let entry = reg.getEntry(0)
    entry.raw.resize(1)
    entry.raw.newBlockAt(0)

    let frag = getValue[Position, false](entry)
    check frag.blocks.contains(0)

  test "New block with offset":
    var reg = newRegistry()
    discard reg.registerComponent(Position)

    let entry = reg.getEntry(0)
    entry.raw.newBlockAt(0)
    
    let frag = getValue[Position, false](entry)
    check frag.blocks.len == 1

  test "Override values moves data correctly":
    var reg = newRegistry()
    discard reg.registerComponent(Position)

    let entry = reg.getEntry(0)
    entry.raw.newBlockAt(0)

    var frag = getValue[Position, false](entry)
    frag[0.EntityId] = Position(x: 1, y: 1)
    frag[1.EntityId] = Position(x: 9, y: 9)

    entry.raw.overrideVals(0.EntityId, 1.EntityId)

    let p = frag[0.EntityId]
    check p.x == 9
    check p.y == 9

  test "Multiple registry entries remain independent":

    var reg = newRegistry()
    discard reg.registerComponent(Position)
    discard reg.registerComponent(Velocity)

    check reg.entries.len == 2
    check reg.cmap.getOrDefault("Position", -1) == 0
    check reg.cmap.getOrDefault("Velocity", -1) == 1

    let posEntry = reg.getEntry(0)
    let velEntry = reg.getEntry(1)

    posEntry.raw.newBlockAt(0)
    velEntry.raw.newBlockAt(0)

    var posFrag = getValue[Position, false](posEntry)
    var velFrag = getValue[Velocity, false](velEntry)

    posFrag[0.EntityId] = Position(x: 3, y: 4)
    velFrag[0.EntityId] = Velocity(vx: 7, vy: 8)

    check posFrag[0.EntityId].x == 3
    check velFrag[0.EntityId].vx == 7
