func `==`(a, b: tuple[x: int]): bool = a.x == b.x

suite "Notifier core operations":
  test "connect and emit pass the tuple to listeners":
    var received = 0
    var n = newNotifier[tuple[x: int]]()
    let callback: Observer[tuple[x: int]] = proc(value: tuple[x: int]) {.closure.} =
      received = value.x

    let connected = n.connect(callback)
    let emitted = n.emit((x: 42))
    n.sync(emitted)
    check emitted > connected
    check received == 42

  test "disconnect removes the listener":
    var received = 0
    var n = newNotifier[tuple[x: int]]()
    let callback: Observer[tuple[x: int]] = proc(value: tuple[x: int]) {.closure.} =
      received = value.x

    n.connect(callback)
    n.disconnect(callback)
    n.emit((x: 99))
    check received == 0

  test "value assignment emits and stores the tuple":
    var received = 0
    var n = newNotifier[tuple[x: int]]()
    n.enableValue()
    n.connect(proc(value: tuple[x: int]) {.closure.} = received = value.x)

    n[0] = (x: 10)

    check received == 10
    check n[0].x == 10

  test "value mode can ignore identical tuples":
    var count = 0
    var n = newNotifier[tuple[x: int]]()
    n.enableValue()
    n.ignoreEqValue(true)
    n.connect(proc(value: tuple[x: int]) {.closure.} = inc count)

    n[0] = (x: 5)
    n[0] = (x: 5)
    n[0] = (x: 5)

    check count == 1

  test "reset removes listeners and pending values":
    var received = 0
    var n = newNotifier[tuple[x: int]]()
    n.connect(proc(value: tuple[x: int]) {.closure.} = received = value.x)
    n.emit((x: 3))
    check received == 3
    check n.listeners.len == 1

    n.reset()
    check n.listeners.len == 0
    n.emit((x: 7))
    check received == 3

  test "open and close are safe":
    var n = newNotifier[tuple[x: int]]()
    n.open()
    n.close()

  test "deferred emissions run on flush":
    var received = 0
    var n = newNotifier[tuple[x: int]]()
    n.connect(proc(value: tuple[x: int]) {.closure.} = received = value.x)
    n.emitDefer((x: 1))
    check received == 0
    n.flush()
    check received == 1

  test "priority order is descending":
    var order: seq[int] = @[]
    var n = newNotifier[tuple[x: int]]()
    n.setPriority(true)
    n.connect(proc(value: tuple[x: int]) {.closure.} = order.add(2), priority = 0)
    n.connect(proc(value: tuple[x: int]) {.closure.} = order.add(1), priority = 10)

    n.emit((x: 7))
    check order == @[1, 2]

  test "commands queued during dispatch run after the current event":
    var n = newNotifier[tuple[x: int]]()
    var firstCalls = 0
    var lateCalls = 0
    var lateConnection: CommandId = 0
    let lateListener: Observer[tuple[x: int]] = proc(value: tuple[x: int]) {.closure.} =
      inc lateCalls
    let firstListener: Observer[tuple[x: int]] = proc(value: tuple[x: int]) {.closure.} =
      inc firstCalls
      if value.x == 1:
        lateConnection = n.connect(lateListener)
        n.emit((x: 2))

    n.connect(firstListener)
    n.emit((x: 1))
    n.sync(lateConnection)

    check firstCalls == 2
    check lateCalls == 1

  test "multipleTask runs all listeners before its command sync point":
    var n = newNotifier[tuple[x: int]]()
    var calls = 0'i64
    n.parallelNotif()
    n.multipleTask()
    for i in 0..<16:
      n.connect(proc(value: tuple[x: int]) {.closure.} =
        discard atomicFetchAdd(calls, 1'i64))

    let emitted = n.emit((x: 1))
    n.sync(emitted)
    check calls == 16'i64
