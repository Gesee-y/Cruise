# The Observer Pattern Was Built for One Thread: Why Your Callbacks Aren't Safe

The observer pattern is one of the most popular design patterns in the world. Anyone who has encountered Javascript events knows what they are.
Listed amongs the mighty patterns of the GoF book *Design patterns: Elements of Reusable Object-Oriented Software*, his purpose is to part of a program to react to changes without having to poll everytime to know if anything happened.

## Overview

Conceptually, the pattern looks like this:

We have an **Observer** object which, as its name suggests, *observes* a **Subject** object. When the subject decides to emit a notification, the observers receive it and react accordingly.

This is the same as when you subscribe to a newsletter, you, whethever you like it or not, observe the newsletter and each time they notify you something, you act accordingly (maybe by reading it or ignoring it).

In code, we end up with something like this:

```nim
type
  Observer = proc()

  Subject = object
    observers: seq[Observer]

proc subscribe(s: var Subject, o: Observer) =
  s.observers.add(o)

proc notify(s: Subject) =
  for observer in s.observers:
    observer()
```

Looking at this the pattern seems simple and with multiple benefits, you can add observers to the subject without tight coupling between them, easily add behaviors and more.

So on paper this looks perfect, right ?

## The observer pattern is still coupling

The purpose of the pattern is to decouple the core logic (the subject) from the behaviors that depend on it (the observers). But it still misses something. Let's look at a simple example.

Assume you have some simple command app like this:

```nim
type
  CommandService = object
    commands: int
```

Now you want that each time the user do a given action, a commands should be added (incrementing the internal `commands` field).
So you would have something like

```nim
var cmdService = CommandService()
var onAction = Subject()
onAction.subscribe(proc() = inc cmdService.commands)
```

Wait wait wait, did you just saw what happened ?
We added an observer to our subject and that observer is a simple function that keeps a  **closure** to our command services.

This may seem innocent, as that's how most people uses observer but this introduces coupling to the command services.
Every observer that read or write on that service are now bounded by that closure, if that object happens to diseappear, then it would be a cascading failure (but GCed language already save us from such case.)

But it may just be my implementation, reactive libs aren't that naive and let you pass arguments to the observer.
So we have this instead:

```nim
var onAction = Subject[CommandService]()
onAction.subscribe(proc(cmd: var CommandService) = inc cmd.commands)
```

This may look like the solution, but it is arguably worse, because it defeats the whole purpose of the pattern, **decoupling**:

- We coupled the Subject to the Observer through `CommandService`. Now both must know about it for everything to work.
- In languages that distinguish immutable and mutable references (like Rust or Nim), this may not even compile: our proc asks for a mutable reference, while the subject only accepts observers that ask for immutable ones.
- It couples every observer to the subject's callback signature.

So the closure version clearly wins this round and, by deduction, this pattern encourage the use of closure for observers, and that is the problem in multithreaded context.

## Thread safety

We can define thread safety at three levels for this pattern:

- **Intra thread safety**: ensuring the internal operations of the Subject are thread safe (adding an observer, removing one, notifying, and so on). This is the part most discussed when implementing the pattern, and where most implementations stop.
- **Inter thread safety**: safety between multiple notifications of the same subject. If thread A and thread B both emit at the same time, the callbacks may run concurrently and corrupt data.
- **Extra thread safety**: ensuring the observers cannot be the source of data races with the rest of the application. This is the hardest to guarantee, because the implementer of the Subject cannot make any assumptions about what the observers do internally.

### Level 1: Intra thread safety is the easy part

Making the subject's own bookkeeping safe is a solved problem. Protect the observer list with a lock, or use a copy-on-write list, and you are done:

```nim
import locks

type
  Observer = proc() {.gcsafe.}

  Subject = object
    lock: Lock
    observers: seq[Observer]

proc subscribe(s: var Subject, o: Observer) =
  withLock s.lock:
    s.observers.add(o)
```

If the observers list were the only shared state, we could stop here. Unfortunately, it never is.

### Level 2: Inter thread safety

Most implementations rely on two core assumptions:

- Observer execution is sequential: they run one after the other. (Otherwise the pattern would already be extremely thread unsafe.)
- One Subject cannot notify twice at the same time.

The first assumption holds and helps with inter thread safety. The second does not. Two threads can easily notify the same subject at the same moment, and the same observers then run concurrently, with no guarantee that they were written to tolerate it.

The obvious fix is to hold the lock while notifying:

```nim
proc notify(s: var Subject) =
  withLock s.lock:
    for observer in s.observers:
      observer()
```

This serializes notifications, but it introduces new problems. If an observer subscribes or unsubscribes during a notification (a very common thing to do), it tries to take a lock that is already held, and you get a deadlock. If an observer is slow, every thread that wants to notify is blocked behind it. And if an observer takes some other lock while we hold ours, we have just built a lock-ordering problem that nobody can see from either side. 

But it's far from unsolvable. You can just use a `ReentranLock` which is a lock that doesn't deadlock when used multiple time on the same thread. 

```nim
proc notify(s: var Subject) =
  withLock s.lock: # s.lock is now a ReentrantLock
    # We hold the lock, so observers run on this thread only.
    # If one of them tries to take the lock again, it gets it for free.
    for observer in s.observers:
      observer()
```

This works but makes the assumption we runs observers sequentially. Some may want to run the observers on multiple threads instead of one, and that would cause the deadlock we talked earlier. And as if it wasn't enough if an `Observer` add a callback during it's execution, it would corrupt the iteration.
But through a thread-safe queue like a `Channel` it's possible to make every action on the `Subject` a command instead of an immediate action so when a subject fails to get the lock of see it's occupied, it just leaves a message in the subject and continue:

```nim
import std/[locks, atomics]

type
  SubjectAction = enum
    AddObserver
    RemoveObserver
    RunObservers

  SubjectCommand = object
    ticket: int # unique id of this command
    case action: SubjectAction
    of AddObserver, RemoveObserver:
      observer: Observer
    of RunObservers: discard

  Subject = object
    observers: seq[Observer]
    lock: Lock
    queue: Channel[SubjectCommand]
    nextTicket: Atomic[int]

proc notify(s: var Subject): int =
  result = s.nextTicket.fetchAdd(1) # strictly unique, even across threads
  s.queue.send(SubjectCommand(ticket: result, action: RunObservers))
  while s.queue.peek() > 0:
    if not s.lock.tryAcquire():
      return        # another thread holds the lock and will run our command
      # We could also wait on a condition variable (`Cond`) until our ticket has run
    s.flushQueue()  # executes commands until the queue is empty
    s.lock.release()
    # loop again: a command may have been queued after the last check but before the release
```

The `ticket` is optional. Since notify may now return before its callbacks have actually run, it returns the ticket of its command, so that a caller who needs it can wait until that specific command has been executed (for example through a small helper built on a condition variable). The atomic counter guarantees that every ticket is unique.
This solves the inter-thread safety for almost every use cases.

### Level 3: Extra thread safety

Now is the real problem. Imagine a UI thread that displays the command count, and a worker thread that emits `onAction` when it processes a job:

```nim
# Worker thread
onAction.notify()       # runs our observer: inc cmdService.commands

# UI thread, at the same time
echo cmdService.commands  # reads the same field
```

The subject is perfectly implemented. Its list is protected, its notifications are serialized. And yet we have a data race, because the observer, running on the worker thread, writes to `cmdService`, which the UI thread reads without any synchronization.

The subject cannot fix this. It does not know that `cmdService` exists, it does not know who else touches it, and it cannot know. The closure hid the dependency from the subject, and that is exactly what made the pattern attractive in the first place. The decoupling that makes observers convenient is the same decoupling that makes it impossible for the subject to reason about safety.

That is the central point of this article: **extra thread safety cannot be solved from the implementer's side.** Only the author of each observer knows what it touches, and the pattern gives that author nothing to do so.

## What should we understand ?

What I'm trying to show here is that the Observer patterns was inherently thought for an asynchronous single threaded environment, not a multithreaded one. That's why it's so used in JS for example which is single threaded and manage callbacks through his event loop, similar to our idea of a queue where callbacks are registered.

The pattern's hidden assumption is therefore: *"only one piece of code runs at a time."*.

## What to use instead

In multithreaded programs, approaches like **message passing** and **pub/sub** are preferred, and the reason is precisely the one above: they change *how data crosses the boundary*.

With the observer pattern, the subject calls arbitrary code that reaches into arbitrary shared state. With message passing, the subject sends a value, and the receiver owns its own state and decides what to do with the message:

```nim
# Worker thread: sends a message, touches nothing else
actionChannel.send(ActionPerformed(id: 42))

# Owner thread: the only one that ever touches the service
while true:
  let msg = actionChannel.recv()
  inc cmdService.commands
```

The data race from the previous section is now impossible by construction. `cmdService` is only ever touched by one thread, and the only things that cross threads are immutable messages. The coupling is also explicit: the channel and the message type are the contract, instead of a closure that silently captures whatever it likes.

Pub/sub systems apply the same idea with an added layer of routing: publishers and subscribers don't know each other, and the broker delivers *messages* rather than invoking *callbacks*.

## Conclusion

The observer pattern is not bad. It is a fine and very useful pattern in the context it was designed for: single-threaded, async programs where callbacks run one at a time.

But it is a poor fit for multithreaded applications. Its internals can be made safe with locks, and inter-notification safety can be improved with a queue, yet the hardest problem cannot be solved by whoever implements the pattern. In large programs, that makes it a silent source of subtle bugs and data corruption.

So better think twice before using the pattern, could blow on you if you don't see the assumptions.