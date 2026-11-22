import std/[syncio]
when defined(nimony):
  import std/[assertions]

import ../../src/ecs/fragment

type
  Position = object
    x, y, z: float32

const TestBlockSize = (sizeof(uint) * 8) * (sizeof(uint) * 8)
const TestIdShift = 12

proc main() =
  echo "start"
  # New Test
  block:
    echo "Copies a SoA slot without its component type"

    var fragments = newSoAFragArr(Position, 8)
    fragments.blocks.setLen(1)    
    fragments[0] = Position(x: 100, y: 200, z: 300)

    let raw = fragments.getRawInterface()
    raw.layout.copySlotDenseDense(raw.getBlock(0), raw.getBlock(0), 3, 0)

    assert fragments[3] == Position(x: 100, y: 200, z: 300)


  # New Test
  block:
    echo "Reads and writes AoS values through the SoA layout"

    var fragments = newSoAFragArr(Position, 8)
    fragments.blocks.setLen(1)
    let raw = fragments.getRawInterface()
    var source = Position(x: 42, y: 84, z: 126)
    var destination = default(Position)

    raw.layout.writeAosToDense(raw.getBlock(0), 2, addr source)
    raw.layout.readAosFromDense(addr destination, raw.getBlock(0), 2)

    assert destination == source
    assert fragments[2] == source

  # New Test
  block:
    echo "Overrides values using packed dense identifiers"

    var fragments = newSoAFragArr(Position, TestBlockSize)
    fragments.blocks.setLen(2)
    let sourceId = 1'u32
    let destinationId = (1'u32 shl TestIdShift) or 5'u32
    fragments[sourceId] = Position(x: 777, y: 888, z: 999)

    let raw = fragments.getRawInterface()
    raw.overrideVals(destinationId, sourceId)

    assert fragments[destinationId] == fragments[sourceId]

  # New Test
  block:
    echo "Batch override migrates values across dense blocks"

    var fragments = newSoAFragArr(Position, TestBlockSize)
    fragments.blocks.setLen(2)
    let entities = [0'u32, 1'u32]
    let swaps = [(1'u32 shl TestIdShift), (1'u32 shl TestIdShift) or 1'u32]
    let additions = [10'u32, 11'u32]

    fragments[entities[0]] = Position(x: 10)
    fragments[entities[1]] = Position(x: 20)
    fragments[swaps[0]] = Position(x: 100)
    fragments[swaps[1]] = Position(x: 200)

    let raw = fragments.getRawInterface()
    raw.overrideValsBatch(@entities, @swaps, @additions)

    assert fragments[additions[0]].x == 10
    assert fragments[additions[1]].x == 20
    assert fragments[entities[0]].x == 100
    assert fragments[entities[1]].x == 200

main()
