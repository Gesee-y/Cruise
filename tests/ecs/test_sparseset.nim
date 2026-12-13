import ../support
import ../../src/ecs/sparseset

type Block = object
  value: int

suite "CSparseSet module":
  test "stores values by sparse key":
    var blocks: CSparseSet[Block] = default(CSparseSet[Block])
    blocks[7] = Block(value: 70)
    blocks[2] = Block(value: 20)

    check blocks.len == 2
    check blocks.contains(7)
    check blocks[7].value == 70

  test "removes an entry and repairs moved keys":
    var blocks: CSparseSet[Block] = default(CSparseSet[Block])
    blocks[1] = Block(value: 10)
    blocks[4] = Block(value: 40)
    blocks[9] = Block(value: 90)

    blocks.unset(4)

    check blocks.len == 2
    check not blocks.contains(4)
    check blocks[1].value == 10
    check blocks[9].value == 90

  test "setLen creates and removes indexed defaults":
    var blocks: CSparseSet[Block] = default(CSparseSet[Block])
    blocks.setLen(3)
    check blocks.len == 3
    check blocks.contains(0)
    check blocks.contains(2)

    blocks.setLen(1)
    check blocks.len == 1
    check blocks.contains(0)
    check not blocks.contains(2)
