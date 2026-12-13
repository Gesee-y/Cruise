# Cruise : Game engine kernel in Nim

![Tests status](https://github.com/Gesee-y/Cruise/actions/workflows/tests.yml/badge.svg)
![Docs](https://img.shields.io/github/actions/workflow/status/Gesee-y/Cruise/docs.yml?label=docs&status=latest)
[Support the project](https://github.com/Gesee-y/Cruise/blob/undertale-engine/FUNDING.md)

Once upon a time, making a game was long, tremendous and insane task. People would often need to build their own game engine before being able to make their game logics. But nowadays, the rise of game engines has allowed peoples to focus on creativity rather than fighting with low level details.
While being an extreme time saver, regular game engines often have their limitations which may be **cost**, **technical debt**, **performances**, etc.
So here is **Cruise**, not a game engine in the regular sense (you can't have a full game JUST by using Cruise) but a **kernel**. This means it offers all the core functionnality ones need for their engine or game.

## Why Cruise

So, why bother using Cruise ? What does it offer the plethora of game engines out there doesn't offer ? It's simple and can be covered in multiple point.

* A **Shader VM** entirely built in Nimony. This is a shader program that interprets other shader program. Through Nimony's compiler plugins, Cruise builds his own IR that convert your program to your shader language and to a custom bytecode. That bytecode can then be loaded in the interpreter shader to execute your original shader **without recompilation**, giving you enough time to load the original, specific and optimized shader asynchronously without object magically popping from nowhere. **No more compilation stutter**, **No more ubershaders**, **No more loading screens for shaders**. The interpreter is written in Nim, you shader written in Nim, the bytecode from Nim. One language and target any shader language.

* A flexible, extensible, performant, and simple core architecture.
All that through a **Dual DAG** (Direct Acyclic Graph) architecture.
First, Dual DAG architecture is a model where game systems are modeled as vertices and bounded by 2 set of contraints:
  - Dependecies between systems which forms the **Dependency DAG**
  - Access to data by systems which forms the **Access DAG**

This is inspired by Apache Airflow's task graph and Bevy's scheduler.  
Also between, DAG:
  - **Direct**: Ensure data and dependencies flows in one direction.
  - **Acyclic**: Ensure there are no circular dependencies and impossible execution order.
  - **Graph**: Ensure we can find an optimal execution order through topological sort.

This allows people to easily build **plugins**, which are simply a subgraph of the dependency DAG + set of resources. People can create their own plugins and just fuse it with the main graph and automatically, it will be able to run.

This architecture offers several advantages:
  - **Architectural liberty**: Each plugin encapsulate his own way to work, game developers aren't constricted by any given architecture.
  - **Optimal parallelism**: Topological order ensure game systems run in the best possible way.
  - **Easy to extend**: Plugins are just a small chunk of code that should performs specific task well.

* A powerful ECS based on a fragmented storage that can mimick sparse set or archetypes following how you organize data. It also introduces **abstract queries**, which are queries for anything. Since queries are basicaly predicate to categorize your entities following 2 categories. So Cruise ECS distinguish 3 cases: **virtual queries** (checking a predicate at each entities), **soft materialized queries** (having **hibitsets** to enocde which entities match the predicate) and **hard materialized queries** (matching the predicate means being in a special place in memory, a.k.a archetypes). So using soft materialized queries, Cruise ECS produces **pluggable views** which allows you to plug an interpretation of the ECS storage. For example you can built a scene tree as a pair (entity, children query) where children query is a soft materialized query, then you obtain an optimized scene tree that just reinterpret your ECS

## Features

- **[Secure and flexible plugin system](https://github.com/Gesee-y/Cruise/tree/main/src/plugins)**: Built around a Dual DAG, it allows you to extend Cruise, share your own plugin and collaborate without too much hassle. Each system of the plugin have his own inteface to safely interact with his dependencies.

- **Game logics as first class citizens**: Your customs systems have as much power as the core ones. They are easy to define and scheduled.

- **[CLI tool](https://github.com/Gesee-y/Cruise/tree/main/src/cli)**: To manage plugins, get them, solve dependencies, etc. ![Cruise CLI overview](https://github.com/Gesee-y/Cruise/blob/main/assets%2Fcruise_cli.PNG)

- **[Generic math library](https://github.com/Gesee-y/Cruise/tree/main/src/la)**: Cruise allows any objects implementing his concept to be fully usable for in the math library. Which for example means that any type with an x,y fields are Vec2, etc. Making Cruise highly compatible almost every existing math library objects:
```nim
type MyVec3 = object
  x, y, z: float32

let a = MyVec3(x: 1, y: 0, z: 0)
let b = MyVec3(x: 0, y: 1, z: 0)
let c = a.cross(b)
``` 

- **[Projective Geometrical Algebra](https://github.com/Gesee-y/Cruise/tree/main/src/pga)**: Being one of the first Nim's engine to provide this, Cruise allows your to use PGA for your games which allows unified 2D and 3D logics, simple collision detection, and more.

- **[Vector spaces](https://github.com/Gesee-y/Cruise/tree/main/src/vspace)**: Offers a generalized interface for vector/color space, allowing the use of user defined type as colors or coordinates.

- **[Event System](https://github.com/Gesee-y/Cruise/tree/main/src/events)**: Cruise provides you 2 event system, a lightweight synchronous one that can be use for simple cases, and a complex one leveraging the full powers of reactive programming such as merging, filtering, delays, throttling,  etc.

- **[File System](https://github.com/Gesee-y/Cruise/tree/main/src/filesys)**: Easy to use file management system for editors and file watching enable hot reload independently of the OS.

- **[Asset Pipeline](https://github.com/Gesee-y/Cruise/tree/main/src/assets)**: Generic and easy to extend asset pipeline, featuring image loading, texture compression, serialization and more.

- **[GPGPU](https://github.com/Gesee-y/Cruise/tree/main/src/gpuarray)**: Cruise allows you to port seq/arrays operations on GPU to accelerate your calculations. It's provide the abstract `GPUSeq` and `GPUArray` that are easy to extend. There is already a CPU and OpenCL backend.

- **[Optional ECS](https://github.com/Gesee-y/Cruise/tree/main/src/ecs)**: Cruise provides a high performances, optional ECS based on a fragmented storage. Allowing to mimick archetypes and sparse sets in the same structure without losing the best of both.

- **[Audio engine](https://github.com/Gesee-y/Cruise/blob/main/src/audio)**: Cruise offers an audio engine, abstracted across platforms allowing you to audio on windows, linux, macos, web.

- **[Temporary storage](https://github.com/Gesee-y/Cruise/tree/main/src/temp)**: To easily share data among your systems, it also support TTL (Time To Live) for data and provides events and serialization support

- **[API-agnostic windowing](https://github.com/Gesee-y/Cruise/tree/main/src/windows)**: Using a microkernel architecture, Cruise let you to manage windows and inputs in an unified interface, allowing you to change your windowing API in a breeze.

- **[Backend agnostic rendering](https://github.com/Gesee-y/Cruise/tree/main/src/render)**: Command buffer based renderer, an everything as resource philosophy, 

- **[Nim Shaders](https://github.com/Gesee-y/Cruise/tree/main/src/CVM)**: Cruise allows you to write your shader in nim, compile them to OpenCL or GLSL 3.3, then use [shaderc](https://github.com/RowDaBoat/shadercnim) to compile it to other shading backend. This even allows you to test your shader on CPU!
Through the VM availables in CVM, you can even execute dynamic CPU code in it, or just use it as a placeholder during shader compilation to avoid stutter without losing quality

```nim
import CVM/bytecode

translateToBytecode()
translateToOpenCL()
setShaderName("myShader")

var N {.uniform.}: int = 0

proc main(i {.globalIndex.}: int, a {.ssbo.}: seq[int], b {.ssbo.}: seq[int], c {.ssbo.}: var seq[int]):
  if i < N:
    c[i] = a[i] + b[i]
```

- **Scripting**: Cruise reuse CVM to allow scripting, through the CPU VM, you can plug in your own fonctions and run them with the VM. You get hot reload and faster development time while using the same language for scripting and core engine with both having ALL Nimony's semantics (borrow checking, static contracts, typechecked generics, sum types, mutable value semantic, and more). CVM can automatically fetch from functions from other modules so you have a modular approach to programming.

- **[Standard Plugins](https://github.com/Gesee-y/Cruise/tree/main/stdplugin)**: Cruise offers a set of default plugins like: render graph with multi-pass, aliasing, fully backend-agnostic. A SceneTree, SDL implementation of the abstraction,and more.

- **Make your own structure**: Cruise doesn't enforce any architecture, build your game as you feel

- **Build your own engine**: Since Cruise is just a minimal core, you can just choose the set of plugins (or build your own) that perfectly match your use case.

## Standard Plugins

Cruise provides a set of default plugins and modules to allows you to start building games or tools with it, such as:

- **[Render graph](https://github.com/Gesee-y/Cruise/tree/main/stdplugin/rendergraph)**: Provide a functional render graph built directly on top of Cruise plugin system that allows you to control rendering pass and resource management.

- **[SDL Windows](https://github.com/Gesee-y/Cruise/tree/main/stdplugin/sdlwin)**: Provide an implementation of the windowing abstraction for SDL3, allowing you to conveniently mange inputs and windows.
```nim
import Cruise/src/windows/windows
import Cruise/stdplugin/sdlwin/sdlwin

# Opens an 800×600 window, runs until the user
# presses Escape or closes the window.

let app = initSDL3App()

var win: SDL3Window
new(win)
app.initWindow(win, "Example 1 — Simple Window", "800", "600")

# Connection to the close notifier: when the close button is clicked
var running = true
NOTIF_WINDOW_EVENT.connect do(win: CWindow, ev: WindowEvent):
  if ev.kind == WINDOW_CLOSE:
    running = false

while running:
  app.eventLoop(SDLEventRouter)

  # Quit on Escape
  if app.isKeyJustPressed(CKey_Escape):
    running = false

  win.updateWindow()

win.quitWindow()
app.quitSDL3App()
```

- **[SDL Render](https://github.com/Gesee-y/Cruise/tree/main/stdplugin/sdlrender)**: An implementation of a renderer using the rendering interface, allows you to draw, manage resources and batch draw calls or even integrate it with a render graph.
```nim
import Cruise/src/render/render
import Cruise/stdplugin/rendergraph/core
import Cruise/stdplugin/sdlrender/sdlrender
import Cruise/stdplugin/sdlwin/sdlwin
import math

# Creating the window
let app = initSDL3App()

var win: SDL3Window
new(win)
app.initWindow(win, "SDL Render", "800", "600")

# Connection to the close notifier: when the close button is clicked
var running = true
NOTIF_WINDOW_EVENT.connect do(win: CWindow, ev: WindowEvent):
  if ev.kind == WINDOW_CLOSE:
    running = false

var ren:  CSDLRenderer = initSDLRenderer(win.handle, true)
var t = 0.0f

while running:
    app.eventLoop(SDLEventRouter)

    if app.isKeyJustPressed(CKey_Escape):
      running = false

    ren.beginFrame()

    ren.DrawCircleAdv(
      fpoint(float32(800)*0.5 + cos(t)*150, float32(600)*0.5 + sin(t)*150),
      30, rgba(255,100,50,200), filled=true)

    ren.endFrame()
    t += 0.016f

ren.teardown()
```

## Example

You can see examples and some little games made with Cruise [here](https://github.com/Gesee-y/Cruise/tree/main/examples)

## Contribution

Contribution for any of the modules of Cruise are welcome!
If you would like to support it's creator, leave a tip [here]((https://github.com/Gesee-y/Cruise/blob/undertale-engine/FUNDING.md))


## License

This package is licenced under the MIT License, you are free to use it as you wish.
