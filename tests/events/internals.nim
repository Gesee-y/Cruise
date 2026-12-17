test "notifier accepts tuple payloads and tuple callbacks":
  var notifier = newNotifier[tuple[x: int, y: int]]()
  var received = (x: 0, y: 0)
  let listener: Observer[tuple[x: int, y: int]] = proc(value: tuple[x: int, y: int]) {.closure.} =
    received = value

  notifier.connect(listener)
  notifier.emit((x: 3, y: 5))

  check received == (x: 3, y: 5)
