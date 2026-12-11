import "../../src/ecs/table.nim"

# =========================
# Benchmark template
# =========================
import "../../src/profile/benchmarks.nim"

const
  SAMPLES = 100
  WARMUP  = 1
  ENTITY_COUNT = 10_000

type
  Position = object
    x, y: float32

  Velocity = object
    x, y: float32

  Acceleration = object
    x, y: float32

  Heal = object
    hp:int

const
  Pos = ComponentId(0)
  Vel = ComponentId(1)
  Acc = ComponentId(2)
  Health = ComponentId(3)

# ==============================
# Setup helpers
# ==============================

proc setupWorld(): ECSWorld =
  var world = newECSWorld()

  discard world.registerComponent(Position)
  discard world.registerComponent(Velocity)
  discard world.registerComponent(Acceleration)

  return world

# ==============================
# Benchmarks
# ==============================

# ---------------------------------
# Entity creation
# ---------------------------------

proc runSparseBenchmarks() =
  var suite = initSuite("Cruise Sparse")

  # ------------------------------
  # Create single sparse entity
  # ------------------------------
  suite.add benchmarkWithSetup(
    "create sparse entity",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var ents:seq[SparseHandle] = @[]
      for i in 0..<ENTITY_COUNT:
        ents.add w.createSparseEntity((Position(), Velocity()))
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (
      for i in 0..<ENTITY_COUNT:
        discard w.createSparseEntity((Position(), Velocity()))
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "create sparse entity component id",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var ents: seq[SparseHandle] = @[]
      for i in 0..<ENTITY_COUNT:
        ents.add w.createSparseEntity([Pos, Vel])
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (
      for i in 0..<ENTITY_COUNT:
        discard w.createSparseEntity([Pos, Vel])
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "create sparse entity with archetype",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var node = w.archGraph.findArchetype([Pos, Vel])
      var ents:seq[SparseHandle] = @[]
      for i in 0..<ENTITY_COUNT:
        ents.add w.createSparseEntity(node)
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (
      for i in 0..<ENTITY_COUNT:
        discard w.createSparseEntity(node)
    )
  )
  showDetailed(suite.benchmarks[^1])

  # ------------------------------
  # Create sparse entities batch
  # ------------------------------
  suite.add benchmarkWithSetup(
    "create sparse entities batch",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var ents:seq[SparseHandle] = w.createSparseEntities(ENTITY_COUNT, (Position(), Velocity()))
      
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (discard w.createSparseEntities(ENTITY_COUNT, (Position(), Velocity())))
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "create sparse entities component id",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var ents:seq[SparseHandle] = w.createSparseEntities(ENTITY_COUNT, [Pos, Vel])
      
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (discard w.createSparseEntities(ENTITY_COUNT, [Pos, Vel]))
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "create sparse entities archetype",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var node = w.archGraph.findArchetype([Pos, Vel])
      var ents:seq[SparseHandle] = w.createSparseEntities(ENTITY_COUNT, node)
      
      for e in ents.mitems:
        w.deleteEntity(e)
    ),
    (discard w.createSparseEntities(ENTITY_COUNT, node))
  )
  showDetailed(suite.benchmarks[^1])

  # ------------------------------
  # Delete sparse entity
  # ------------------------------
  suite.add benchmarkWithSetup(
    "delete sparse entity",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var ents:seq[SparseHandle] = w.createSparseEntities(ENTITY_COUNT, (Position(), Velocity()))
    )
    ,
    for e in ents.mitems:
      w.deleteEntity(e)
  )
  showDetailed(suite.benchmarks[^1])

  # ------------------------------
  # Add component
  # ------------------------------
  suite.add benchmarkWithSetup(
    "add component",
    SAMPLES,
    WARMUP,
    ( 
      var w = setupWorld()
      var ents = w.createSparseEntities(ENTITY_COUNT, (Position(), ))
      for e in ents.mitems:
        w.addComponent(e, (Velocity(), ))
      for e in ents.mitems:
        w.removeComponent(e, (Velocity, ))),
    for e in ents.mitems:
      w.addComponent(e, (Velocity(), ))
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "add component id",
    SAMPLES,
    WARMUP,
    ( 
      var w = setupWorld()
      var ents = w.createSparseEntities(ENTITY_COUNT, (Position(), ))
      for e in ents.mitems:
        w.addComponent(e, [Vel])
      for e in ents.mitems:
        w.removeComponent(e, [Vel])),
    for e in ents.mitems:
      w.addComponent(e, [Vel])
  )
  showDetailed(suite.benchmarks[^1])

  # ------------------------------
  # Remove component
  # ------------------------------
  suite.add benchmarkWithSetup(
    "remove component",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var ents = w.createSparseEntities(ENTITY_COUNT, (Position(), Velocity()))),
    for e in ents:
      w.removeComponent(e, (Velocity, ))
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "remove component id",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var ents = w.createSparseEntities(ENTITY_COUNT, (Position(), Velocity()))),
    for e in ents:
      w.removeComponent(e, [Vel])
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "migrate_sparse_entity",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var archBase = w.archGraph.findArchetype([Pos, Vel])
      var archDest = w.archGraph.findArchetype([Pos, Vel, Acc])
      var ents = w.createSparseEntities(ENTITY_COUNT, (Position(), Velocity()))
      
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
    "iteration",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var posc = w.get(Position)
      var velc = w.get(Velocity)
      discard w.createSparseEntities(ENTITY_COUNT, (Position(), Velocity()))),
    (
      for (sid, r) in w.sparseQuery(query(w, Pos.queryExpr and Vel)):
        template posbx: untyped = posc.sparse[sid].data.x
        template velbx: untyped = velc.sparse[sid].data.x

        for i in r:
          posbx[i] += velbx[i]
    )
  )
  showDetailed(suite.benchmarks[^1])
  
  var s = 0'f32
  suite.add benchmarkWithSetup(
    "read",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var posc = w.get(Position)
      var ents = w.createSparseEntities(ENTITY_COUNT, (Position(), ))),
    (
      for e in ents:
        s += posc[e].x
    )
  )
  showDetailed(suite.benchmarks[^1])

  suite.add benchmarkWithSetup(
    "write",
    SAMPLES,
    WARMUP,
    (
      var w = setupWorld()
      var posc = w.get(Position)
      var ents = w.createSparseEntities(ENTITY_COUNT, (Position(), ))),
    (
      for e in ents:
        posc[e] = Position(x: s)
    )
  )
  showDetailed(suite.benchmarks[^1])

  # ==============================
  # Results
  # ==============================
  suite.showSummary()
#  suite.saveSummary("cr_sparse")

# ==============================
# Entry point
# ==============================

when isMainModule:
  runSparseBenchmarks()
