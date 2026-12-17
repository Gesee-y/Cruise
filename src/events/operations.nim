# ############################################################################################################################################### #
# ################################################################ HANDLING OPERATIONS ########################################################## #
# ############################################################################################################################################### #

proc connect*[T: HasDefault](n:Notifier[T], callback: Observer[T], consume:bool=false, priority:int=0): CommandId {.discardable.} =
  ## Connect a callback to the notifier.
  ## When the notifier emits data, all connected callbacks will be invoked with that data.
  ##
  ## Parameters:
  ##   - `n`: The notifier to connect to
  ##   - `callback`: The callback function to be invoked when data is emitted
  ##   - `consume`: If true, the callback consumes the data (default: true)
  ##   - `priority`: Execution priority, higher values execute first (default: 0)
  ##
  ## Example:
  ## ```nim
  ## notifier notif(x:int)
  ##
  ## proc myCallback(value: int) =
  ##   echo "Received: ", value
  ##
  ## notif.connect(myCallback)
  ## notif.emit(42)  # Will call myCallback(42)
  ## ```
  let l = Listener[T](callback:callback, consume:consume, priority:priority, stop:false)
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    let mode = notifier.state.emission
    if mode.kind == emSync:
      if mode.priorities:
        notifier.listeners.insertSorted(l)
        return
    notifier.listeners.add(l))

proc disconnect*[T: HasDefault](n:Notifier[T], callback: Observer[T]): CommandId {.discardable.} =
  ## Disconnect a callback from the notifier.
  ## After disconnection, the callback will no longer be invoked when the notifier emits data.
  ##
  ## Parameters:
  ##   - `n`: The notifier to disconnect from
  ##   - `callback`: The callback function to remove
  ##
  ## Example:
  ## ```nim
  ## notifier notif(x:int)
  ##
  ## proc myCallback(value: int) =
  ##   echo "Received: ", value
  ##
  ## notif.connect(myCallback)
  ## notif.emit(10)  # Calls myCallback
  ##
  ## notif.disconnect(myCallback)
  ## notif.emit(20)  # myCallback is NOT called
  ## ```

  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    var i = 0
    while i < notifier.listeners.len:
      if notifier.listeners[i].callback == callback:
        let last = notifier.listeners.len - 1
        if i != last:
          notifier.listeners[i] = notifier.listeners[last]
        discard notifier.listeners.pop()
        return
      inc i)

proc open*[T: HasDefault](n:Notifier[T]): CommandId {.discardable.} =
  ## Initialize and open the notifier for operation.
  ## This initializes internal locks, conditions, and streams necessary for the notifier to function.
  ## Must be called before using the notifier.
  ##
  ## Parameters:
  ##   - `n`: The notifier to open
  ##
  ## Example:
  ## ```nim
  ## notifier notif(x: int)
  ## notif.open()  # Initialize the notifier
  ##
  ## # Now ready to connect callbacks and emit data
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} = notifier.state.pending.setLen(0))

proc close*[T: HasDefault](n:Notifier[T]): CommandId {.discardable.} =
  ## Close the notifier and release its resources.
  ## This deinitializes locks, conditions, and streams. Should be called when done using the notifier.
  ##
  ## Parameters:
  ##   - `n`: The notifier to close
  ##
  ## Example:
  ## ```nim
  ## notifier notif(x: int)
  ## notif.open()
  ##
  ## # ... use the notifier ...
  ##
  ## notif.close()  # Clean up resources
  ## ```

  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    notifier.lck.deinitLock()
    notifier.cond.deinitCond())

proc reset*[T: HasDefault](n:Notifier[T]): CommandId {.discardable.} =
  ## Reset the notifier to its initial state.
  ## This reopens the notifier and clears all connected listeners.
  ##
  ## Parameters:
  ##   - `n`: The notifier to reset
  ##
  ## Example:
  ## ```nim
  ## notifier notif(x: int)
  ## notif.open()
  ## notif.connect(someCallback)
  ## notif.reset()  # Reopens and removes all callbacks
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    while notifier.listeners.len > 0:
      discard notifier.listeners.pop()
    notifier.state.pending.setLen(0)
    notifier.buffer.setLen(0))

proc wait*[T: HasDefault](n:Notifier[T]) =
  ## Wait for the notifier to signal a condition.
  ## Blocks the current thread until the notifier's condition variable is signaled.
  ##
  ## Parameters:
  ##   - `n`: The notifier to wait on
  ##
  ## Example:
  ## ```nim
  ## notifier notif(x: int)
  ## notif.open()
  ##
  ## # In some thread:
  ## notif.wait()  # Blocks until signal
  ##
  ## # In another thread:
  ## notif.emit(42)  # Signals the waiting thread
  ## ```
  n.cond.wait(n.lck)

proc emit*[T: HasDefault and Equatable](n:var Notifier[T], args:T): CommandId {.discardable.} =
  ## Emit data through the notifier to all connected callbacks.
  ## This triggers all connected callbacks with the provided data. The execution is thread-safe
  ## and uses a lock to ensure consistency.
  ##
  ## Parameters:
  ##   - `n`: The notifier to emit from
  ##   - `args`: The data to emit to all callbacks
  ##
  ## Example:
  ## ```nim
  ## notifier notif(x: int)
  ## notif.open()
  ##
  ## proc printValue(x: int) =
  ##   echo "Value: ", x
  ##
  ## notif.connect(printValue)
  ## notif.emit(100)  # Prints "Value: 100"
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    notifier.cond.broadcast()
    addcallback(notifier, args)
    execute_pipeline(notifier))

proc emitDefer*[T: HasDefault](n:var Notifier[T], args:T): CommandId {.discardable.} =
  ## Deferred version of emit.
  ## This will just register the emission as to be executed but won't do it right away.
  ## Only the next call to emit will execute the emission
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    addcallback(notifier, args)
    notifier.cond.signal())

proc flush*[T: HasDefault and Equatable](n:var Notifier[T]): CommandId {.discardable.} =
  ## Execute the pipeline if there are any remaining events. Useful if you have deferred some events.
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} = execute_pipeline(notifier))

proc `[]`*[T: HasDefault](n:Notifier[T], i:int=0):T
    {.requires: n.state.mode.kind == nValue.} =
  ## For a notifier in the Value mode, allows you to get the latest emitted value
  let mode = n.state.mode
  return mode.value

proc `[]=`*[T: HasDefault and Equatable](n:var Notifier[T],i:int, args:T): CommandId
    {.discardable, requires: n.state.mode.kind == nValue.} =
  ## Let you set the value of a notifier in value mode, and emit that value.
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    let mode = notifier.state.mode
    if mode.kind != nValue:
      return
    if mode.ignore_eqvalue and mode.value == args:
      return
    notifier.cond.broadcast()
    addcallback(notifier, args)
    execute_pipeline(notifier))

# Self explanatory
proc connect*[T](s: CRSubject[T], f: Observer[T]) =
  s.observers.add(f)

proc disconnect*[T](s: CRSubject[T], f: Observer[T]) =
  s.observers.keepIf(proc(x: Observer[T]): bool = x != f)

proc notify*[T](s: CRSubject[T]) =
  for obs in s.observers:
    obs(s.value)

proc `[]`*[T](s: CRSubject[T]): T =
  s.value

proc `[]=`*[T](s: CRSubject[T], v: T) =
  s.value = v
