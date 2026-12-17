# Event system for Cruise
# This implements a stateful event system. You can change the state of the events to make them behave differently 
## Cruise Events is an event system built for game development. Inspired by godot signal, it offers an ergonomic and highly flexible event pipeline.
import std/[locks, os, sequtils, assertions, parfor]

{.feature: "staticContracts".}

type
  CommandId* = uint64

  TaskVar = enum
    ## Determine how a group of callbacks should be called in a multithreaded context.
    ## By default, `tsSingle` is used.
    ## - `tsSingle` -> Callback are executed one after the other in a single task
    ## - `tsMulti` -> A task is created for each callback and they all run in parallel
    tsSingle, tsMulti

  EmissionVar = enum
    ## Determine how the callback are called. `emSync` is used by default.
    ## - `emSync` -> Synchronous calls
    ## - `emParallel` -> Asynchronous calls
    emSync, emParallel

  NotifVar = enum
    ## Determine whether the `Notifier` should keep track of the latest emitted value or not.
    ## By default `nEmit` is used.
    ## - `nValue` -> Keep the latest emitted value
    ## - `nEmit` -> Ignore it
    nValue, nEmit

  ExecVar = enum
    ## Determine which callbacks should be called. By default `exAll` is used.
    ## - `exAll`: All the callbacks are executed
    ## - `exOldest`: Only the oldest callbacks are called, and the others are ignored until they finish
    ## - `exLatest`: Only the latest callbacks are called, and the others are ignored until they finish.
    ## > **Note**:
    ## > `exOldest` and `exLatest` are mostly useful in multithreaded context when you don't want to be flooded by useless callbacks 
    exAll, exOldest, exLatest

  DelayVar = enum
    ## Whether there is a delay between emissions or not.
    ## Self explanatory.
    ## `dNone` is used by default.
    dNone, dDelay

  EmissionState = object
    ## Encapsultate how the Notifier can be executed
    ## They define how it should emit signals (synchronously, asynchronously, etc).
    ## They are basically his current state for emission.
    mode:TaskMode
    consumes:bool
    kind: EmissionVar
    priorities:bool
    wait:bool
  
  NotifierState[T: HasDefault] = ref object
    ## The notifier State, it contains all the necessary information about the state of the notifier.
    ## Influenced by NotifVar.
    kind: NotifVar
    value:T
    ignore_eqvalue:bool

  TaskMode = object
    ## TaskMode define how the emission should be done for the asynchronous state.
    kind:TaskVar

  DelayMode = object
    ## Define if there should be a delay between emissions.
    ## if yes, allows you to configure it (if the first emission should be delayed, the duration, etc)
    kind:DelayVar
    first:bool
    duration:int

  ExecMode = object
    ## Represent the ways in which Listeners are filtered.
    kind:ExecVar
    count:int
        
  StateMismatch* = object
    ##Exception thrown when a function is called on Notifier with the wrong state.

  Observer*[T] = proc(val: T) {.closure.}

  Listener*[T] = ref object
    ## Concrete Listeners impl.
    ## Where `T` is the callback type
    ## `Consume` is the whether the callback should be remoed after its execution
    ## `priority` define if it will be executed before the other.
    callback: Observer[T]
    consume:bool
    priority:int
    stop:bool

  EmissionCallback[T] = object
    ## Concrete instance of an emission of a notifier. Useful for filtering.
    ## Listener instance for this emission is copied (necessary for it to be a snapshot of the current state of the notifier)
    listeners:seq[Listener[T]]
    data:T

  NotifierCommand[T: HasDefault] = object
    ## A queued instruction. Commands are detached before they are run so an
    ## instruction can enqueue more work without mutating the active command.
    id: CommandId
    action: proc(n: Notifier[T]) {.closure.}

  StateData[T: HasDefault] = ref object
    ## Keep all the necessary information about the state of a Notifier
    emission:EmissionState
    mode:NotifierState[T]
    exec:ExecMode
    delay:DelayMode
    pending:seq[EmissionCallback[T]]
    check:bool

  Notifier*[T: HasDefault] = ref object
    ## Concrete Notifier object, used for the observer pattern.
    ## It uses a state machine to allow users to modify its behavior at runtime.
    cond:Cond
    lck:Lock
    commandLock:Lock
    commandCond:Cond
    commands:seq[NotifierCommand[T]]
    commandHead:int
    commandRunning:bool
    nextCommandId:CommandId
    completedCommandId:CommandId
    listeners*:seq[Listener[T]]
    buffer:seq[EmissionCallback[T]]
    state*:StateData[T]

  CRSubject*[T] = ref object
    ## Lightweight implementation of the Notifiers
    ## Less overhead, less powers
    value*: T
    observers: seq[Observer[T]]

# ############################################################## ACCESSORS ###############################################################

proc newCRSubject*[T](value: T): CRSubject[T] =
  ## Create a new lightweight subject with value type `T` (the type the new notifier will accept, better enter a value)
  CRSubject[T](value: value, observers: @[])

proc callback*[T](l:Listener[T]): Observer[T] = 
  ## Return the callback of a lister
  l.callback

template getstate*[T: HasDefault](n:Notifier[T]): untyped = 
  ## Return the state of a notifier
  return n.state

# ############################################################ CONSTRUCTORS ##############################################################

# All the names are self-explanatory

proc ExecAll():ExecMode =
  return ExecMode(kind:exAll)

proc ExecLatest(count:int):ExecMode =
  return ExecMode(kind:exLatest,count:count)

proc ExecOldest(count:int):ExecMode =
  return ExecMode(kind:exOldest, count:count)

proc SingleTask():TaskMode =
  return TaskMode(kind:tsSingle)

proc MultipleTask():TaskMode =
  return TaskMode(kind:tsMulti)

proc NoDelay():DelayMode =
  return DelayMode(kind: dNone)

proc Delay(first:bool, dur:int): DelayMode =
  return DelayMode(kind: dDelay, first:first, duration:dur)

proc SyncState(priorities=false, consumes:bool=false): EmissionState =
  return EmissionState(mode: SingleTask(), kind: emSync, priorities: priorities, consumes: consumes)

proc ParallelState(w:bool, mode:TaskMode=SingleTask(), consumes:bool=false): EmissionState =
  return EmissionState(mode: mode, kind: emParallel, wait: w, consumes: consumes)

proc noopCommand[T: HasDefault](n: Notifier[T]) {.closure.} = discard

func default*[T: HasDefault](Command: typedesc[NotifierCommand[T]]): NotifierCommand[T] =
  NotifierCommand[T](action: noopCommand[T])

proc ValState[T: HasDefault](ignore_eqvalue:bool): NotifierState[T] =
  return NotifierState[T](kind: nValue, value: default(T), ignore_eqvalue: ignore_eqvalue)

proc EmitState[T: HasDefault](): NotifierState[T] =
  return NotifierState[T](kind: nEmit, value: default(T), ignore_eqvalue: false)

proc newStateData[T: HasDefault](): StateData[T] = 
  return StateData[T](emission: SyncState(), 
    mode: EmitState[T](), 
    exec: ExecAll(), delay: NoDelay(), pending: @[], check:false)

proc newNotifier*[T: HasDefault](): Notifier[T] =
  ## Build a new notifier
  ## `T` is a tuple of the data the notifier accept.
  var cond = Cond()
  var lck = Lock()

  lck.initLock()
  cond.initCond()
  var commandLock = Lock()
  var commandCond = Cond()
  commandLock.initLock()
  commandCond.initCond()
  
  return Notifier[T](cond:cond, lck:lck, commandLock:commandLock, commandCond:commandCond,
    commands: @[], commandHead: 0, commandRunning: false,
    nextCommandId: 0, completedCommandId: 0,
    listeners:newSeq[Listener[T]](), buffer:newSeq[EmissionCallback[T]](), state:newStateData[T]())

proc drainCommands[T: HasDefault](n: Notifier[T]) =
  while true:
    n.commandLock.acquire()
    if n.commandHead >= n.commands.len:
      n.commands.setLen(0)
      n.commandHead = 0
      n.commandRunning = false
      n.commandLock.release()
      return

    let command = n.commands[n.commandHead]
    inc n.commandHead
    n.commandLock.release()

    var succeeded = false
    try:
      command.action(n)
      succeeded = true
    finally:
      n.commandLock.acquire()
      n.completedCommandId = command.id
      if not succeeded:
        n.commandRunning = false
      n.commandCond.broadcast()
      n.commandLock.release()

proc enqueueCommand[T: HasDefault](n: Notifier[T], action: proc(n: Notifier[T]) {.closure.}): CommandId =
  n.commandLock.acquire()
  inc n.nextCommandId
  let id = n.nextCommandId
  let command = NotifierCommand[T](id: id, action: action)
  n.commands.add(command)

  var shouldDrain = false
  if not n.commandRunning:
    n.commandRunning = true
    shouldDrain = true
  n.commandLock.release()

  if shouldDrain:
    drainCommands(n)
  id

proc sync*[T: HasDefault](n: Notifier[T], id: CommandId) =
  ## Wait until the command identified by `id` has completed.
  ## Commands are completed in queue order, so completion of `id` also means
  ## every earlier command has completed.
  n.commandLock.acquire()
  while n.completedCommandId < id:
    if not n.commandRunning:
      n.commandRunning = true
      n.commandLock.release()
      drainCommands(n)
      n.commandLock.acquire()
    else:
      n.commandCond.wait(n.commandLock)
  n.commandLock.release()

include "pipeline.nim"
include "operations.nim"
include "state_operations.nim"
include "val_operations.nim"
