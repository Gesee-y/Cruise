# ################################################################################################################################################## #
# ############################################################# FRAGMENT ARRAYS #################################################################### #
# ################################################################################################################################################## #

import std/[typetraits, assertions]
import ./constants, ./checks, ./sparseset, ./hibitset, ./query_filter
export constants, checks, sparseset, hibitset, query_filter
import unsafeSeqV3

{.feature: "staticContracts".}

template toSoATuple*[T](ty: typedesc[T], N: static[int] = DEFAULT_BLK_SIZE): typedesc[tuple] {.requires: N > 0, plugin: "deps/fragment"}

type
  SoAFragment*[N: static int, P: static bool, B: object] = object
    ## A single Structure-of-Arrays (SoA) fragment.
    ##
    ## A fragment represents a fixed-size block (`N`) of component data stored
    ## in SoA form. Each field of the original component type is stored as a
    ## separate array inside `data`.
    ##
    ## Type parameters:
    ## - N: Static size of the fragment (number of elements).
    ## - P: Enable/disable change tracking.
    ## - T: Tuple type holding the SoA arrays.
    ## - B: Original component (AoS) type.
    data: toSoATuple(B, N)
    ticks: array[N, uint64]

  VecFragment*[N: static int, P: static bool, B: object] = object
    ## Vector Storage
    data: array[N, B]
    ticks: array[N, uint64]

  HasAccessor[T] = concept
    func `[]`(s: Self, i: int): var T
    func `[]=`(s: var Self, i: int, v: T)

  HasIter[T] = concept
    iterator items(s: Self): T
    iterator pairs(s: Self): (int, T)

  HasTick = concept
    func setFragmentTick(v: var Self, i: int, tick: uint64)

  AllFragment*[T] = (VecFragment | SoAFragment) and HasDefault and HasTick and HasAccessor[T] and HasIter[T]

type
  FragmentArray*[N: static int, P: static bool, B: object, T, S: AllFragment[B]] = object
    ## A dynamically-sized array of data fragments.
    ##
    ## This is the main container used to store a component in SoA layout.
    ## It supports dense blocks and optional sparse blocks for partial
    ## materialization.
    ##
    ## Type parameters:
    ## - N: Block size.
    ## - P: Enable/disable change tracking.
    ## - T: Type for dense storage.
    ## - S: Type for sparse storage.
    ## - B: Original component type.
    # Sparse set to represent the dense fragment blocks
    blocks*: CSparseSet[T]
    blkTicks*: seq[uint64]
    ## Sparse set to represent the sparse blocks.
    sparse*: CSparseSet[S]
    sparseTicks*: seq[uint64]
    toSparse*: seq[int]
    ## Change tracking filter.
    changeFilter*: QueryFilter
    # Dense activation mask.
    mask: seq[uint]
    ## Active sparse indices.
    sparseMask*: HiBitSetType
    ## Recycled sparse block indices.
    freeBlocks: seq[int]
    ## Change counter tick
    tick: uint64

  ObjectTypeLayout* = object
    ## Runtime description of the fields in an SoA block and its AoS value.
    nFields*: int
    size*: int
    offsets*: seq[int]
    strides*: seq[int]
    aosOffsets*: seq[int]

  RawFragmentInterface* = object
    ## Non-owning, type-erased view over a FragmentArray's memory and layout.
    rawPointer*: pointer
    layout*: ObjectTypeLayout
    sparseLayout*: ObjectTypeLayout
    blocksPtr*: ptr RawSparseSet
    blkTicksPtr*: ptr seq[uint64]
    sparsePtr*: ptr RawSparseSet
    sparseTicksPtr*: ptr seq[uint64]
    toSparsePtr*: ptr seq[int]
    changeFilterPtr*: ptr QueryFilter
    sparseMaskPtr*: ptr HiBitSetType
    freeBlocksPtr*: ptr seq[int]
    tickPtr*: ptr uint64
    blockStride*: int
    blockDataOffset*: int
    blockSize*: int
    sparseStride*: int
    sparseDataOffset*: int
    sparseBlockSize*: int

  HasLayoutConfig*[B] = concept
    proc configureRawLayout(raw: var RawFragmentInterface, blockValue: var Self, component: var B)
    proc configureSparseRawLayout(raw: var RawFragmentInterface, blockValue: var Self, component: var B)

template toSoAFragmentTy*[T: object, N: static int, P: static bool](): untyped {.untyped, requires: N > 0.} = 
  SoAFragment[N, P, T]

template soaCastTo*[T: object, N: static int, P: static bool](obj: pointer): untyped = 
  cast[FragmentArray[N, P, T,
    SoAFragment[N, P, T],
    SoAFragment[SPARSE_BLOCK_SIZE, P, T]]](obj)

template vecCastTo*(obj: pointer, Ty: typedesc, N: static[int] = DEFAULT_BLK_SIZE,
    P: static[bool] = false): untyped {.untyped, requires: N > 0.} =
  cast[FragmentArray[N, P, Ty, VecFragment[N, P, Ty], VecFragment[UINT_BITS, P, Ty]]](obj)

template newSoAFragArr*[T: object, N: static int, P: static bool](): untyped {.untyped, requires: N > 0.} =
  var f: FragmentArray[N, P, T,
    SoAFragment[N, P, T],
    SoAFragment[SPARSE_BLOCK_SIZE, P, T]]
  f = initFragArr[N, P, T,
    SoAFragment[N, P, T],
    SoAFragment[SPARSE_BLOCK_SIZE, P, T]]()
  f

template newSoAFragArr*[T: object](ty: typedesc[T], N: static[int] = DEFAULT_BLK_SIZE,
    P: static[bool] = false): untyped {.untyped, requires: N > 0.} =
  newSoAFragArr[T, N, P]()


template data*[N: static int, P: static bool, B: object](b: SoAFragment[N, P, B]): var toSoATuple(B, N) = b.data
template data*[N: static int, P: static bool, B: object](b: VecFragment[N, P, B]): var array[N, B] = b.data
template ticks*[N: static int, P: static bool, B: object](b: SoAFragment[N, P, B]): var array[N, uint64] = b.ticks
template ticks*[N: static int, P: static bool, B: object](b: VecFragment[N, P, B]): var array[N, uint64] = b.ticks

func setFragmentTick*[N: static int, P: static bool, B: object](
    b: var SoAFragment[N, P, B], i: int, tick: uint64) =
  # Caller has no way to check this, so it must ensure this assumption hold
  {.assume: i >= 0 and i < b.ticks.len.}
  b.ticks[i] = tick

func setFragmentTick*[N: static int, P: static bool, B: object](
    b: var VecFragment[N, P, B], i: int, tick: uint64) =
  # Caller has no way to check this, so it must ensure this assumption hold
  {.assume: i >= 0 and i < b.ticks.len.}
  b.ticks[i] = tick

proc rawAddress(p: pointer, byteOffset: int): pointer {.inline.} =
  cast[pointer](cast[uint](p) + byteOffset.uint)

{.push: untyped.}
func makeObjectTypeLayout[T: tuple, B: object](columns: var T, value: var B,
    blockSize: int): ObjectTypeLayout {.requires: blockSize >= 0.} =
  result = ObjectTypeLayout(size: sizeof(B))
  let columnsBase = cast[uint](addr columns)
  for name, column in fieldPairs(columns):
    result.offsets.add((cast[uint](unsafeAddr column) - columnsBase).int)
    result.strides.add(sizeof(column) div blockSize)
  let valueBase = cast[uint](addr value)
  for name, field in fieldPairs(value):
    result.aosOffsets.add((cast[uint](unsafeAddr field) - valueBase).int)
  result.nFields = result.offsets.len

func makeAoSTypeLayout[B: object](blockSize: int): ObjectTypeLayout =
  result.nFields = 1
  result.size = sizeof(B)
  result.offsets = @[0]
  result.strides = @[sizeof(B)]
  result.aosOffsets = @[0]

func configureRawLayout*[N: static int, P: static bool, B: object](
    raw: var RawFragmentInterface, blockValue: var SoAFragment[N, P, B],
    component: var B) =
  raw.layout = makeObjectTypeLayout(blockValue.data, component, N)
  raw.blockStride = sizeof(SoAFragment[N, P, B])
  raw.blockDataOffset = (cast[uint](addr blockValue.data) -
    cast[uint](addr blockValue)).int

func configureSparseRawLayout*[Slen: static int, P: static bool, B: object](
    raw: var RawFragmentInterface, sparseValue: var SoAFragment[Slen, P, B],
    component: var B) =
  raw.sparseLayout = makeObjectTypeLayout(sparseValue.data, component, Slen)
  raw.sparseStride = sizeof(SoAFragment[Slen, P, B])
  raw.sparseDataOffset = (cast[uint](addr sparseValue.data) -
    cast[uint](addr sparseValue)).int
{.pop.}

func configureRawLayout*[N: static int, P: static bool, B: object](
    raw: var RawFragmentInterface, blockValue: var VecFragment[N, P, B],
    component: var B) =
  raw.layout = makeAoSTypeLayout[B](N)
  raw.blockStride = sizeof(VecFragment[N, P, B])
  raw.blockDataOffset = (cast[uint](addr blockValue.data) -
    cast[uint](addr blockValue)).int

func configureSparseRawLayout*[Slen: static int, P: static bool, B: object](
    raw: var RawFragmentInterface, sparseValue: var VecFragment[Slen, P, B],
    component: var B) =
  raw.sparseLayout = makeAoSTypeLayout[B](Slen)
  raw.sparseStride = sizeof(VecFragment[Slen, P, B])
  raw.sparseDataOffset = (cast[uint](addr sparseValue.data) -
    cast[uint](addr sparseValue)).int

func getRawInterface*[N: static[int], P: static[bool], B: object and HasDefault, T, S: AllFragment[B] and HasLayoutConfig](
    f: var FragmentArray[N, P, B, T, S]): RawFragmentInterface =
  ## Build a type-erased view over a FragmentArray without function pointers.
  when not supportsCopyMem(B):
    {.error: "raw fragment operations require a bitwise-copyable component type".}
  result = RawFragmentInterface(
    rawPointer: cast[pointer](addr f),
    blocksPtr: cast[ptr RawSparseSet](addr f.blocks),
    blkTicksPtr: addr f.blkTicks,
    sparsePtr: cast[ptr RawSparseSet](addr f.sparse),
    sparseTicksPtr: addr f.sparseTicks,
    toSparsePtr: addr f.toSparse,
    changeFilterPtr: addr f.changeFilter,
    sparseMaskPtr: addr f.sparseMask,
    freeBlocksPtr: addr f.freeBlocks,
    tickPtr: addr f.tick,
    blockSize: N,
    sparseBlockSize: UINT_BITS
  )
  var component = default(B)
  var blockValue = default(T)
  var sparseValue = default(S)
  result.configureRawLayout(blockValue, component)
  result.configureSparseRawLayout(sparseValue, component)

func getBlockRaw(s: RawSparseSet, blockId, stride, offset: int): pointer {.inline, 
    requires: blockId >= 0 and stride >= 0 and offset >= 0.} =
  {.cast(noSideEffect).}:
    # Can't be proved at call site because of pointers
    # Used runtime assert as guards 
    {.assume: blockId < s.sparse.len.}
    return rawAddress(s.getDensePtrRaw(blockId, stride), offset)

func getBlock*(raw: RawFragmentInterface, blockId: int): pointer {.inline, requires: blockId >= 0.} =
  # We are unable to know this at compile time since it goes through pointers deref
  # So we place an `assert` to check at runtime and assume afterward it's true
  assert blockId < raw.blocksPtr[].sparse.len, "Dense block access is out of bounds"
  getBlockRaw(raw.blocksPtr[], blockId, max(0, raw.blockStride), max(0, raw.blockDataOffset))

func getSparseBlock*(raw: RawFragmentInterface, physIdx: int): pointer {.inline, requires: physIdx >= 0.} =
  assert physIdx < raw.sparsePtr[].sparse.len, "Sparse block access is out of bounds"
  getBlockRaw(raw.sparsePtr[], physIdx, max(0, raw.sparseStride), max(0, raw.sparseDataOffset))

proc copySlotBetween*(dstLayout: ObjectTypeLayout, dst: pointer, dstIndex: int,
    srcLayout: ObjectTypeLayout, src: pointer, srcIndex: int) {.inline, requires: dstIndex >= 0 and srcIndex >= 0.} =
  let n = min(dstLayout.nFields, min(dstLayout.strides.len, min(dstLayout.offsets.len, srcLayout.offsets.len)))
  for field in 0 ..< n:
    let stride = dstLayout.strides[field]
    copyMem(rawAddress(dst, dstLayout.offsets[field] + dstIndex * stride),
      rawAddress(src, srcLayout.offsets[field] + srcIndex * stride), stride)

proc copySlotDenseDense*(layout: ObjectTypeLayout, dst, src: pointer,
    dstIndex, srcIndex: int) {.inline, requires: dstIndex >= 0 and srcIndex >= 0.} =
  copySlotBetween(layout, dst, dstIndex, layout, src, srcIndex)

proc writeAosToDense*(layout: ObjectTypeLayout, dst: pointer, index: int,
    src: pointer) {.requires: index >= 0.} =
  let n = min(layout.nFields, min(layout.strides.len, min(layout.offsets.len, layout.aosOffsets.len)))
  for field in 0 ..< n:
    let stride = layout.strides[field]
    copyMem(rawAddress(dst, layout.offsets[field] + index * stride),
      rawAddress(src, layout.aosOffsets[field]), stride)

proc readAosFromDense*(layout: ObjectTypeLayout, dst: pointer, src: pointer,
    index: int) {.requires: index >= 0.} =
  let n = min(layout.nFields, min(layout.strides.len, min(layout.offsets.len, layout.aosOffsets.len)))
  for field in 0 ..< n:
    let stride = layout.strides[field]
    copyMem(rawAddress(dst, layout.aosOffsets[field]),
      rawAddress(src, layout.offsets[field] + index * stride), stride)

proc resize*(raw: RawFragmentInterface, n: int) {.requires: n >= 0.} =
  check(n >= 0, "Can't resize to negative size. Got " & $n)
  if n >= 0 and n <= MAX_SIZE and raw.blockStride >= 0:
    raw.blocksPtr[].setLenRaw(n, raw.blockStride)
    raw.blkTicksPtr[].setLen(n)

proc newBlockAt*(raw: RawFragmentInterface, i: int) {.requires: i >= 0.} =
  check(i >= 0, "newBlockAt: block index cannot be negative (got " & $i & ").")
  checkWarn(i < 65535,
    "newBlockAt: block index=" & $i & " is unusually large.")
  if i >= 0 and i < MAX_SIZE and raw.blockStride >= 0:
    raw.blocksPtr[].ensureSlotZeroed(i, raw.blockStride)
    if i >= raw.blkTicksPtr[].len:
      raw.blkTicksPtr[].setLen(i + 1)

proc ensureSparseBlockImpl(toSparse: var seq[int], freeBlocks: var seq[int],
    sparseTicks: var seq[uint64], sparse: var RawSparseSet,
    sparseMask: var HiBitSetType, i: int, m: uint, sparseStride: int) =
  if i >= 0:
    if i >= toSparse.len:
      toSparse.setLen(i + 1)
    if i < toSparse.len and toSparse[i] == 0:
      var val: int
      if freeBlocks.len > 0:
        val = freeBlocks.pop()
      else:
        val = sparseTicks.len + 1
        sparseTicks.setLen(sparseTicks.len + 1)
      if i < toSparse.len:
        toSparse[i] = val
      let physIdx = val - 1
      if physIdx >= 0 and physIdx < MAX_SIZE and sparseStride >= 0:
        sparse.ensureSlotZeroed(physIdx, sparseStride)
    sparseMask.setL0Block(i, m.BitBlock)

proc newSparseBlock*(raw: RawFragmentInterface, offset: int, m: uint) =
  let i = offset shr BIT_DIVIDER
  ensureSparseBlockImpl(raw.toSparsePtr[], raw.freeBlocksPtr[],
    raw.sparseTicksPtr[], raw.sparsePtr[], raw.sparseMaskPtr[],
    i, m, raw.sparseStride)

proc newSparseBlocks*(raw: RawFragmentInterface, offset: int, masks: openArray[uint]) =
  var i = offset shr BIT_DIVIDER
  for m in masks:
    ensureSparseBlockImpl(raw.toSparsePtr[], raw.freeBlocksPtr[],
      raw.sparseTicksPtr[], raw.sparsePtr[], raw.sparseMaskPtr[],
      i, m, raw.sparseStride)
    inc i

proc freeSparseBlockImpl(toSparse: var seq[int], freeBlocks: var seq[int],
    sparse: var RawSparseSet, sparseMask: var HiBitSetType,
    i, sparseStride: int) =
  if i >= 0 and i < toSparse.len and toSparse[i] != 0:
    let val = toSparse[i]
    toSparse[i] = 0
    freeBlocks.add(val)
    let physIdx = val - 1
    if physIdx >= 0 and physIdx < MAX_SIZE and sparseStride >= 0:
      sparse.unsetRaw(physIdx, sparseStride)
    sparseMask.setL0Block(i, 0'u.BitBlock)

proc freeSparseBlock*(raw: RawFragmentInterface, i: int) =
  freeSparseBlockImpl(raw.toSparsePtr[], raw.freeBlocksPtr[],
    raw.sparsePtr[], raw.sparseMaskPtr[], i, raw.sparseStride)

proc hasSparseSlot(toSparse: seq[int], bid: int): bool {.inline.} =
  if bid >= 0 and bid < toSparse.len:
    return toSparse[bid] != 0
  false

proc activateSparseBit*(raw: RawFragmentInterface, id: EntityId) =
  let bid = id.blockId.int
  let idx = id.toSparseIdx.int

  assert idx >= 0, "Index wrapped during sparse bit activation, got: " & $id & " which became " & $idx
  {.assume: idx >= 0.}
  if not hasSparseSlot(raw.toSparsePtr[], bid):
    raw.newSparseBlock(idx, 0'u)

  raw.sparseMaskPtr[].set(idx)

proc activateSparseBit*(raw: RawFragmentInterface, idxs: openArray[EntityId]) =
  var linIdxs = newSeqOfCap[uint](idxs.len)
  for id in idxs:
    let bid = id.blockId.int
    let lin = id.toSparseIdx
    if not hasSparseSlot(raw.toSparsePtr[], bid):
      raw.newSparseBlock(lin.int, 0'u)
    linIdxs.add(lin)
  raw.sparseMaskPtr[].setBatch(linIdxs)

proc deactivateSparseBit*(raw: RawFragmentInterface, id: EntityId) =
  let idx = id.toSparseIdx.int

  assert idx >= 0, "Index wrapped during sparse bit deactivation, got: " & $id & " which became " & $idx
  {.assume: idx >= 0.}
  raw.sparseMaskPtr[].unset(idx)
  let bid = id.blockId.int
  if raw.sparseMaskPtr[].getL0(bid) == 0'u.BitBlock:
    raw.freeSparseBlock(bid)

proc deactivateSparseBit*(raw: RawFragmentInterface, idxs: openArray[EntityId]) =
  var linIdxs = newSeqOfCap[uint](idxs.len)
  for id in idxs:
    linIdxs.add(id.toSparseIdx)
  raw.sparseMaskPtr[].unsetBatch(linIdxs)
  for id in idxs:
    let bid = id.blockId.int
    assert bid >= 0, "Index wrapped during sparse bit deactivation, got: " & $id
    {.assume: bid >= 0.}

    if raw.sparseMaskPtr[].hasL0(bid) and raw.sparseMaskPtr[].getL0(bid) == 0'u.BitBlock:
      raw.freeSparseBlock(bid)

proc getSparsePhysIdx(toSparse: seq[int], sbid: int): int {.inline, requires: sbid >= 0.} =
  {.assume: sbid < toSparse.len.}
  return toSparse[sbid] - 1

proc overrideVals*(raw: RawFragmentInterface, dst, src: EntityId) =
  let dstBlock = dst.blockId.int
  let dstIndex = dst.slotIndex.int
  let srcBlock = src.blockId.int
  let srcIndex = src.slotIndex.int
  let dstPtr = raw.getBlock(dstBlock)
  let srcPtr = raw.getBlock(srcBlock)
  raw.layout.copySlotDenseDense(dstPtr, srcPtr, dstIndex, srcIndex)

proc overrideDS*(raw: RawFragmentInterface, dst, src: EntityId) =
  ## Copy from sparse slot `src` to dense slot `dst` using the shared EntityId layout.
  let dstBlock = dst.blockId.int
  let dstIndex = dst.slotIndex.int
  let sbid = src.blockId.int
  let si = src.slotIndex.int
  {.assume: sbid >= 0.} # src is an allocated sparse EntityId, can only be greater than 0
  let physIdx = getSparsePhysIdx(raw.toSparsePtr[], sbid)
  assert physIdx >= 0, "Failed to get sparse block for override between dense and sparse entity."
  {.assume: physIdx >= 0.}

  let dstPtr = raw.getBlock(dstBlock)
  let srcPtr = raw.getSparseBlock(physIdx)
  copySlotBetween(raw.layout, dstPtr, dstIndex,
    raw.sparseLayout, srcPtr, si)

proc overrideSD*(raw: RawFragmentInterface, dst, src: EntityId) =
  ## Copy from dense slot `src` to sparse slot `dst` using the shared EntityId layout.
  let srcBlock = src.blockId.int
  let srcIndex = src.slotIndex.int
  let sbid = dst.blockId.int
  let si = dst.slotIndex.int
  {.assume: sbid >= 0.} # dst is an allocated sparse EntityId
  let physIdx = getSparsePhysIdx(raw.toSparsePtr[], sbid)
  assert physIdx >= 0, "Failed to get sparse block for override between sparse and dense entity."
  {.assume: physIdx >= 0.}
  let dstPtr = raw.getSparseBlock(physIdx)
  let srcPtr = raw.getBlock(srcBlock)
  copySlotBetween(raw.sparseLayout, dstPtr, si,
    raw.layout, srcPtr, srcIndex)

proc overrideValsBatch*(raw: RawFragmentInterface, ids: openArray[EntityId],
    swapIds, addIds: openArray[EntityId]) =
  assert ids.len == swapIds.len and ids.len == addIds.len
  for i in 0 ..< ids.len:
    # Loop bound 0 ..< ids.len and equal-length precondition guarantee valid indices
    {.assume: i >= 0 and i < ids.len and i < swapIds.len and i < addIds.len.}
    raw.overrideVals(addIds[i], ids[i])
    raw.overrideVals(ids[i], swapIds[i])

proc getChangeMask*(raw: RawFragmentInterface): ptr QueryFilter {.inline.} =
  raw.changeFilterPtr

proc getSparseMask*(raw: RawFragmentInterface): ptr HiBitSetType {.inline.} =
  raw.sparseMaskPtr

proc clearDenseChanges*(raw: RawFragmentInterface) {.inline.} =
  raw.changeFilterPtr[].dLayer.clear()

proc clearSparseChanges*(raw: RawFragmentInterface) {.inline.} =
  raw.changeFilterPtr[].sLayer.clear()

proc zeroTicks(ticks: var seq[uint64]) =
  for i in 0 ..< ticks.len:
    ticks[i] = 0

proc clear*(raw: RawFragmentInterface) =
  raw.clearDenseChanges()
  raw.clearSparseChanges()
  zeroTicks(raw.blkTicksPtr[])
  raw.blocksPtr[].clearRaw()
  raw.sparsePtr[].clearRaw()
  raw.toSparsePtr[].setLen(0)
  raw.freeBlocksPtr[].setLen(0)
  raw.sparseMaskPtr[].clear()
  raw.tickPtr[] = 0

proc initFragArr*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](): FragmentArray[N, P, B, T, S] =
  result = FragmentArray[N, P, B, T, S](
    blocks: initCSparseSet[T](),
    blkTicks: @[],
    sparse: initCSparseSet[S](),
    sparseTicks: @[],
    toSparse: newSeqOfCap[int](INITIAL_SPARSE_SIZE * UINT_BITS),
    changeFilter: newQueryFilter(),
    mask: @[],
    sparseMask: newHiBitSet(INITIAL_SPARSE_SIZE),
    freeBlocks: @[],
    tick: 0)

# ################################################################################################################################################## #
# ############################################################## OPERATIONS ######################################################################## #
# ################################################################################################################################################## #

when not IS_NIM3:
  macro toObject(Ty: typedesc, c, idx: untyped): untyped =
    let componentType = Ty.getTypeInst[1]
    let fields = Ty.getType[1].getType[2]
    result = newNimNode(nnkObjConstr)
    result.add(componentType)
    for field in fields:
      result.add(newTree(nnkExprColonExpr, ident(field.strVal),
        newTree(nnkBracketExpr, newDotExpr(c, ident(field.strVal)), idx)))

  template toObjectParam(Ty, c, idx: untyped): untyped = toObject(Ty, c, idx)

  macro toObjectMod(Ty: typedesc, c, idx, value: untyped): untyped =
    let fields = Ty.getType[1].getType[2]
    result = newStmtList()
    for field in fields:
      result.add(newTree(nnkAsgn,
        newTree(nnkBracketExpr, newDotExpr(c, ident(field.strVal)), idx),
        newDotExpr(value, ident(field.strVal))))

else:
  template toObject*[T: object, C: tuple, I: uint](Ty: typedesc[T],
      c: C, idx: I): untyped {.plugin: "deps/object".}

  template toObjectParam*[T: object, C: tuple, I: uint](Ty: typedesc[T],
      c: C, idx: I): untyped {.plugin: "deps/object".}

  template toObjectParam*[T: object, N: static[int], I: uint](Ty: typedesc[T],
      c: array[N, T], idx: I): untyped = c[idx]

  template toObjectMod*[T: object, C: tuple, I: uint](Ty: typedesc[T],
      c: var C, idx: I, value: T) {.plugin: "deps/object".}

template getDenseMeta*(i: uint): (uint, uint) =
  let packed = i.uint
  (packed shr ID_SHIFT, packed and ID_MASK.uint)

template getFragmentMeta[N: static int](i: uint): (int, int) =
  let linearIndex = i.int
  (linearIndex div N, linearIndex mod N)

template toIdx*(i: uint): uint =
  ## Convert a packed (block,index) ID into a linear index.
  let (bid, id) = i.getDenseMeta
  id+bid*DEFAULT_BLK_SIZE.uint

template swapVals(b: untyped, i, j: SomeInteger) =
  ## Swap two values inside a buffer.
  let tmp = b[i.uint]
  b[i.uint] = b[j.uint]
  b[j.uint] = tmp

proc overrideVals*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](
    b: var FragmentArray[N, P, B, T, S], dst, src: int)  =
  let value = b[src.uint]
  b[dst.uint] = value

template overrideVals[N: static int, P: static bool, B: object](b: var SoAFragment[N, P, B], i, j: int) =
  ## Override one value with a type-erased copy where permitted.
  let value = b[j]
  b[i] = value

proc overrideValsBatch*[N: static[int], P: static[bool], B: object and HasDefault, T, S: AllFragment[B] and HasLayoutConfig](f: var FragmentArray[N, P, B, T, S],
    ids, swapIds, addIds: seq[EntityId]) =
  assert ids.len == swapIds.len and ids.len == addIds.len
  when supportsCopyMem(B):
    f.getRawInterface().overrideValsBatch(ids, swapIds, addIds)
  else:
    for i in 0 ..< ids.len:
      let incoming = f[ids[i]]
      let displaced = f[swapIds[i]]
      f[addIds[i]] = incoming
      f[ids[i]] = displaced

template overrideVals*(f, archId, ents, ids, toSwap, toAdd: untyped) =
  ## Redirect to the aggressive batch macro.
  f.overrideValsBatch(ids, toSwap, toAdd)

func setChanged*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S], id: uint) =
  ## Mark a dense block as modified.
  let (bid, i) = getFragmentMeta[N](id)

  f.tick += 1

  # Only called from a previously checked index access, so assumed to be correct
  {.assume: bid >= 0 and bid < f.blkTicks.len.}
  f.blkTicks[bid] = f.tick
  {.assume: bid >= 0 and bid < f.blocks.sparse.len.}
  f.blocks[bid].setFragmentTick(i, f.tick)
  f.changeFilter.dSet(bid * N + i)

func setChangedSparse*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S], id: uint) =
  ## Mark a sparse entry as modified.
  let sbid = (id shr BIT_DIVIDER.uint).int
  let si = id and BIT_REMAINDER.uint
  {.assume: sbid >= 0 and sbid < f.toSparse.len.}
  let physIdx = f.toSparse[sbid] - 1

  f.tick += 1
  {.assume: physIdx >= 0 and physIdx < f.sparseTicks.len.}
  f.sparseTicks[physIdx] = f.tick
  {.assume: physIdx >= 0 and physIdx < f.sparse.sparse.len.}
  f.sparse[physIdx].setFragmentTick(si.int, f.tick)
  f.changeFilter.sSet(id.int)

template getDenseBlock*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S], block_id: int): untyped = f.blocks[block_id]
template getSparseBlock*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S], block_id: int): untyped = f.sparse[block_id]
template getDenseField*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S], block_id: int, f0: untyped): untyped {.untyped.} =
  ## Return a pointer to the column of data in dense storage of the field for a given block id
  ## Example
  ## ```nim
  ## var data = f.getDenseField(bid, x) # Get the columns of x data
  ## ```
  addr f.getDenseBlock(block_id).data.f0
template getSparseField*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S], block_id: int,
    f0: untyped): untyped {.untyped.} =
  ## Return a pointer to the column of data in sparse storage of the field for a given block id
  ## Example
  ## ```nim
  ## var data = f.getSparseField(bid, x) # Get the columns of x data
  ## ```
  addr f.getSparseBlock(block_id).data.f0
template getBlockTick[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S],
    block_id: SomeInteger): uint64 = f.blkTicks[block_id.uint]
template getSparseTick[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S],
    block_id: SomeInteger): uint64 = f.sparseTicks[block_id.uint]

template getDataType*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S]): typedesc[B] =
  ## Return the AoS component type stored in this array.
  B

proc newSparseBlock*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S],
    offset: int, m: uint) =
  ## Allocate or update a sparse block covering a given offset.
  var i = offset shr BIT_DIVIDER

  if i >= f.toSparse.len:
    f.toSparse.setLen(i+1)

  if f.toSparse[i] == 0:
    if f.freeBlocks.len > 0:
      f.toSparse[i] = f.freeBlocks.pop()
    else:
      f.toSparse[i] = f.sparseTicks.len+1
      f.sparseTicks.setLen(f.sparseTicks.len+1)
    f.sparse[f.toSparse[i]-1] = default(S)

  f.sparseMask.setL0Block(i.int, m.BitBlock)

proc newSparseBlocks*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S],
    offset: int, masks: seq[uint]) =
  ## Allocate multiple sparse blocks at once.
  let base = offset shr BIT_DIVIDER

  for c in 0..<masks.len:
    let m = masks[c]
    let i = base + c

    if i >= f.toSparse.len:
      f.toSparse.setLen(i+1)

    if f.toSparse[i] == 0:
      if f.freeBlocks.len > 0:
        f.toSparse[i] = f.freeBlocks.pop()
      else:
        f.toSparse[i] = f.sparseTicks.len+1
        f.sparseTicks.setLen(f.sparseTicks.len+1)
      f.sparse[f.toSparse[i]-1] = default(S)

    f.sparseMask.setL0Block(i.int, m.BitBlock)

proc freeSparseBlock*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S], i: int) =
  ## Free a sparse block and recycle its index for future use.
  if i < f.toSparse.len and f.toSparse[i] != 0:
    f.freeBlocks.add(f.toSparse[i])
    f.sparse.unset(f.toSparse[i]-1)
    f.toSparse[i] = 0
    f.sparseMask.setL0Block(i, 0'u.BitBlock)

proc newBlockAt*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S], i: int) =
  ## Allocate a new dense block at a specific index with exponential growth.
  check(i >= 0,
    "newBlockAt: block index cannot be negative (got " & $i & ").")
  checkWarn(i < 65535,
    "newBlockAt: block index=" & $i & " is unusually large. " &
    "Verify entity IDs are not corrupted; large indices waste memory.")
  f.blocks[i] = default(T)
  if i >= f.blkTicks.len:
    f.blkTicks.setLen(i+1)

func getBlockId*(i: uint): uint =
  ## Compute the block index for a linear index.
  return (i.uint shr ID_SHIFT.uint)

func getIdInBlock*(i: uint): uint =
  return i.uint and ID_MASK.uint

template getBlock*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S],
    i: uint): untyped =
  ## Get the dense block from a packed ID.
  f.blocks[getBlockId(i).int]

template activateSparseBit*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S], i: uint) =
  ## Mark a sparse index as active.
  let bid = i.uint shr BIT_DIVIDER.uint
  if bid.int >= f.toSparse.len or f.toSparse[bid] == 0:
    f.newSparseBlock(i.int, 0'u)
  f.sparseMask.set(i.int)

template activateSparseBit*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S],
    idxs: seq[uint]) =
  ## Mark multiple sparse indices as active.
  ## Optimized to allocate blocks first then set bits in batch.
  for i in idxs:
    let bid = i shr BIT_DIVIDER
    if bid.int >= f.toSparse.len or f.toSparse[bid] == 0:
      f.newSparseBlock(i.int, 0'u)
  f.sparseMask.setBatch(@idxs)

template deactivateSparseBit*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S], i: uint) =
  ## Deactivate a sparse index.
  f.sparseMask.unset(i.int)
  let bid = i.int shr BIT_DIVIDER
  if f.sparseMask.getL0(bid) == 0'u.BitBlock:
    f.freeSparseBlock(bid)


proc deactivateSparseBit*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S],
    idxs: seq[uint]) =
  ## Deactivate multiple sparse indices.
  f.sparseMask.unsetBatch(@idxs)
  # Check and free blocks that became empty
  for i in idxs:
    let bid = i.int shr BIT_DIVIDER
    if f.sparseMask.hasL0(bid) and f.sparseMask.getL0(bid) == 0'u.BitBlock:
      f.freeSparseBlock(bid)

{.push: untyped.}
func `[]=`*[N: static int, P: static bool, B: object](blk: var SoAFragment[N, P, B], i: int, v: B) {.requires: i >= 0 and i < N.} =
  ## Write a value into a fragment slot.
  toObjectMod(B, blk.data, i.uint, v)

func `[]`*[N: static int, P: static bool, B: object](blk: SoAFragment[N, P, B], i: int): B {.requires: i >= 0 and i < N.} =
  ## Read a value from a fragment slot.
  toObject(B, blk.data, i.uint)
{.pop.}

func `[]=`*[N: static int, P: static bool, B: object](blk: var VecFragment[N, P, B], i: int, v: B) {.requires: i < N.} =
  ## Write a value into a fragment slot.
  blk.data[i] = v

func `[]`*[N: static int, P: static bool, B: object](blk: VecFragment[N, P,B], i: int): B {.requires: i < N.} =
  ## Read a value from a fragment slot.
  blk.data[i]

func `[]`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S],
    i: EntityId): B =
  ## Read a value using a packed `EntityId`.
  let blk = i.blockId.int
  let idx = i.slotIndex.int

  check(f.blocks.contains(blk), "Invalid access. " & $blk &
      "is out of bound. The component only has " & $(f.blocks.len) & "blocks")
  # Caller accesses a live EntityId whose block was allocated in `f.blocks` and slot < N
  # Also it's checked at runtime just to be sure
  {.assume: blk >= 0 and blk < f.blocks.sparseLen and idx >= 0 and idx < N.}
  f.blocks[blk][idx]

func `[]=`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S], i: EntityId, v: B) =
  ## Write a value using a packed `EntityId`.
  let blk = i.blockId.int
  let idx = i.slotIndex.int

  check(f.blocks.contains(blk), "Invalid access. Trying to access missing block at " & $blk)

  when P: setChanged(f, i.toDenseIdx)
  # Caller writes to a live EntityId whose block was allocated in `f.blocks` and slot < N
  {.assume: blk >= 0 and blk < f.blocks.sparseLen and idx >= 0 and idx < N.}
  f.blocks[blk][idx] = v

func `[]`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S],
    i: uint): B =
  ## Read a value using a packed (block,index) ID.
  let (blk, idx) = getFragmentMeta[N](i)

  check(f.blocks.contains(blk), "Invalid access. " & $blk &
      "is out of bound. The component only has " & $(f.blocks.len) & "blocks")
  f.blocks[blk][idx]

func `[]=`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S], i: uint, v: B) =
  ## Write a value using a packed (block,index) ID.
  let (blk, idx) = getFragmentMeta[N](i)

  check(f.blocks.contains(blk), "Invalid access. Trying to access missing block at " & $blk)

  when P: setChanged(f, i)
  f.blocks[blk][idx] = v

template len[N: static int, P: static bool, B: object](blk: SoAFragment[N, P, B]): int =
  ## Return the capacity of a fragment.
  N
iterator items*[N: static int, P: static bool, B: object](blk: SoAFragment[N, P, B]): B =
  ## Iterate over all values in a fragment.
  for i in 0..<N:
    yield blk[i]

iterator items*[N: static int, P: static bool, B: object](blk: VecFragment[N, P, B]): B =
  ## Iterate over all values in a fragment.
  for i in 0..<N:
    yield blk[i]

iterator pairs*[N: static int, P: static bool, B: object](blk: SoAFragment[N, P, B]): (int, B) =
  ## Iterate over (index, value) pairs in a fragment.
  for i in 0..<N:
    yield (i, blk[i])

iterator pairs*[N: static int, P: static bool, B: object](blk: VecFragment[N, P, B]): (int, B) =
  ## Iterate over (index, value) pairs in a fragment.
  for i in 0..<N:
    yield (i, blk[i])

iterator items*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S]): B =
  ## Iterate over all values in the fragment array.
  for blk in f.blocks:
    for d in blk:
      yield d

iterator pairs*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N, P, B, T, S]): (int, B) =
  ## Iterate over (global index, value) pairs.
  var j = 0
  for blk in f.blocks:
    for i in 0..<N:
      yield (i+j*N, blk[i])

proc clearDenseChanges*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S]) =
  ## Clear all dense change tracking state.
  f.changeFilter.dLayer.clear()

proc clearSparseChanges*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S]) =
  ## Clear all sparse change tracking state.
  f.changeFilter.sLayer.clear()

proc clear*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N, P, B, T, S]) =
  f.clearDenseChanges()
  f.clearSparseChanges()

  for i in 0..<f.blkTicks.len:
    f.blkTicks[i] = 0

  for b in f.blocks.mitems:
    b = default(T)

  for b in f.sparse.mitems:
    b = default(S)

  f.sparse.clear()
  f.toSparse.setLen(0)
  f.freeBlocks.setLen(0)
  f.sparseMask.clear()
  f.tick = 0

proc newVecFragArr*[N: static int, P: static bool, T: object](): FragmentArray[N, P, T, VecFragment[N,P,T], VecFragment[UINT_BITS,P,T]] =
  result = initFragArr[N, P, T, VecFragment[N, P, T], VecFragment[UINT_BITS, P, T]]()
