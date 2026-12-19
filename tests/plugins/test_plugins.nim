import ../support
import std/[tables, assertions, syncio]
include ../../src/plugins/plugins

type
  TestSystemBase = ref object of PluginNode
    awaken: int
    updated: int
    shutdowns: int
    failOnUpdate: bool

  TestNode = ref object of TestSystemBase
  OtherTestNode = ref object of TestSystemBase
  T1 = ref object of TestSystemBase
  T2 = ref object of TestSystemBase
  T3 = ref object of TestSystemBase

method asKey(n: TestNode): string = "TestNode"
method asKey(n: OtherTestNode): string = "OtherTestNode"
method asKey(n: T1): string = "T1"
method asKey(n: T2): string = "T2"
method asKey(n: T3): string = "T3"

method awake(n: TestSystemBase) =
  inc n.awaken
  n.setStatus(PLUGIN_OK)

method update(n: TestSystemBase) =
  inc n.updated
  if n.failOnUpdate:
    n.setStatus(PLUGIN_ERR)

method shutdown(n: TestSystemBase) =
  inc n.shutdowns
  n.setStatus(PLUGIN_OFF)

proc newTestNode(localthread=false): TestNode =
  TestNode(
    enabled: true,
    localthread: localthread,
  )

proc newOtherTestNode(localthread=false): OtherTestNode =
  OtherTestNode(
    enabled: true,
    localthread: localthread,
  )

# ------------------------------------------------------------
# Tests
# ------------------------------------------------------------

suite "Plugin system core":

  test "Add system assigns id and marks plugin dirty":
    var p = newPlugin()
    let n = TestNode()
    let id = addSystem(p, n)

    check id.id.slot == 0
    check n.id.slot == 0
    check p.dirty == true
    check p.idtonode.len == 1

  test "Remove system is safe and idempotent":
    var p = newPlugin()
    let n = TestNode()
    let id = addSystem(p, n)

    remSystem(p, id)
    remSystem(p, id) # should not explode

    let slot = int(id.id.slot)
    check slot >= 0 and slot < p.idtonode.len
    {.assume: slot >= 0 and slot < p.idtonode.len.}
    check p.idtonode[slot].isNone

  test "Add dependency registers graph edge and deps table":
    var p = newPlugin()
    let a = TestNode()
    let b = OtherTestNode()

    let ida = addSystem(p, a)
    let idb = addSystem(p, b)
    let ok = addDependency(p, ida, idb)

    check ok
    check b.deps.len == 1
    check b.deps.hasKey(a.asKey)

  test "Dependency removal clears deps table":
    var p = newPlugin()
    let a = TestNode()
    let b = T1()

    let ida = addSystem(p, a)
    let idb = addSystem(p, b)

    discard addDependency(p, ida, idb)
    remDependency(p, ida, idb)

    check b.deps.len == 0

  test "hasAllDepsInitialized detects uninitialized deps":
    let a = TestNode()
    let b = T1()

    b.deps["a"] = a

    a.setStatus(PLUGIN_OFF)
    check hasAllDepsInitialized(b) == false

    a.setStatus(PLUGIN_OK)
    check hasAllDepsInitialized(b) == true

  test "Error during update marks node as failed":
    var p = newPlugin()
    let n = TestNode()
    n.failOnUpdate = true

    discard addSystem(p, n)
    smap(update, p)

    check hasFailed(n)
    #check not (n.getLastError )

  test "smap respects topological order":
    var p = newPlugin()
    let a = TestNode()
    let b = OtherTestNode()

    let ida = addSystem(p, a)
    let idb = addSystem(p, b)
    discard addDependency(p, ida, idb)

    smap(awake, p)

    check a.awaken == 1
    check b.awaken == 1
    check ida.id.slot < idb.id.slot

  test "computeParallelLevel groups nodes by dependency depth":
    var p = newPlugin()
    let a = TestNode()
    let b = T1()
    let c = T2(localthread:true)

    let ia = addSystem(p, a)
    let ib = addSystem(p, b)
    let ic = addSystem(p, c)

    discard addDependency(p, ia, ib)
    discard addDependency(p, ib, ic)

    computeParallelLevel(p)

    check p.parallel_cache.len > 0
    check p.isValid(ic)

  test "pmap executes all nodes once":
    var p = newPlugin()
    let a = TestNode()
    let b = T1(localthread:true)

    discard addSystem(p, a)
    discard addSystem(p, b)

    pmap(update, p)

    check a.updated == 1
    check b.updated == 1

  test "mergePlugin merges nodes and dependencies correctly":
    var p1 = newPlugin()
    var p2 = newPlugin()

    let a = TestNode()
    let b = T1()
    let c = T2()

    let ia = addSystem(p1, a)
    let ib = addSystem(p1, b)

    let ic = addSystem(p2, c)

    mergePlugin(p1, p2)

    check p1.idtonode.len == 3
    check p1.dirty == true

type
  ResA = ref object of RootObj
    val: int
  ResB = ref object of RootObj
    val: int

type
  SysA = ref object of PluginNode
  SysB = ref object of PluginNode
  SysC = ref object of PluginNode

method asKey(p: SysA): string = "SysA"
method asKey(p: SysB): string = "SysB"
method asKey(p: SysC): string = "SysC"

proc freshPlugin(): Plugin =
  result = newPlugin()

suite "mergePlugin":
  test "merge p2 resources and remap ids":
    var p1 = freshPlugin()
    var p2 = freshPlugin()

    let a1 = addSystem(p1, SysA())          # id 0 dans p1
    let b2 = addSystem(p2, SysB())          # id 0 dans p2
    let resId = p2.res_manager.addResource(ResA(val: 5))
    requestRead[ResA](p2, b2)

    mergePlugin(p1, p2)

    check p1.res_manager.toId.hasKey($ResA)

suite "computeParallelLevel":

  test "independent nodes assigned at the same level":
    var p = freshPlugin()
    discard addSystem(p, SysA())
    discard addSystem(p, SysB())

    computeParallelLevel(p)

    check p.parallel_cache.len >= 1
    var total = 0
    for level in p.parallel_cache:
      total += level[0].len + level[1].len
    check total == 2

  test "sequencial nodes assigned differents levels":
    var p = freshPlugin()
    let a = addSystem(p, SysA())
    let b = addSystem(p, SysB())
    discard addDependency(p, a, b)

    computeParallelLevel(p)

    var levelA = -1
    var levelB = -1
    for i, level in p.parallel_cache:
      for id in level[0]:
        if NodeId(uint32(id)) == a.id: levelA = i
        if NodeId(uint32(id)) == b.id: levelB = i
      for id in level[1]:
        if NodeId(uint32(id)) == a.id: levelA = i
        if NodeId(uint32(id)) == b.id: levelB = i
    check levelA >= 0
    check levelB >= 0
    check levelA < levelB

  test "dirty resets after calculation":
    var p = freshPlugin()
    discard addSystem(p, SysA())
    p.dirty = true

    computeParallelLevel(p)
    check not p.dirty

  test "A→B→C build 3 distinct layers":
    var p = freshPlugin()
    let a = addSystem(p, SysA())
    let b = addSystem(p, SysB())
    let c = addSystem(p, SysC())
    discard addDependency(p, a, b)
    discard addDependency(p, b, c)

    computeParallelLevel(p)
    check p.parallel_cache.len >= 3

  test "localthread nodes separated from other nodes":
    var p = freshPlugin()
    let a = addSystem(p, SysA())
    let b = addSystem(p, SysB())
    p.getNode(b).localthread = true

    computeParallelLevel(p)

    var inMain = false
    for level in p.parallel_cache:
      for id in level[1]:
        if NodeId(uint32(id)) == b.id: inMain = true
    check inMain

suite "Schedulers (Synchronous, Parallel, Passive)":

  test "all schedulers execute diamond DAG and localthread nodes":
    for scheduler in [synchronousScheduler(), parallelScheduler(), passiveScheduler()]:
      var p = newPlugin()
      let a = TestNode()
      let b = OtherTestNode()
      let c = T1(localthread: true)
      let d = T2()

      let ia = addSystem(p, a)
      let ib = addSystem(p, b)
      let ic = addSystem(p, c)
      let id = addSystem(p, d)

      discard addDependency(p, ia, ib)
      discard addDependency(p, ia, ic)
      discard addDependency(p, ib, id)
      discard addDependency(p, ic, id)

      p.execute(scheduler, updateNode)

      check a.updated == 1
      check b.updated == 1
      check c.updated == 1
      check d.updated == 1

  test "all schedulers respect resource write-read ordering":
    for scheduler in [synchronousScheduler(), parallelScheduler(), passiveScheduler()]:
      var p = newPlugin()
      let a = TestNode()
      let b = T1()
      let ia = addSystem(p, a)
      let ib = addSystem(p, b)
      discard p.addResource(ResA(val: 10))
      p.requestWrite[:ResA](ia)
      p.requestRead[:ResA](ib)

      p.execute(scheduler, updateNode)

      check a.updated == 1
      check b.updated == 1
      check a.lastTick <= b.lastTick
