# ################################################################################################################################################# #
# #################################################################### VALUE OPERATIONS ########################################################### #
# ################################################################################################################################################# #

proc map*[T: HasDefault, R: HasDefault](src: Notifier[T], fn: proc(value: T): R {.closure.}): tuple[mapped: Notifier[tuple[ret: R]], callback: Observer[T], connectId: CommandId] =
  var mapped = newNotifier[tuple[ret: R]]()
  mapped.enableValue()
  let callback: Observer[T] = proc(value: T) {.closure.} =
    mapped.emit((ret: fn(value)))
  let connectId = src.connect(callback)
  (mapped, callback, connectId)

proc filter*[T: HasDefault and Equatable](src: Notifier[T], fn: proc(value: T): bool {.closure.}): tuple[filtered: Notifier[T], callback: Observer[T], connectId: CommandId] =
  var filtered = newNotifier[T]()
  filtered.enableValue()
  let callback: Observer[T] = proc(value: T) {.closure.} =
    if fn(value):
      filtered.emit(value)
  let connectId = src.connect(callback)
  (filtered, callback, connectId)

proc fold*[T: HasDefault, A: HasDefault](src: Notifier[T], initial: A,
    fn: proc(args: tuple[acc: A, value: T]): A {.closure.}): tuple[folded: Notifier[tuple[acc: A]], callback: Observer[T], connectId: CommandId] =
  var folded = newNotifier[tuple[acc: A]]()
  folded.enableValue()
  var acc = initial
  let callback: Observer[T] = proc(value: T) {.closure.} =
    acc = fn((acc: acc, value: value))
    folded.emit((acc: acc))
  let connectId = src.connect(callback)
  (folded, callback, connectId)

proc merge*[TA: HasDefault, TB: HasDefault](a: Notifier[TA], b: Notifier[TB]): tuple[merged: Notifier[tuple[a: TA, b: TB]], fromA: Observer[TA], fromB: Observer[TB], fromAId: CommandId, fromBId: CommandId]
    {.requires: a.hasValue and b.hasValue.} =
  var merged = newNotifier[tuple[a: TA, b: TB]]()
  merged.enableValue()
  let fromA: Observer[TA] = proc(value: TA) {.closure.} =
    merged.emit((a: a[0], b: b[0]))
  let fromB: Observer[TB] = proc(value: TB) {.closure.} =
    merged.emit((a: a[0], b: b[0]))
  let fromAId = a.connect(fromA)
  let fromBId = b.connect(fromB)
  (merged, fromA, fromB, fromAId, fromBId)

proc zip*[TA: HasDefault, TB: HasDefault, R: HasDefault](a: Notifier[TA], b: Notifier[TB],
    fn: proc(args: tuple[a: TA, b: TB]): R {.closure.}): tuple[zipped: Notifier[tuple[ret: R]], fromA: Observer[TA], fromB: Observer[TB], fromAId: CommandId, fromBId: CommandId]
    {.requires: a.hasValue and b.hasValue.} =
  var zipped = newNotifier[tuple[ret: R]]()
  zipped.enableValue()
  let fromA: Observer[TA] = proc(value: TA) {.closure.} =
    zipped.emit((ret: fn((a: a[0], b: b[0]))))
  let fromB: Observer[TB] = proc(value: TB) {.closure.} =
    zipped.emit((ret: fn((a: a[0], b: b[0]))))
  let fromAId = a.connect(fromA)
  let fromBId = b.connect(fromB)
  (zipped, fromA, fromB, fromAId, fromBId)
