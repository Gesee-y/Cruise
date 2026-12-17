suite "Reactive operators":
  test "map transforms a tuple payload":
    var src = newNotifier[tuple[x: int, y: int]]()
    var (mapped, _, _) = map(src,
      proc(value: tuple[x: int, y: int]): int {.closure.} = value.x + value.y)

    var result = 0
    mapped.connect(proc(value: tuple[ret: int]) {.closure.} = result = value.ret)
    src.emit((x: 2, y: 3))
    check result == 5
    src.emit((x: 10, y: 1))
    check result == 11

  test "filter only forwards matching tuples":
    var src = newNotifier[tuple[x: int, y: int]]()
    var (filtered, _, _) = filter(src,
      proc(value: tuple[x: int, y: int]): bool {.closure.} = value.x > value.y)

    var count = 0
    filtered.connect(proc(value: tuple[x: int, y: int]) {.closure.} = inc count)
    src.emit((x: 5, y: 3))
    src.emit((x: 1, y: 9))
    src.emit((x: 8, y: 2))
    check count == 2

  test "fold accumulates tuple values":
    var src = newNotifier[tuple[x: int, y: int]]()
    var (folded, _, _) = fold(src, 0,
      proc(args: tuple[acc: int, value: tuple[x: int, y: int]]): int {.closure.} =
        args.acc + args.value.x)

    var finalAcc = 0
    folded.connect(proc(value: tuple[acc: int]) {.closure.} = finalAcc = value.acc)
    src.emit((x: 1, y: 2))
    src.emit((x: 2, y: 3))
    src.emit((x: 5, y: 4))
    check finalAcc == 8

  test "merge forwards the latest tuple values":
    var a = newNotifier[tuple[x: int]]()
    var b = newNotifier[tuple[x: int]]()
    a.enableValue()
    b.enableValue()
    var (merged, _, _, _, _) = merge(a, b)

    var results: seq[int] = @[]
    merged.connect(proc(value: tuple[a: tuple[x: int], b: tuple[x: int]]) {.closure.} =
      results.add(value.a.x + value.b.x))
    a.emit((x: 10))
    b.emit((x: 5))
    a.emit((x: 2))
    check results == @[10, 15, 7]

  test "zip applies its function to the latest tuple values":
    var a = newNotifier[tuple[x: int]]()
    var b = newNotifier[tuple[y: int]]()
    a.enableValue()
    b.enableValue()
    var (zipped, _, _, _, _) = zip(a, b,
      proc(args: tuple[a: tuple[x: int], b: tuple[y: int]]): int {.closure.} =
        args.a.x * args.b.y)

    var results: seq[int] = @[]
    zipped.connect(proc(value: tuple[ret: int]) {.closure.} = results.add(value.ret))
    a.emit((x: 2))
    b.emit((y: 4))
    a.emit((x: 3))
    b.emit((y: 10))
    check results == @[0, 8, 12, 30]
