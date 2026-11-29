when defined(nimony):
  import std/[syncio, assertions]
  import ../../src/ecs/constants
  import ../../src/ecs/checks
  import ../../src/ecs/sparseset
  import ../../src/ecs/hibitset
  import ../../src/ecs/query_filter
  import ../../src/ecs/fragment
  template suite*(name: string, body: untyped) =
    block:
      echo "[Suite] ", name
      body
  template test*(name: string, body: untyped) =
    block:
      echo "  [Test] ", name
      body
  template check*(cond: bool) =
    if not cond:
      echo "    [FAIL] check failed"
      assert false
    else:
      echo "    [OK]"
  template expect*(exc: typedesc, body: untyped) =
    var caught = false
    try:
      body
    except:
      caught = true
    assert caught, "Expected exception"
else:
  import unittest
  import ../../src/ecs/fragment

type
  Position = object
    x, y, z: float32

  Velocity = object
    dx, dy, dz: float32

func newPosition(x, y, z: float32): Position =
  Position(x: x, y: y, z:z)

when defined(nimony):
  func setComponent[N: static int, P: static bool](blk: var SoAFragment[N, P, toSoATuple(Position, N), Position], i: uint, v: Position) =
    blk.data.x[i] = v.x * 2
    blk.data.y[i] = v.y / 2

###############################################
## BASIC CONSTRUCTION
#############################################

suite "FragmentArray construction":

  test "Empty array is valid":
    var arr = newSoAFragArr(Position, 8)
    check arr.blocks.len == 0
    check arr.sparse.len == 0

  test "Explicit block creation":
    var arr = newSoAFragArr(Position, 4)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    check arr.blocks.len == 1
    check arr.blocks.contains(0)


#############################################
## READ / WRITE SEMANTICS
#############################################

suite "Read / Write correctness":

  test "Write then read same index":
    var arr = newSoAFragArr(Position, 8)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[3] = Position(x:1, y:2, z:3)
    let p = arr[3]

    check p.x == 1
    check p.y == 2
    check p.z == 3

  test "Overwrite value replaces old one":
    var arr = newSoAFragArr(Position, 8)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[1] = Position(x:1)
    arr[1] = Position(x:42)

    check arr[1].x == 42


#############################################
## BLOCK BOUNDARIES
#############################################

suite "Block boundaries and offsets":

  test "Multiple blocks store correct offsets":
    var arr = newSoAFragArr(Position, DEFAULT_BLK_SIZE)
    arr.blocks.setLen(3)
    arr.newBlockAt(0)
    arr.newBlockAt(1)
    arr.newBlockAt(2)

    arr[0]  = Position(x:0)
    arr[4]  = Position(x:4)
    arr[8]  = Position(x:8)

    check arr[0].x == 0
    check arr[4].x == 4
    check arr[8].x == 8

  when not defined(nimony):
    test "Access outside block count fails":
      var arr = newSoAFragArr(Position, 4)
      arr.blocks.setLen(1)
      arr.newBlockAt(0)

      expect AssertionDefect:
        discard arr[7]


#############################################
## ITERATION
#############################################

suite "Iteration":

  test "Iterator yields all elements in order":
    var arr = newSoAFragArr(Position, 2)
    arr.blocks.setLen(2)
    arr.newBlockAt(0)
    arr.newBlockAt(1)

    arr[0] = Position(x:1)
    arr[1] = Position(x:2)
    arr[2] = Position(x:3)
    arr[3] = Position(x:4)

    var xs: seq[int] = @[]
    for p in arr.iter:
      xs.add(p.x.int)

    check xs == @[1,2,3,4]

  test "Pairs iterator returns correct indices":
    var arr = newSoAFragArr(Position, 2)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[0] = Position(x:10)
    arr[1] = Position(x:20)

    var seen: seq[(int,int)] = @[]
    for (i,p) in arr.pairs:
      seen.add((i,p.x.int))

    check seen == @[(0,10),(1,20)]


#############################################
## DENSE UINT INDEXING
#############################################

suite "Dense uint indexing":

  test "uint index maps to correct block and offset":
    var arr = newSoAFragArr(Position, 4)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    let idx = (0'u shl BLK_SHIFT) or 2'u
    arr[idx] = Position(x:99)

    check arr[idx].x == 99


#############################################
## CHANGE TRACKING (P = true)
#############################################

suite "Change tracking":

  test "Value mask updated on write":
    var arr = newSoAFragArr(Position, 8, true)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[5] = Position(x:7)

    let blk = arr.blocks[0]
    let bit = (arr.changeFilter.dLayer.getL0(0) shr 5) and 1
    check bit == 1

  test "Multiple writes set multiple bits":
    var arr = newSoAFragArr(Position, 8, true)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[1] = Position(x:1)
    arr[6] = Position(x:2)

    let mask = arr.changeFilter.dLayer.getL0(0)
    check (mask and (1'u shl 1)) != 0
    check (mask and (1'u shl 6)) != 0


#############################################
## SPARSE ACTIVATION
#############################################

suite "Sparse activation":

  test "Activate sparse bit":
    var arr = newSoAFragArr(Position, 8)
    arr.activateSparseBit(3)

    let bid = 3 div (sizeof(uint)*8)
    let id  = arr.toSparse[bid] - 1

    check (arr.sparseMask.getL0(0) and (1'u shl 3)) != 0

  test "Deactivate sparse bit clears mask":
    var arr = newSoAFragArr(Position, 8)
    arr.activateSparseBit(2)
    arr.deactivateSparseBit(2)

    let bid = 2 div (sizeof(uint)*8)
    let id  = arr.toSparse[bid] - 1

    check arr.sparseMask.getL0(0) == 0'u


#############################################
## MULTI-COMPONENT SAFETY
#############################################

suite "Different component types do not interfere":

  test "Position and Velocity arrays are independent":
    var pos = newSoAFragArr(Position, 4)
    var vel = newSoAFragArr(Velocity, 4)

    pos.blocks.setLen(1)
    vel.blocks.setLen(1)
    pos.newBlockAt(0)
    vel.newBlockAt(0)

    pos[1] = Position(x:1)
    vel[1] = Velocity(dx:5)

    check pos[1].x == 1
    check vel[1].dx == 5


#############################################
## STRESS-LIKE SANITY
#############################################

suite "High volume sanity":

  test "Write many values across blocks":
    var arr = newSoAFragArr(Position, 16)
    arr.blocks.setLen(4)
    for i in 0..<4:
      arr.newBlockAt(i)

    for i in 0..<64:
      arr[i.uint] = Position(x:i.float32)

    for i in 0..<64:
      check arr[i.uint].x == i.float32

type Pos = object
  x, y: float32

func newPos(x, y: float32): Pos =
  Pos(x: x, y: y)

when defined(nimony):
  func setComponent[N: static int, P: static bool](blk: var SoAFragment[N, P, toSoATuple(Pos, N), Pos], i: uint, v: Pos) =
    blk.data.x[i] = v.x * 2
    blk.data.y[i] = v.y / 2

#############################################
## TESTS
#############################################

suite "P=true getter/setter semantics":

  test "Setter modifies stored data":
    var arr = newSoAFragArr(Pos, 8, true)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[3] = Pos(x:10, y:20)

    let blk = arr.blocks[0]

    check blk.data.x[3] == 20      # x * 2
    check blk.data.y[3] == 10      # y / 2

  test "Getter returns logical value via constructor":
    var arr = newSoAFragArr(Pos, 8, true)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[1] = Pos(x:4, y:8)

    let p = arr[1]

    # getter returns Pos constructed from stored data
    check p.x == 8
    check p.y == 4

  test "Multiple writes use setter every time":
    var arr = newSoAFragArr(Pos, 8, true)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[2] = Pos(x:1, y:2)
    arr[2] = Pos(x:3, y:6)

    let blk = arr.blocks[0]

    check blk.data.x[2] == 6
    check blk.data.y[2] == 3

  test "Change mask is updated when P=true":
    var arr = newSoAFragArr(Pos, 8, true)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[5] = Pos(x:1, y:1)

    let blk = arr.blocks[0]
    let bit = (arr.changeFilter.dLayer.getL0(0) shr 5) and 1

    check bit == 1

  test "Getter does not expose raw storage":
    var arr = newSoAFragArr(Pos, 8, true)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    # manually poison storage
    arr.blocks[0].data.x[0] = 100
    arr.blocks[0].data.y[0] = 50

    let p = arr[0]

    check p.x == 100
    check p.y == 50

    # now use setter
    arr[0] = Pos(x:10, y:20)
    let p2 = arr[0]

    check p2.x == 20
    check p2.y == 10


#############################################
## NEGATIVE SAFETY
#############################################

suite "P=true safety":

  when not defined(nimony):
    test "Out of bounds still fails":
      var arr = newSoAFragArr(Pos, 4, true)
      arr.blocks.setLen(1)
      arr.newBlockAt(0)

      expect AssertionDefect:
        discard arr[7]


#############################################
## LOW-LEVEL TYPE ERASURE AND BYTE MANIPULATION
#############################################

suite "Low-level type erasure operations":

  test "RawFragmentInterface can copy slots without knowing type":
    var arr = newSoAFragArr(Position, 8)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)

    arr[0] = Position(x: 100.0, y: 200.0, z: 300.0)
    let raw = arr.getRawInterface()

    # Copy slot 0 to slot 3 using low-level byte operations
    raw.layout.copySlotDenseDense(raw.getBlock(0), raw.getBlock(0), 3, 0)

    let p = arr[3]
    check p.x == 100.0
    check p.y == 200.0
    check p.z == 300.0

  test "Raw writeAosToDense and readAosFromDense":
    var arr = newSoAFragArr(Position, 8)
    arr.blocks.setLen(1)
    arr.newBlockAt(0)
    let raw = arr.getRawInterface()

    var src = Position(x: 42.0, y: 84.0, z: 126.0)
    raw.layout.writeAosToDense(raw.getBlock(0), 2, addr src)

    var dst: Position = Position()
    raw.layout.readAosFromDense(addr dst, raw.getBlock(0), 2)

    check dst.x == 42.0
    check dst.y == 84.0
    check dst.z == 126.0
    check arr[2].x == 42.0

  test "Raw overrideVals across packed IDs":
    var arr = newSoAFragArr(Position, DEFAULT_BLK_SIZE)
    arr.blocks.setLen(2)
    arr.newBlockAt(0)
    arr.newBlockAt(1)

    let idSrc = (0'u32 shl ID_SHIFT) or 1'u32
    let idDst = (1'u32 shl ID_SHIFT) or 5'u32

    arr[idSrc] = Position(x: 777.0, y: 888.0, z: 999.0)
    let raw = arr.getRawInterface()
    raw.overrideVals(idDst, idSrc)

    check arr[idDst].x == 777.0
    check arr[idDst].y == 888.0
    check arr[idDst].z == 999.0

  test "Raw overrideValsBatch moves slots without macros":
    var arr = newSoAFragArr(Position, DEFAULT_BLK_SIZE)
    arr.blocks.setLen(2)
    arr.newBlockAt(0)
    arr.newBlockAt(1)

    let e0 = (0'u32 shl ID_SHIFT) or 0'u32
    let e1 = (0'u32 shl ID_SHIFT) or 1'u32
    let s0 = (1'u32 shl ID_SHIFT) or 0'u32
    let s1 = (1'u32 shl ID_SHIFT) or 1'u32
    let a0 = (0'u32 shl ID_SHIFT) or 10'u32
    let a1 = (0'u32 shl ID_SHIFT) or 11'u32

    arr[e0] = Position(x: 10.0)
    arr[e1] = Position(x: 20.0)
    arr[s0] = Position(x: 100.0)
    arr[s1] = Position(x: 200.0)

    let raw = arr.getRawInterface()
    raw.overrideValsBatch(@[e0, e1], @[s0, s1], @[a0, a1])

    check arr[a0].x == 10.0
    check arr[a1].x == 20.0
    check arr[e0].x == 100.0
    check arr[e1].x == 200.0

