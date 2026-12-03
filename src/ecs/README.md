# Cruise ECS

Cruise ECS exists to give a solid base to anyone trying to build their own engine, while remaining completely optional.
It's entirely built with Nimony.

## Quick Start

```nim
import Cruise

type
  Pos = object
    x, y: int

  Vel = object
    vx, vy: int

  Acc = object
    ax, ay: int

var w = newECSWorld()
var posID = w.registerComponent(Pos)
var velID = w.registerComponent(Vel)
var accID = w.registerComponent(Acc)

var poscolumn = get[Pos](w)

var e = w.createEntity((Pos(), ))
poscolumn[e] = Pos()

for (bid, r) in w.denseQuery(query(w, w.toComponentId(Pos))):
  var xdata = poscolumn.getDenseField(bid, x)
  for i in r:
    xdata[i] += 1
```

## Core: Fragment Vector

At its core, Cruise ECS uses **fragment vectors**, a data structure that stores blocks of data. It is similar to a sparse set, but stores contiguous indices within the same data block. On deletion, it splits blocks, and on insertion it can fuse them again if necessary.

This version of the data structure is more hardcore: constant block size, no gaps smaller than a block size between blocks, etc.
This provides extremely fast performance and is perfectly suited to our use case.

## Structure

Cruise uses fragment vectors to simulate both sparse sets and archetypes, not through physical storage but through organization and iteration strategies.

### Dense Strategy

#### Organization

Entities with the same set of components are stored in the same chunks. The set of chunks containing entities for a given component set is called a **partition**. Multiple partitions can coexist, allowing dense iterations with maximum performance. However, removing entities or adding/removing components requires moving some memory (mostly overwrites), which can be more costly than in a sparse set.

#### Querying and Iteration

Querying consists of retrieving all partitions matching a given signature. This is easy to implement using specialized hash maps and related structures. Iteration simply consists of walking through tightly packed chunks of data.

### Sparse Strategy

#### Organization

Here, data organization is not important: entities are placed wherever space is available. We keep a **hibitset** composed of two masks:

* a first mask indicating which chunks contain at least one entity for a component
* a second mask indicating which entities are present

#### Querying and Iteration

Querying consists of intersecting the hibitsets of the requested components. Iteration first finds non-zero bits to access matching chunks using trailing zero counts, then iterates over matching entities the same way. This drastically reduces branching during iteration and allows skipping up to 4096 entities in a single instruction.

## Features

* **Extremely fast**: Performance is one of the main aspects of any ECS, and Cruise takes this seriously. Using an SoA + Fragment Vector layout, it enables extremely fast dense iterations and efficient sparse iterations. Cruise is one of the fastest ECS in nim, check those [benchmarks](https://githubcom/Gesee-y/nim-ecs-benchmarks) for more.

* **Entirely dynamic**: No magic macro, just raw low level code. Cruise ECS avoids vtable through raw byte manipulation. You can make as many world as you want, register components if you want, and easily serialize them.

* **Statically proven with Nimony**: The ECS is entirely build around nimony `{.staticContracts.}`, so no bound is left unchecked (or unexplained to the prover) at compile times.

* **Minimal debug and release cost**: Since most bounds are proven at compile times, your debug code would be way faster than Nim 2 equivalent or any other language's debug mode

* **Cross-languages**: Compile the ECS to C, C++ or even JS to integrate it in your project (even if it's a web engine)

* **Choose your layout**: Cruise ECS allows you to use dense or sparse entities as you wish, or even transition entities between them:

```nim
var w = newECSWorld()
var d = w.createEntity()
var s = w.createSparseEntity()

let e = w.makeDense(s)
let t = w.makeSparse(d)
```

* **Flexible components**: There is no need to declare components ahead of time. You can add components at any point in your code.

```nim
world.registerComponent(Position)
world.registerComponent(Tag)
world.registerComponent(Inventory[Sword])
```

* **Dynamic components**: Cruise allows you to use **dynamic components** which are evaluated at runtime and create a new archetype. It's the building block that allows you to build complex relationships.

```nim
let e = world.createEntity((Pos(), Vel(), 6, myRuntimeFunc(5)))
let q = world.query(w.toComponentId(Pos) and myRuntimeFunc(5))
```

```nim
# Assuming there is a function to get the id of the parent
# Just a conceptual example

proc executeTransform(world: ECSWorld, parentID=someRootID)
for (bid, r, transform) in world.executeDQuery(world.query(w.toComponentId(Transform) and parentId)):
  for i in r:
    doStuff()
    
  for i in r:
    executeTransform(world, e.getId())
```

* **GPU Compatible**: Through [Cruise GPGPU](../gpuarray), you can easily use GPU based fragments blocks and use Cruise abstractions to work on them

* **Abstract query filters**: Cruise ECS allows users to define custom query constraints through query filters. These filters can be incrementally maintained to retrieve all entities matching them. They support all bitwise operations.

```nim
var fil = newQueryFilter()
fil.set(entity)
var sig = world.query(w.toComponentId(Position))
sig.addFilter(fil)
```

* **Pluggable views**: Cruise ECS allows multiple views or projections of the world using hooks and filters. These are implemented as **plugins**, allowing users to share ECS views and work in their preferred way.

```nim
var tree = initSceneTree(rootEntity)
world.setUp(tree)

tree.addChild(entity1)
tree.addChild(entity1, entity2)

var sig = world.query(w.toComponentId(Position) and w.toComponentId(Velocity))
sig.addFilter(tree.getChildren(entity1).toDenseID)
for (bid, r) in world.denseQuery(sig):
  # Modify the children
```

* **Bitset-based Change tracking**: Cruise ECS allows querying only entities that have changed for a given component using the syntax `Modified[Type]` for a given frame through query filters. You can also query components that have not changed using `not Modified[Type]`. They are relative to frames, extremely performant and easily serializable/diffable.

* **Tick-based change tracking**: Cruise allows you for a more local change tracking using **Hierarchical ticks** per components, which are like hibitset but the summary of the lower structure is the highest tick in the underlying chunk, which allow fast entity skipping. They are relative to other ticks, have good performances and add extra information to the bitset change tracking.

* **Seamlessly integrate with Cruise's plugins system** allowing systems creation and scheduling for maximum parallelism without race conditions. This alows for systems chaining and data passing like reactive pipelines. 

```nim
newSystem myPlugin, mySys[Pos, var Vel]:
  # Some fields

method update(sys: mySys) =
  # my update
```

* **Integrated event system**: Cruise ECS allows you to listen for events such as entity creation and more:

```nim
world.events.onDenseComponentAdded do _:
  echo "New component added!"
```

* **Powerful query system**: Cruise ECS provides a powerful and expressive query syntax:

```nim
var sig = world.query(modified(w.toComponentId(Position) and w.toComponentId(Velocity) and myRuntimeValue and not w.toComponentId(Tag))
sig.addFilter(MyCustomQueryFilter)
# The signature can then be used for sparse or dense queries
```

* **Stable after peak entity count**: Once the maximum entity count is reached, no more allocations occur. The ECS reuses its own slots.

* **Ease of use**: Heavily relies on Nim macros to achieve high performance without sacrificing simplicity.

* **Rollback friendly**: Cruise ECS uses hibitsets to track changes. Tracking component changes only requires diffing two hibitsets (essentially an `xor`).

* **Granular concurrency**: Uses a `LockTree` with RWLocks, allowing fine-grained read/write locking on specific object fields.

```nim
var positions = world.get(Position)
positions.locks.withWriteLock("x"): # Lock write access to the `x` field only
  # Do stuff
```

* **Zero external dependencies**: Cruise ECS does not rely on any third-party libraries.
