import ./test_support
import ../../src/ecs/query_filter

suite "QueryFilter module":
  test "tracks dense and sparse membership independently":
    var filter = newQueryFilter(128)
    filter.dSet(7)
    filter.sSet(9)

    check filter.dGet(7)
    check not filter.dGet(9)
    check filter.sGet(9)
    check not filter.sGet(7)

  test "combines and clears filter bits":
    var left = newQueryFilter(128)
    var right = newQueryFilter(128)
    left.dSet(1)
    left.dSet(3)
    right.dSet(3)

    let common = left and right
    check common.dGet(3)
    check not common.dGet(1)
    left.dUnset(1)
    check not left.dGet(1)
