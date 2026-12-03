when defined(nimony):
  import std/[syncio, assertions]
  import ../../src/ecs/[constants, checks]

  assert UINT_BITS == sizeof(uint) * 8
  assert ID_SHIFT == 32 - BLK_SHIFT
  assert ID_MASK == (1 shl ID_SHIFT) - 1
  assert DEFAULT_BLK_SIZE == UINT_BITS * UINT_BITS
  check(true, "valid test condition")
  echo "Shared ECS constants and checks: OK"
else:
  import std/unittest
  import ../../src/ecs/[constants, checks]

  suite "Shared ECS constants and checks":
    test "ID layout constants are internally consistent":
      check UINT_BITS == sizeof(uint) * 8
      check ID_SHIFT == 32 - BLK_SHIFT
      check ID_MASK == (1 shl ID_SHIFT) - 1
      check DEFAULT_BLK_SIZE == UINT_BITS * UINT_BITS

    test "debug check accepts a valid condition":
      check(true, "valid test condition")
