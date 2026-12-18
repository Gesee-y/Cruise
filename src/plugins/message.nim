# ######################################################################################################################################################## #
# ################################################################# EDA MESSAGE PASSING ################################################################## #
# ######################################################################################################################################################## #

type
  CMData*[T] = ref object
    ## Contains the all the messages for a given type `T` and their timestamp
    data: seq[T]
    timestamps: seq[int]
    lock: RWLock

  # Internal structure for a type erased thread-safe message handle
  CMessage = object
    data: pointer
    clear: proc(p: pointer)
    free: proc(p: pointer)

  CEventBus* = object
    lock: Lock
    messages: Table[string, CMessage]

proc newMessage[T](): CMessage =
  let data: CMData[T]
  new(data)
  GC_ref(data)
  data.lock.init()
  result.data = cast[pointer](data)
  result.clear =
    proc(p: pointer) =
      var d = cast[CMData[T]](p)
      d.lock.withWriteLock:
        d.data = @[]
        d.timestamps = @[]
  result.free =
    proc(p: pointer) =
      var d = cast[CMData[T]](p)
      GC_unref(d)

proc newCEventBus*(): CEventBus =
  result = CEventBus()
  result.messages = initTable[string, CMessage]()

proc addMessage*[T](bus: var CEventBus, obj: T) =
  let key = $T
  if key notin bus.messages:
    bus.messages[key] = newMessage[T]()
  let msg = bus.messages[key]
  let data = cast[CMData[T]](msg.data)
  data.lock.withWriteLock:
    data.data.add(obj)
    data.timestamps.add(getMonoTime().ticks)

proc getMessage*[T](bus: var CEventBus, obj: T): Option[CMData[T]] =
  if $T notin bus.messages:
    return none[CMData[T]]()

  var msg = bus.messages[$T]
  var d = cast[CMData[`T`]](msg.data)
  d.lock.withReadLock:
    var d = cast[CMData[T]](msg.data)
    if d.data.len <= 0:
      return none[CMData[T]]()

    return some(d)

proc clearMessage*(bus: var CEventBus) =
  for k, msg in bus.messages.mpairs:
    msg.clear(msg.data)

proc `[]`*[T](c: CMData[T], i: int): T = c.data[i]
proc timestamp*[T](c: CMData[T], i: int): int = c.timestamps[i]

iterator items*[T](c: CMData[T]): T =
  {.cast(noSideEffect).}:
    c.lock.withReadLock:
      for data in c.data:
        yield data

proc destroy*(bus: var CEventBus) =
  for k, msg in bus.messages.mpairs:
    msg.free(msg.data)

proc `destroy=`(bus: var CEventBus) =
  bus.destroy()
