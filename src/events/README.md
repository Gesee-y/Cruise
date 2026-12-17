# Cruise Events

Events are an essential part of any game engine. They allow different parts of your project to work together without tight coupling. In a game engine, events are important not only from an architectural perspective (making core components interact seamlessly) but also for developer experience.

Game developers often need different parts of their game to communicate. For example, the player’s health display should update when the player collides with an enemy, when a bullet hits a monster, or when the score changes. Tracking these changes and notifying the HUD of collisions is critical in any game.

Most game engines implement the **observer pattern**, the most common way to allow a program to react to changes.

One great example is Godot with its [signals](https://docs.godotengine.org/en/stable/getting_started/step_by_step/signals.html). The syntax is simple and clear:

```gdscript
signal my_signal(param, another_param)

func foo(x1, x2):
    print(x1)
    print(x2)

my_signal.connect(foo)

## Bunch of code

my_signal.emit(1, 2.0)
```

Here, we attached the function `foo` to a signal that emits two parameters. `foo` will be called only when `my_signal` is emitted. `foo` is called a **Listener** because it listens for changes emitted by the signal.

This is particularly useful for UI, where we need to update the HUD when internal data changes, instead of repeatedly polling values manually. This approach makes games simpler, more maintainable, and often more performant.

## Cruise’s Approach

Inspired by Godot signals, Cruise provides `Notifier`s, an implementation of the observer pattern built around a **pipeline**. When a value is emitted, multiple processes take the `Notifier` as input and modify its internal state. These processes can include:

* Removing recent calls
* Adding delays
* Calling listeners asynchronously
* And more

![Emission pipeline](assets/pipeline.png)

Cruise's notifiers have a similar syntax to Godot:

```nim
my_notifier = newNotifier[tuple[param:int, another_param:float]]()

proc foo(args: tuple[param:int, another_param:float]) =
  echo args.param
  echo args.another_param

my_notifier.connect(foo)
my_notifier.emit((param: 1, another_param: 2.0))
```

Callbacks receive one tuple value, including when the tuple has a single field. The reactive operators follow the same rule: `map`, `filter`, `fold`, and `zip` callbacks each take a tuple argument.

Mutating notifier operations return a `CommandId`. `sync(id)` waits until that specific command has completed, along with all earlier commands in the queue:

```nim
let id = my_notifier.connect(foo)
my_notifier.sync(id)
```

This is useful when another thread queues an operation while the notifier is running callbacks. The operation is applied at the next safe point, and its ID can be used to wait before continuing.

## How It Works

`Notifier`s are built around a pipeline divided into phases:

* `NotifierState`: Defines what the Notifier should track about its calls
* `ExecMode`: Preprocesses the Notifier’s stream and removes unnecessary calls
* `EmissionMode`: Determines how listeners are called (synchronously, asynchronously, etc.)

This provides flexibility: users aren’t locked into static event behaviors. Modifying pipeline components allows runtime changes in the Notifier’s behavior.

## States

A **state** is any combination of pipeline components. For example, `Value + ExecAllEmission + Synchronous` is one state for a `Notifier`. Switching to `Value + Exec3LatestEmission + Synchronous` is as simple as changing a pipeline component. Dedicated functions exist to modify pipeline states easily.

## Reactive Features

`Notifier`s also provide reactive functions familiar to users of Rx-style libraries, including:

* Delays: `notif.delay(duration, first)`. duration is in millinsecond and first is wheter there should be a delay before the first listener call
* Map: `map(notif, fn)` transforms each tuple payload.
* Fold: `fold(notif, initial, fn)` accumulates values through a callback receiving `(acc, value)` as a tuple.
* Filtering: `filter(notif, fn)` forwards payload tuples accepted by `fn`.
* Merge and zip combine value-mode notifiers; their callbacks receive one tuple containing the latest value from each input.

When value mode should suppress equal assignments, provide an equality callback with `ignoreEqValue`. This works for tuple payloads without restricting their field types:

```nim
notifier.enableValue()
notifier.ignoreEqValue(
  proc(a, b: tuple[param: int]): bool {.closure.} = a.param == b.param)
```

## Other features

- Priorities: `notif.setPriority(v:bool)`. For a synchronous notifier, say whether or not should notifier priority taken into account.
- Consumes: `notif.setConsume(b:bool)`. Whether or not one-shot listeners are allowed.
* Deferred: `notif.emitDefer(...)`. Register an emission but don't execute the listeners, only to execute it later.
* Flush: `notif.flush()`. Execute all the deferred emissions to enable some states operations event on a single threaded environment (like `ExecLatest`)

## Performances

This tools being a port from my event system from julia to nim, I guess it's relevant to get to see some performances comparison
Only emission is benchmarked because it's the only relevant operation in a game. Since it's what happens most of the time (connection, disconnection, map, etc are more punctual operations.)

These benchmarks are performed on this setup:

- Windows 10
- CPU Intel Core i5 @2.2GHz
- 4 cores
- RAM: 4 Gb
- Compiled with nim -d:danger

**Core Operations:**
- **Emitting without Listeners**: Julia: 380ns, Nim: 580 ns
- **Emitting with 1 Listener**: Julia: 3289 ns, Nim: 590 ns
- **Emitting with 5 Listeners**: Julia: 14019 ns, Nim: 630 ns

**Reactive Operators:**
- Map: 700ns
- Filter: 700ns
- Merge: 700ns
- Zip: 900ns

**Notes**
> - **Zero allocations** during runtime (emit, connect, disconnect)
> - **Thread-safe** with minimal overhead

## Why Notifier?

While there are many standard implementations of the observer pattern and reactive systems, `Notifier`s offer a new perspective: an event processing pipeline that allows great runtime flexibility through composition rather than schedulers.

Additionally, the Nim ecosystem lacks mature libraries for reactive programming, making `Notifier`s a valuable addition.

## Conclusion

`Notifier`s are a clean, extensible solution for handling reactivity in Nim. Their pipeline architecture allows runtime modifications, such as switching a `Notifier` from synchronous to parallel execution on the fly.
