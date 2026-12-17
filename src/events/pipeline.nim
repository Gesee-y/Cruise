proc addcallback[T: HasDefault](n: Notifier[T], data: T) =
  n.state.pending.add(EmissionCallback[T](data: data, listeners: n.listeners))

proc delay_first(d: DelayMode) =
  if d.kind == dDelay and d.first:
    sleep(d.duration)

proc delay(d: DelayMode) =
  if d.kind == dDelay:
    sleep(d.duration)

proc validate[T: HasDefault and Equatable](n: Notifier[T], count, maxlen: int): bool =
  let mode = n.state.mode
  if mode.kind == nEmit or count == 0 or maxlen <= 1 or not mode.ignore_eqvalue:
    return true

  if mode.ignore_eqvalue:
    return not (n.buffer[count - 1].data == n.buffer[count].data)
  return true

proc setvalue[T: HasDefault](n: Notifier[T], data: T) =
  if n.state.mode.kind == nValue:
    n.state.mode.value = data

proc call_listener[T: HasDefault](listener: Listener[T], data: T, d: DelayMode) =
  listener.callback(data)
  delay(d)

proc nexec_all[T: HasDefault](n: Notifier[T]) =
  var i = 0
  while i < n.state.pending.len:
    n.buffer.add(n.state.pending[i])
    inc i
  n.state.pending.setLen(0)

proc nexec_latest[T: HasDefault](n: Notifier[T], count: int) =
  let pendingLen = n.state.pending.len
  if count <= 0 or pendingLen == 0:
    n.state.pending.setLen(0)
    return

  let first = max(0, pendingLen - count)
  for i in first..<pendingLen:
    n.buffer.add(n.state.pending[i])
  n.state.pending.setLen(0)

proc nexec_oldest[T: HasDefault](n: Notifier[T], count: int) =
  let pendingLen = n.state.pending.len
  if count <= 0 or pendingLen == 0:
    n.state.pending.setLen(0)
    return

  let selected = min(count, pendingLen)
  for i in 0..<selected:
    n.buffer.add(n.state.pending[i])
  if selected == pendingLen:
    n.state.pending.setLen(0)
  else:
    var remaining = newSeqOfCap[EmissionCallback[T]](pendingLen - selected)
    for i in selected..<pendingLen:
      remaining.add(n.state.pending[i])
    n.state.pending = remaining

proc filtering[T: HasDefault](n: Notifier[T], mode: ExecMode) =
  case mode.kind
  of exAll:
    nexec_all(n)
  of exLatest:
    nexec_latest(n, mode.count)
  of exOldest:
    nexec_oldest(n, mode.count)

proc emit_sync[T: HasDefault and Equatable](n: Notifier[T], em: EmissionState) =
  var count = 0
  let maxlen = n.buffer.len
  var i = 0
  while i < n.buffer.len:
    let emission = n.buffer[i]
    if not validate(n, count, maxlen):
      inc i
      continue
    inc count
    delay_first(n.state.delay)
    setvalue(n, emission.data)
    if em.kind == emParallel and em.mode.kind == tsMulti:
      let listeners = emission.listeners
      let data = emission.data
      for listenerIndex in `||<`(0, listeners.len, chunkSize = 1):
        listeners[listenerIndex].callback(data)
    else:
      for listener in emission.listeners:
        call_listener(listener, emission.data, n.state.delay)
    inc i

proc emission[T: HasDefault and Equatable](n: Notifier[T], em: EmissionState, ts: TaskMode) =
  # parfor is a structured fork/join, so callbacks finish before this command
  # completes even when the legacy `wait` flag is false.
  var current = em
  current.mode = ts
  emit_sync(n, current)

proc insertSorted[T: HasDefault](listeners: var seq[Listener[T]], listener: Listener[T]) =
  listeners.add(listener)
  var index = listeners.len - 1
  while index > 0 and listeners[index - 1].priority < listener.priority:
    listeners[index] = listeners[index - 1]
    dec index
  listeners[index] = listener

proc execute_pipeline[T: HasDefault and Equatable](n: Notifier[T]) =
  while n.state.pending.len > 0:
    n.buffer.setLen(0)
    let execMode = n.state.exec
    filtering(n, execMode)
    let emissionMode = n.state.emission
    emission(n, emissionMode, emissionMode.mode)

  if n.state.emission.consumes:
    var i = n.listeners.len - 1
    while i >= 0:
      if n.listeners[i].consume:
        let last = n.listeners.len - 1
        if i != last:
          n.listeners[i] = n.listeners[last]
        discard n.listeners.pop()
      dec i

