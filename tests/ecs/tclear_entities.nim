import std/[syncio]
include "../../src/ecs/table.nim"


block:
  var world = newECSWorld(4)
  discard world.createDenseEntity([])
  world.clearEntities(4)
  let first = world.createDenseEntity([])
  let second = world.createDenseEntity([])
  assert first.wid != second.wid
  echo "clearEntities dense ids: ", first.wid, ", ", second.wid