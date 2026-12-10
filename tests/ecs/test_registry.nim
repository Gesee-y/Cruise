import ../../src/ecs/registry
import ../support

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

  PositionExtra = object
    value:int

  Positional = object
    value:int

  Position2 = object
    value:int

  Position_Extra = object
    value:int

const
  N = 8

############################################
# HELPERS
############################################

proc newRegistry(): ComponentRegistry =
  initComponentRegistry()

############################################
# TESTS
############################################

suite "ComponentRegistry – core behavior":

  test "Register single component":
    var reg = newRegistry()
    discard reg.registerComponent(Position)

    check reg.entries.len == 1
    check reg.cmap.hasKey("Position")
    check reg.cmap.getOrDefault("Position") == 0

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
    check reg.cmap.getOrDefault("Position") == 0
    check reg.cmap.getOrDefault("Velocity") == 1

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

  test "Component name trie distinguishes shared prefixes":
    var reg = newRegistry()
    let positionId = reg.registerComponent(Position)
    let extraId = reg.registerComponent(PositionExtra)
    let positionalId = reg.registerComponent(Positional)
    let numberedId = reg.registerComponent(Position2)
    let underscoredId = reg.registerComponent(Position_Extra)

    check positionId != extraId
    check extraId != positionalId
    check numberedId != underscoredId
    check reg.cmap.hasKey("Position")
    check "Position" in reg.cmap
    check reg.cmap.hasKey("PositionExtra")
    check reg.cmap.hasKey("Positional")
    check reg.cmap.hasKey("Position2")
    check reg.cmap.hasKey("Position_Extra")
    check not reg.cmap.hasKey("PositionE")
    check not reg.cmap.hasKey("Position-Extra")
    check not ("PositionE" in reg.cmap)
    check reg.cmap.getOrDefault("PositionE") == positionId
    check reg.toComponentId(Position) == positionId
    check reg.toComponentId("PositionExtra") == extraId
    check reg.registerComponent(Position) == positionId
    check reg.entries.len == 5
