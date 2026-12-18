# Cruise: Plugins

Plugins are at the heart of Cruise’s architecture. They define how systems are executed, which can run in parallel, and which must run sequentially.
In Cruise, plugins are modeled as a **Dependency DAG**: each vertex represents a system, and each edge represents a dependency.

## Systems

A system is a subtype of `PluginNode` and provides:

* **Status:** error, OK, uninitialized
* **Error handling**
* **Options** like enabling/disabling the system or forcing it to run on the main thread (some tools require this)

Systems are built around the `EffectivePluginNode` concept, which requires implementations for:

* `awake`: Initialize the system
* `update`: Run the system every frame
* `shutdown`: Stop the system and release resources

## Scheduling

`Schedule` stores a system routine and ordered `ScheduleSegment`s. Use `addSegment` to add a batch of node IDs, marking it parallel when its nodes may run together, or `addNode` to append one node. A `Scheduler` is a small strategy object with a `run` function that receives the plugin and schedule. The builtin `synchronousScheduler()`, `parallelScheduler()` and `passiveScheduler()` execute the same schedule representation:

```nim
var schedule = newSchedule(updateSystem)
schedule.addSegment([firstId, secondId], parallel = true)
schedule.addNode(mainThreadId, parallel = false)
let scheduler = parallelScheduler()
scheduler.run(plugin, schedule)
```

For graph-derived schedules, `smap(updateSystem, plugin)` and `pmap(updateSystem, plugin)` remain convenience procedures. The parallel scheduler joins each parallel segment before advancing to the next dependency level.

There is the `passiveScheduler` is the most advanced and performant one. Using Continuation Passing Style, node to run are polled from the dependency graph, if suspended, another task can benefit from the CPU time, allowing the frame global execution without stall on a node because of a join. This is **cooperative multitasking** made easier by Nimony while still assuring that node requesting to run on the main thread are satisfied.

## Capability

A capability is the interface a system exposes to its dependencies.
This is simply done through exported field.

```nim
type
  MySys = object of PluginNode
    count: int
    value*: int # Can only access `value`

method update(s: var MySys, dt: float) =
  s.count += s.value

## In a dependent system

var dep = node.getDependency[MySys]()
dep.value = 1 # Ok
dep.count = 0 # Error: Can't access `count`
```

With this approach, multiple independent plugins can interact safely, without risking corruption of internal state.

## Message Passing

Systems can only access their dependencies, but if we let them modify those dependencies to solve our feedback problem, we end up with two issues:

* This can cause race conditions if multiple systems try to modify the same dependency simultaneously.
* We still can't access systems that aren't in the current node's graph.

A way to solve both of these is to use **message passing**, a concept from **Event-Driven Architecture**. This allows any system to have an impact on another by simply passing a message onto the bus. Wherever the target system is, it will catch the message at some point — on the next run if it's earlier in the graph, or the current run if it's later — and act accordingly.

But aren't we just inheriting all the problems of event-driven architecture?

* Unknown ordering
* Traceability hell
* Unstable system ordering
* Copies and no mechanism to handle shared data

Wait wait, haven't we already solved the first three issues with our DAG? That's the magic. We get the best of EDA without its pain points. But we still have the shared data issue

So this looks like this

```nim
let messages = sys.getMessage[:MyType]()
sys.addMessage(SomeType())
```

## World data

Now that we have talked about plugin's logic and dependencies between them the concern now would be about data races.
What if 2 plugin access some data at the same time ?
If we just use this we would have to use costly locks.

so in order to solve that Cruise plugin system introduce **Resources** and an **Access DAG** that shows Cruise's dual DAG architecture.

So a resource is some global data that a system may request in order to use it. Resources here are global objects that will be used for the whole runtime of the program so they should not be volatile objects but singletons (preferably).
It can be anything that is typed.

```nim
myPlugin.addResource(myResource)
```

So now for a given plugin node `MySys` we now have:

```nim
myPlugin.addWriteRequest(mySysId, myResourceId)
```

Once it's done a resource DAG is etablished to make safe resources access.

An example that may help grasping this is assuming resource are components in an ECS.
we will then have

```nim
myPlugin.addReadRequest(mySysId, TransformId)
myPlugin.addWriteRequest(mySysId, VelocityId)
```

Except that you're not limited to components, you can for example use it for safe access to a SceneTree, a global mesh manager or any object requiring thread safe access. 

Then the dependency DAG and resource DAG are used to compute the final execution order of the systems.
Both graphs are dynamic. You can change dependencies between systems at runtime and the data they access but it's recommended to do it in one phase then at the next call to `update` the graph will detect the changes and recompute the correct order.

The status is to notify depedent systems about what happened
