import ../support
import std/[tables, math, times, random, syncio]
include "../../src/plugins/plugins.nim"

type
  StressNode = ref object of PluginNode
    updated:int
    failChance:float
    i: int

randomize(42)
method update(n:StressNode) =
  if rand(1.0) < n.failChance:
    inc n.updated
    n.setStatus(PLUGIN_ERR)

method asKey(n:StressNode): string = "Stress" & $n.i

var c = 0
proc newStressNode(failChance=0.1): StressNode =
  {.cast(assumeSync).}:
    c += 1
    result = StressNode(
      enabled:true,
      localthread:false,
      status:PLUGIN_OFF,
      failChance:failChance,
      deps:initTable[string, PluginNode](),
      i: c
    )

suite "Stress tests for Plugin system":

  test "Randomized large plugin graph with circular refs":
    var p = newPlugin()
    const N = 50
    var nodes = newSeq[NodeHandle](N)

    # Créer les nodes
    for i in 0..<N:
      {.assume: i >= 0 and i < nodes.len.}
      nodes[i] = addSystem(p, newStressNode(0.2))

    for i in 0..<N:
      let target = rand(0..<N)
      {.assume: i >= 0 and i < nodes.len and target >= 0 and target < nodes.len.}
      discard addDependency(p, nodes[i], nodes[target])

    smap(update, p)

    for i in 0..<p.idtonode.len:
      if p.idtonode[i].isSome:
        check StressNode(p.idtonode[i].get).updated >= 0

  test "Random failures do not crash pmap":
    var p = newPlugin()
    const N = 30
    for _ in 0..<N:
      discard addSystem(p, newStressNode(0.5))

    pmap(update, p)

    var failedCount = 0
    for i in 0..<p.idtonode.len:
      if p.idtonode[i].isSome and hasFailed(p.idtonode[i].get):
        inc failedCount

    echo "Stress test finished, failed nodes:", failedCount
    check failedCount >= 0

type
  ExtremeNode = ref object of PluginNode
    updated:int
    failChance:float
    i: int

method update(n:ExtremeNode) =
  inc n.updated
  if rand(0.0..1.0) < n.failChance:
    n.setStatus(PLUGIN_ERR)
method asKey(n:ExtremeNode): string = "Extreme" & $n.i

c = 0
proc newExtremeNode(failChance=0.2): ExtremeNode =
  {.cast(assumeSync).}:
    c += 1
    result = ExtremeNode(
      enabled:true,
      localthread:rand(0..1) == 1,
      status:PLUGIN_OFF,
      deps:initTable[string, PluginNode](),
      failChance:failChance,
      i: c
    )

suite "Extreme stress test - 200+ nodes, cycles, random failures":

  test "Massive plugin graph execution":
    var p = newPlugin()
    const N = 250
    var nodes = newSeq[NodeHandle](N)

    for i in 0..<N:
      {.assume: i >= 0 and i < nodes.len.}
      nodes[i] = addSystem(p, newExtremeNode())

    for i in 0..<N:
      let target = rand(0..<N)
      {.assume: i >= 0 and i < nodes.len and target >= 0 and target < nodes.len.}
      discard addDependency(p, nodes[i], nodes[target])

      for _ in 0..<3:
        let t2 = rand(0..<N)
        {.assume: i >= 0 and i < nodes.len and t2 >= 0 and t2 < nodes.len.}
        discard addDependency(p, nodes[i], nodes[t2])

    computeParallelLevel(p)
    check p.parallel_cache.len > 0

    pmap(update, p)

    var failedCount = 0
    var executedCount = 0
    for i in 0..<p.idtonode.len:
      {.assume: i >= 0 and i < p.idtonode.len.}
      if not p.idtonode[i].isSome:
        continue
      let en = ExtremeNode(p.idtonode[i].get)
      inc executedCount
      inc en.updated
      if hasFailed(en):
        inc failedCount

    echo "Extreme stress test finished."
    echo "Total nodes executed:", executedCount
    echo "Total nodes failed:", failedCount

    check executedCount >= 1
    check failedCount >= 0

  test "All schedulers massive plugin graph execution":
    for scheduler in [synchronousScheduler(), parallelScheduler(), passiveScheduler()]:
      var p = newPlugin()
      const N = 250
      var nodes = newSeq[NodeHandle](N)

      for i in 0..<N:
        {.assume: i >= 0 and i < nodes.len.}
        nodes[i] = addSystem(p, newExtremeNode())

      for i in 0..<N:
        let target = rand(0..<N)
        {.assume: i >= 0 and i < nodes.len and target >= 0 and target < nodes.len.}
        discard addDependency(p, nodes[i], nodes[target])

        for _ in 0..<3:
          let t2 = rand(0..<N)
          {.assume: i >= 0 and i < nodes.len and t2 >= 0 and t2 < nodes.len.}
          discard addDependency(p, nodes[i], nodes[t2])

      p.execute(scheduler, update)

      var executedCount = 0
      for i in 0..<p.idtonode.len:
        {.assume: i >= 0 and i < p.idtonode.len.}
        if not p.idtonode[i].isSome:
          continue
        let en = ExtremeNode(p.idtonode[i].get)
        check en.updated == 1
        inc executedCount

      check executedCount == N
