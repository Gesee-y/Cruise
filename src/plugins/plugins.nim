####################################################################################################################################################
######################################################### PLUGIN SYSTEM ############################################################################
####################################################################################################################################################

import std/[tables, typetraits, options, assertions, monotimes, atomics,
            locks, parfor, threadpool, rawthreads]
import ../graph/graph
import ../events/events
import ../utilities/rwlock

{.feature: "staticContracts".}
{.feature: "lenientnils".}

type
  AtomicInt = int
  AtomicBool = bool
  PluginException* = Exception

proc load(value: var int): int = atomicLoad(value)
proc load(value: var bool): bool = atomicLoad(value)
proc fetchSub(value: var int, amount: int): int = atomicFetchSub(value, amount)

include "bitset.nim"
include "data.nim"
include "message.nim"

type
  NodeId* = distinct uint32
  PluginId* = distinct uint32

  NodeHandle* = object
    ## Stable node reference. The slot, generation, and owner are checked
    ## together before an operation can address a system.
    id*: NodeId
    generation*: uint32
    pluginId*: PluginId

func `==`*(a, b: NodeId): bool = uint32(a) == uint32(b)
func `==`*(a, b: PluginId): bool = uint32(a) == uint32(b)

var nextPluginId = 1

proc newPluginId(): PluginId =
  let value = atomicFetchAdd(nextPluginId, 1)
  assert value > 0 and value <= int(high(uint32)), "Plugin ID space exhausted"
  PluginId(uint32(value))

type
  PluginStatus* = enum
    ## Define plugins status each representing a given state of a system, allowing his dependencies to know what is happening
    PLUGIN_OK # The plugin is working fine
    PLUGIN_ERR # The plugin encountered an error
    PLUGIN_DEPRECATED # The plugin data or state is stale
    PLUGIN_WAITING # The plugin is waiting for something
    PLUGIN_NOT_READY # The plugin is not ready to execute
    PLUGIN_OFF # The plugin is uninitialized

  PluginNode* = ref object of RootObj
    ## Represents a system in our DAG, indexed by his ID
    ## `enabled` allows you make it run or not
    ## `localthread` forces the system to execute in the current thread.
    id*:NodeId
    generation*:uint32
    pluginId*:PluginId
    enabled*,localthread*:bool
    status:PluginStatus
    lasterr:PluginException
    deps:Table[string, PluginNode]
    res:BitSet # Resources accessed by the system
    execAmount: int
    execCount: int
    lastTick*: int
    threadId: int
    plugin: Option[ptr Plugin]

  Plugin* = object
    ## Main object representing a set of system
    id*:PluginId
    idtonode*:seq[Option[PluginNode]]
    generations:seq[uint32]
    res_manager*: PResourceManager
    bus: CEventBus
    graph:DiGraph
    parallel_cache:seq[array[2, seq[int]]]
    dirty:bool

  SystemRoutine* = proc(node: PluginNode) {.closure.}

  ScheduleSegment* = object
    ## Systems in one dependency layer. Parallel segments are safe to fork;
    ## sequential segments contain systems that require the calling thread.
    nodes*: seq[NodeHandle]
    parallel*: bool

  Schedule* = object
    ## A user-built or graph-derived list of ordered execution segments.
    segments*: seq[ScheduleSegment]
    routine*: SystemRoutine

  Scheduler* = object
    ## Strategy object; both synchronous and parallel schedulers consume the
    ## same schedule representation.
    run*: proc(plugin: var Plugin, schedule: Schedule) {.closure.}

  NullPluginNode* = ref object of PluginNode

proc newPlugin*(): Plugin =
  Plugin(
    id: newPluginId(),
    idtonode: newSeq[Option[PluginNode]](0),
    generations: newSeq[uint32](0),
    res_manager: PResourceManager(),
    bus: newCEventBus(),
    graph: newGraph(0),
    parallel_cache: newSeq[array[2, seq[int]]](0),
    dirty: true
  )

func isDirty*(p: Plugin): bool = p.dirty
func getParallelCache*(p: Plugin): var seq[array[2, seq[int]]] = p.parallel_cache
func getGraph*(p: Plugin): var DiGraph = p.graph

func getStatus*(s:PluginNode): PluginStatus = s.status
proc setStatus*(s:PluginNode, st:PluginStatus) =
  s.status = st

method awake*(p:PluginNode) {.base.} = p.setStatus(PLUGIN_OK)
method isReady*(p:PluginNode): bool {.base.} = true
method update*(p:PluginNode) {.base.} = discard
method shutdown*(p:PluginNode) {.base.} = p.setStatus(PLUGIN_OFF)
method merge*(p:PluginNode, p2:PluginNode):PluginNode {.base.} = p
method getObject(p:PluginNode):RootRef {.base.} = nil
method getCapability(p:PluginNode):RootRef {.base.} = nil
func asKey*[T](t: typedesc[T]): string = $T
method asKey*(p:PluginNode):string {.base.} = asKey(p.typeof)
method increaseExecCount*(p: PluginNode, n: int) {.base.} = p.execCount += n
method getExecCount(p: PluginNode): int {.base.} = p.execCount
method getExecAmount*(p: PluginNode): int {.base.} =
  if p.execAmount == 0: 1
  else: p.execAmount
method setExecAmount*(p: PluginNode, n:int=1) {.base.} =
  p.execAmount = n

proc newNullPluginNode*():NullPluginNode =
  NullPluginNode()

include "operations.nim"
