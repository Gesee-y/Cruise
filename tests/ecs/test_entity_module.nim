import ./test_support
import ../../src/ecs/entity

type Position = object
  x, y: int

suite "Entity module":
  test "entity IDs index a fragment directly":
    var values = newSoAFragArr(Position, 8)
    values.blocks.setLen(1)
    values.newBlockAt(0)
    let entity = Entity(id: 3, archetypeId: 2)
    values[entity] = Position(x: 10, y: 20)

    check values[entity].x == 10
    check values[entity].y == 20
    check $entity == "e3 arch 2"
