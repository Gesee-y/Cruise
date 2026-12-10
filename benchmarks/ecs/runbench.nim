import "../../src/ecs/table.nim"

# =========================
# Benchmark template
# =========================
import "../../src/profile/benchmarks.nim"

const SAMPLE = 100
const WARMUP = 1
const ENTITY_COUNT = 10000

# =========================
# Components
# =========================

type
  Position = object
    x, y: float32

  Velocity = object
    x, y: float32

  Acceleration = object
    x, y: float32

  Tag = object

  Health = object
    hp:int

  Timer[T] = object
    remaining:T

proc newTimer[T: HasDefault](r:T):Timer[T] = Timer[T]() 
proc newPosition(x,y:float32):Position = Position() 

# =========================
# World setup
# =========================


# =========================
# Benchmarks
# =========================

proc setupWorldNoEnt(): ECSWorld =
  var world = newECSWorld()

  discard world.registerComponent(Position)
  discard world.registerComponent(Velocity)
  discard world.registerComponent(Acceleration)

  return world


# ---------------------------------
# Entity creation
# ---------------------------------

proc runDenseBenchmarks() =
  var suite = initSuite("Cruise Dense")

  # ------------------------------
  # Create single sparse entity
  # ------------------------------
  suite.add benchmarkWithSetup(
    "create entity with component objects",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var node = w.archGraph.findArchetype([0, 1])
      var ents:seq[DenseHandle] = @[]
      for i in 0..<ENTITY_COUNT:
        ents.add w.createDenseEntity((Position(), Velocity()))
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (
      for i in 0..<ENTITY_COUNT:
        discard w.createDenseEntity((Position(), Velocity()))
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "create entity with components id",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var node = [0.ComponentId, 1.ComponentId]
      var ents:seq[DenseHandle] = @[]
      for i in 0..<ENTITY_COUNT:
        ents.add w.createDenseEntity(node)
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (
      for i in 0..<ENTITY_COUNT:
        discard w.createDenseEntity(node)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "create entity with archetype",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var node = w.archGraph.findArchetype([0, 1])
      var ents:seq[DenseHandle] = @[]
      for i in 0..<ENTITY_COUNT:
        ents.add w.createDenseEntity(node)
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (
      for i in 0..<ENTITY_COUNT:
        discard w.createDenseEntity(node)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "create entity batch",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createDenseEntities(ENTITY_COUNT, (Position(), Velocity()))
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (
      discard w.createDenseEntities(ENTITY_COUNT, (Position(), Velocity()))
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "create entity batch with components id",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var node = [0.ComponentId, 1.ComponentId]
      var ents:seq[DenseHandle] = w.createDenseEntities(ENTITY_COUNT, node)
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (
      discard w.createDenseEntities(ENTITY_COUNT, node)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "create entity batch with archetype",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var node = w.archGraph.findArchetype([0, 1])
      var ents:seq[DenseHandle] = w.createDenseEntities(ENTITY_COUNT, node)
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (
      discard w.createDenseEntities(ENTITY_COUNT, node)
    )
  )
  showDetailed(suite.benchmarks[^1])

  # ------------------------------
  # Delete dense entity
  # ------------------------------
  suite.add benchmarkWithSetup(
    "delete entity",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createDenseEntities(ENTITY_COUNT, (Position(), Velocity()))
    )
    ,
    for e in ents.mitems:
      w.deleteEntity(e)
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "query creation",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createDenseEntities(ENTITY_COUNT, (Position(), Velocity()))
      let expr = w.toComponentId(Position).queryExpr and w.toComponentId(Velocity)
    ),
    (
      discard query(w, expr)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "dense query creation",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createDenseEntities(ENTITY_COUNT, (Position(), Velocity()))
      let expr = w.toComponentId(Position).queryExpr and w.toComponentId(Velocity)
    ),
    (
      for (_,_) in w.denseQuery(query(w, expr)):
        continue
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "iteration",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createDenseEntities(ENTITY_COUNT, (Position(), Velocity()))
      var posc = w.get(Position)
      let velc = w.get(Velocity)
      let expr = w.toComponentId(Position).queryExpr and w.toComponentId(Velocity)
    ),
    (
      for (bid, r) in w.denseQuery(query(w, expr)):
        template x: untyped = posc.blocks[bid].data.x
        template dx: untyped = velc.blocks[bid].data.x

        for i in r:
          x[i] += dx[i]
    )
  )
  showDetailed(suite.benchmarks[^1])
#[
  var s = 0'f32
  suite.add benchmarkWithSetup(
    "read",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createEntities(ENTITY_COUNT, Position)
      var posc = w.get(Position)
      
    ),
    (
      for e in ents:
        s += posc[e].x
    )
  )
  showDetailed(suite.benchmarks[^1])
  
  suite.add benchmarkWithSetup(
    "write",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createEntities(ENTITY_COUNT, Position)
      var posc = w.get(Position)
    ),
    (
      for e in ents:
        posc[e] = Position(x:s)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "add component",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createEntities(ENTITY_COUNT, Position, Velocity)
      
      for e in ents:
        w.addComponent(e, Acceleration)
      for e in ents:
        w.removeComponent(e, Acceleration)
    ),
    (
      for e in ents:
        w.addComponent(e, Acceleration)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "add component typed",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[TDHandle[[3'u, 0'u, 0'u, 0'u]]] = w.createTEntities(ENTITY_COUNT, Position, Velocity)
      var entsRes:seq[TDHandle[[7'u, 0'u, 0'u, 0'u]]]
      var entsRun:seq[TDHandle[[3'u, 0'u, 0'u, 0'u]]]

      for e in ents:
        entsRes.add w.addComponent(e, Acceleration)
      for e in entsRes:
        entsRun.add w.removeComponent(e, Acceleration)
    ),
    (
      for e in ents:
        discard w.addComponent(e, Acceleration)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "remove component",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createEntities(ENTITY_COUNT, Position, Velocity)
      
      for e in ents:
        w.addComponent(e, Velocity)
    ),
    (
      for e in ents:
        w.removeComponent(e, Velocity)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "remove component typed",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[TDHandle[[3'u, 0'u, 0'u, 0'u]]] = w.createTEntities(ENTITY_COUNT, Position, Velocity)
      var entsRes:seq[TDHandle[[7'u, 0'u, 0'u, 0'u]]]
      var entsRun:seq[TDHandle[[3'u, 0'u, 0'u, 0'u]]]

      for e in ents:
        entsRes.add w.addComponent(e, Acceleration)
    ),
    (
      for e in entsRes:
        discard w.removeComponent(e, Acceleration)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "add remove component",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[DenseHandle] = w.createEntities(ENTITY_COUNT, Position, Velocity)
      
      for e in ents:
        w.addComponent(e, Acceleration)
      for e in ents:
        w.removeComponent(e, Acceleration)
    ),
    (
      for e in ents:
        w.addComponent(e, Acceleration)
        w.removeComponent(e, Acceleration)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "add/remove component typed",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var ents:seq[TDHandle[[3'u, 0'u, 0'u, 0'u]]] = w.createTEntities(ENTITY_COUNT, Position, Velocity)
      var entsRes:seq[TDHandle[[7'u, 0'u, 0'u, 0'u]]]
      var entsRun:seq[TDHandle[[3'u, 0'u, 0'u, 0'u]]]

      for e in ents:
        entsRes.add w.addComponent(e, Acceleration)
      for e in entsRes:
        entsRun.add w.removeComponent(e, Acceleration)
    ),
    (
      for e in ents:
        let re = w.addComponent(e, Acceleration)
        discard w.removeComponent(re, Acceleration)
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "migrate_dense_entity",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var archBase = w.archGraph.findArchetype([toComponentId(Position), toComponentId(Velocity)])
      var archDest = w.archGraph.findArchetype([toComponentId(Position), toComponentId(Velocity), toComponentId(Acceleration)])
      var ents:seq[DenseHandle] = w.createEntities(ENTITY_COUNT, Position, Velocity)
      
      for e in ents:
        migrateEntity(w, e, archDest)
      for e in ents:
        migrateEntity(w, e, archBase)
    ),
    (
      for e in ents:
        migrateEntity(w, e, archDest)
    )
  )
  showDetailed(suite.benchmarks[^1])
  
  suite.add benchmarkWithSetup(
    "migrate dense entity batch",
    SAMPLE,
    WARMUP,
    (
      var w = setupWorldNoEnt()
      var archBase = w.archGraph.findArchetype([toComponentId(Position), toComponentId(Velocity)])
      var archDest = w.archGraph.findArchetype([toComponentId(Position), toComponentId(Velocity), toComponentId(Acceleration)])
      var ents:seq[DenseHandle] = w.createEntities(ENTITY_COUNT, Position, Velocity)
      
      migrateEntity(w, ents, archDest)
      migrateEntity(w, ents, archBase)
    ),
    (
      migrateEntity(w, ents, archDest)
    )
  )
  showDetailed(suite.benchmarks[^1])
  suite.showSummary()
#  suite.saveSummary("cr_dense")
]#
runDenseBenchmarks()
