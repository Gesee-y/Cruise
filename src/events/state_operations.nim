# ############################################################################################################################################### #
# ######################################################### STATE OPERATIONS #################################################################### #
# ############################################################################################################################################### #

proc delay*[T: HasDefault](n: var Notifier[T], dur:int, first:bool=false): CommandId {.discardable.} =
  ## Adds a delay to the notifier between each listener call.
  ## 
  ## Parameters:
  ## - `dur`: duration of the delay in milliseconds.
  ## - `first`: whether to apply a delay before the *first* listener call.
  ## 
  ## Example:
  ## ```nim
  ## var n = newNotifier[int, proc(x:int)]()
  ## n.delay(100)        # 100 ms delay between listeners
  ## n.delay(50, true)   # also delays the very first call
  ## ```
  let d = Delay(first, dur)
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} = notifier.state.delay = d)

proc setPriority*[T: HasDefault](n: var Notifier[T], v:bool=false): CommandId {.discardable.} =
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    if notifier.state.emission.kind == emSync:
      notifier.state.emission.priorities = v)

proc setConsume*[T: HasDefault](n: var Notifier[T], v:bool=false): CommandId {.discardable.} =
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} = notifier.state.emission.consumes = v)

proc hasDelay*[T: HasDefault](n:Notifier[T]):bool = 
  ## Returns true if the notifier has a delay between listener calls.
  ## 
  ## Example:
  ## 
  ## ```nim
  ## n.delay(100)
  ## assert n.hasDelay()
  ## ```
  return n.state.delay.kind == dDelay

proc hasDelayFirst*[T: HasDefault](n:Notifier[T]):bool = 
  ## Returns true if the notifier has a delay AND also delays before the first listener call.
  ## 
  ## Example:
  ## 
  ## ```nim
  ## n.delay(100, true)
  ## assert n.hasDelayFirst()
  ## ```
  return n.state.delay.kind == dDelay and n.state.delay.first

proc delayFirst*[T: HasDefault](n: var Notifier[T], first:bool=false): CommandId
    {.discardable, requires: n.state.delay.kind == dDelay.} =
  ## Sets whether the notifier should apply a delay before the first listener call.
  ## The notifier must already have a delay set.
  ## 
  ## Example:
  ## 
  ## ```nim
  ## n.delay(100)
  ## n.delayFirst(true)
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    if notifier.state.delay.kind == dDelay:
      var d = notifier.state.delay
      d.first = first
      notifier.state.delay = d)

proc noDelay*[T: HasDefault](n: var Notifier[T]): CommandId {.discardable.} =
  ## Removes any delay set between listener calls.
  ## 
  ## Example:
  ## ```nim
  ## n.noDelay()
  ## assert not n.hasDelay()
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} = notifier.state.delay = NoDelay())

proc syncNotif*[T: HasDefault](n: var Notifier[T], consumes:bool=false, priorities:bool=false): CommandId {.discardable.} =
  ## Sets the notifier to a synchronous dispatch mode.
  ## In this mode:
  ## - Listeners run sequentially.
  ## - Each listener must complete before the next starts.
  ## 
  ## Parameters:
  ## - `consumes`: whether the sync scheduler respects the listener consume flag.
  ## - `priorities`: whether to apply listener priority ordering.
  ## 
  ## Example:
  ## 
  ## ```nim
  ## n.syncNotif(consumes=true)
  ## assert n.isSyncNotif()
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    notifier.state.emission = SyncState(priorities, consumes))

proc isSyncNotif*[T: HasDefault](n:Notifier[T]):bool = 
  ## Returns true if the notifier dispatches events synchronously.
  return n.state.emission.kind == emSync

proc parallelNotif*[T: HasDefault](n: var Notifier[T], wait:bool=false): CommandId {.discardable.} =
  ## Sets the notifier to parallel dispatch mode.
  ## In this mode:
  ## - Each listener is executed in parallel.
  ## - If `wait` is true, the emitter waits for all listeners to finish.
  ## 
  ## Example:
  ## 
  ## ```nim
  ## n.parallelNotif(wait=true)
  ## assert n.isParallelNotif()
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    notifier.state.emission = ParallelState(wait, SingleTask()))

proc isParallelNotif*[T: HasDefault](n:Notifier[T]):bool = 
  ## Returns `true` if the notifier dispatches listeners in parallel.
  return n.state.emission.kind == emParallel

proc singleTask*[T: HasDefault](n: var Notifier[T]): CommandId
    {.discardable, requires: n.state.emission.kind == emParallel.} =
  ## Sets the notifier to single-task mode.
  ## The notifier must already be in **parallel mode**.
  ## 
  ## In this mode:
  ## - All listeners are executed inside one parallel task.
  ## 
  ## Example:
  ## 
  ## ```nim
  ## n.parallelNotif()
  ## n.singleTask()
  ## assert n.isSingleTask()
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    if notifier.state.emission.kind == emParallel:
      notifier.state.emission.mode = SingleTask())

proc isSingleTask*[T: HasDefault](n:Notifier[T]):bool = 
  ## Returns `true` if the notifier runs listeners as a single task.
  ## Note: synchronous mode is always considered "single task".
  if n.state.emission.kind == emSync: return true
  n.state.emission.mode.kind == tsSingle

proc multipleTask*[T: HasDefault](n: var Notifier[T]): CommandId
    {.discardable, requires: n.state.emission.kind == emParallel.} =
  ## Sets the notifier to multi-task mode.
  ## The notifier must already be in **parallel mode**.
  ## 
  ## In this mode:
  ## - Each listener is executed as its own parallel task.
  ## 
  ## Example:
  ## 
  ## ```nim
  ## n.parallelNotif()
  ## n.multipleTask()
  ## assert n.isMultiTask()
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    if notifier.state.emission.kind == emParallel:
      notifier.state.emission.mode = MultipleTask())

proc isMultiTask*[T: HasDefault](n:Notifier[T]):bool = 
  ## Returns `true` if the notifier dispatches each listener in its own parallel task.
  if n.state.emission.kind == emSync: return false
  n.state.emission.mode.kind == tsMulti

proc enableValue*[T: HasDefault](n: var Notifier[T], ignore_eqv=false): CommandId {.discardable.} =
  ## Enables value storage for the notifier.
  ## This means:
  ## - The latest emitted value is kept.
  ## - It can be accessed using n[0].
  ## 
  ## Parameters:
  ## - `ignore_eqv`: if true, emitting the same value still triggers listeners.
  ## 
  ## Example:
  ## ```nim
  ## n.enableValue()
  ## n.emit(10)
  ## assert n[0] == 10
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    notifier.state.mode = ValState[T](ignore_eqv))

proc hasValue*[T: HasDefault](n: Notifier[T]):bool =
  ## Returns `true` if the notifier can store the latest value.
  n.state.mode.kind == nValue

proc disableValue*[T: HasDefault](n: var Notifier[T]): CommandId {.discardable.} =
  ## Disables value storage for the notifier.
  ## After this:
  ## - The notifier no longer stores the latest value.
  ## - Accessing n[] is invalid.
  ## 
  ## Example:
  ## ```nim
  ## n.disableValue()
  ## assert not n.hasValue()
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    notifier.state.mode = EmitState[T]())

proc ignoreEqValue*[T: HasDefault and Equatable](n: var Notifier[T], ignore_eqv=true): CommandId
    {.discardable, requires: n.state.mode.kind == nValue.} =
  ## Sets whether the notifier should ignore or emit equal values.
  ## Only works when value mode is enabled.
  ## 
  ## Example:
  ## ```nim
  ## n.enableValue()
  ## n.ignoreEqValue(true)
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    if notifier.state.mode.kind == nValue:
      notifier.state.mode.ignore_eqvalue = ignore_eqv)

proc doesIgnoreEqValue*[T: HasDefault](n: Notifier[T]):bool =
  ## Returns whether the notifier ignores identical values.
  if n.state.mode.kind != nValue: return false
  return n.state.mode.ignore_eqvalue

proc execAll*[T: HasDefault](n: var Notifier[T]): CommandId {.discardable.} =
  ## Sets the notifier to execute all listeners for each emission.
  ## 
  ## Example:
  ## ```nim
  ## n.execAll()
  ## assert n.isExecAll()
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} = notifier.state.exec = ExecAll())

proc isExecAll*[T: HasDefault](n: Notifier[T]):bool =
  ## Returns `true` if the notifier executes all changes.
  n.state.exec.kind == exAll

proc execLatest*[T: HasDefault](n: var Notifier[T], count:int=1): CommandId {.discardable.} =
  ## Configures the notifier so that only the latest count changes are executed.
  ## 
  ## Example:
  ## ```nim
  ## n.execLatest(3)
  ## assert n.isExecLatest()
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    notifier.state.exec = ExecLatest(count))

proc isExecLatest*[T: HasDefault](n: Notifier[T]):bool =
  ## Returns true if the notifier executes only the latest changes.
  n.state.exec.kind == exLatest

proc execOldest*[T: HasDefault](n: var Notifier[T], count:int=1): CommandId {.discardable.} =
  ## Configures the notifier so that only the oldest count changes are executed.
  ## 
  ## Example:
  ## 
  ## ```nim
  ## n.execOldest(2)
  ## assert n.isExecOldest()
  ## ```
  n.enqueueCommand(proc(notifier: Notifier[T]) {.closure.} =
    notifier.state.exec = ExecOldest(count))

proc isExecOldest*[T: HasDefault](n: Notifier[T]):bool =
  ## Returns true if the notifier executes only the oldest changes.
  n.state.exec.kind == exOldest

proc getExecCount*[T: HasDefault](n: Notifier[T]):int =
  ## Returns the execution count associated with the current execution mode.
  ## Meaning:
  ## - `-1` if ExecAll is active.
  ## - Otherwise the number configured for latest/oldest.
  ## 
  ## Example:
  ## ```nim
  ## n.execLatest(5)
  ## assert n.getExecCount() == 5
  ## ```
  if n.state.exec.kind == exAll: return -1
  return n.state.exec.count
