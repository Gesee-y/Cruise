# ################################################################################################################################################## #
# ############################################################# FRAGMENT ARRAYS #################################################################### #
# ################################################################################################################################################## #

import std/[typetraits, assertions]
import ./constants, ./checks, ./sparseset, ./hibitset, ./query_filter
export constants, checks, sparseset, hibitset, query_filter
when not IS_NIM3:
  import std/macros
when defined(nimony):
  import unsafeSeqV3
else:
  import unsafeSeqV2

type
  SoAFragment*[N: static int, P: static bool, T: tuple, B: object] = object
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
    data: T
    ticks: array[N, uint64]

  VecFragment*[N: static int, P: static bool, B: object] = object
    ## Vector Storage
    data: array[N, B]
    ticks: array[N, uint64]

  HasTick = concept
    func setFragmentTick(v: var Self, i: int, tick: uint64)

  AllFragment* = (VecFragment | SoAFragment) and HasDefault and HasTick

type
  FragmentArray*[N: static int, P: static bool, T, S: AllFragment, B: object] = object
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

  HasLayoutConfig[B] = concept
    proc configureRawLayout(raw: var RawFragmentInterface, blockValue: var Self, component: var B)
    proc configureSparseRawLayout(raw: var RawFragmentInterface, blockValue: var Self, component: var B)

template data*[N: static int, P: static bool, T: tuple, B: object](b: SoAFragment[N, P, T, B]): var T = b.data
template data*[N: static int, P: static bool, B: object](b: VecFragment[N, P, B]): var array[N, B] = b.data
template ticks*[N: static int, P: static bool, T: tuple, B: object](b: SoAFragment[N, P, T, B]): var array[N, uint64] = b.ticks
template ticks*[N: static int, P: static bool, B: object](b: VecFragment[N, P, B]): var array[N, uint64] = b.ticks

func setFragmentTick*[N: static int, P: static bool, T: tuple, B: object](
    b: var SoAFragment[N, P, T, B], i: int, tick: uint64) =
  b.ticks[i] = tick

func setFragmentTick*[N: static int, P: static bool, B: object](
    b: var VecFragment[N, P, B], i: int, tick: uint64) =
  b.ticks[i] = tick
proc rawAddress(p: pointer, byteOffset: int): pointer {.inline.} =
  cast[pointer](cast[uint](p) + byteOffset.uint)

proc makeObjectTypeLayout[T: tuple, B: object](columns: var T, value: var B,
    blockSize: int): ObjectTypeLayout =
  result = ObjectTypeLayout(size: sizeof(B))
  let columnsBase = cast[uint](addr columns)
  for name, column in fieldPairs(columns):
    result.offsets.add((cast[uint](unsafeAddr column) - columnsBase).int)
    result.strides.add(sizeof(column) div blockSize)
  let valueBase = cast[uint](addr value)
  for name, field in fieldPairs(value):
    result.aosOffsets.add((cast[uint](unsafeAddr field) - valueBase).int)
  result.nFields = result.offsets.len

proc makeAoSTypeLayout[B: object](blockSize: int): ObjectTypeLayout =
  result.nFields = 1
  result.size = sizeof(B)
  result.offsets = @[0]
  result.strides = @[sizeof(B)]
  result.aosOffsets = @[0]

proc configureRawLayout[N: static int, P: static bool, T: tuple, B: object](
    raw: var RawFragmentInterface, blockValue: var SoAFragment[N, P, T, B],
    component: var B) =
  raw.layout = makeObjectTypeLayout(blockValue.data, component, N)
  raw.blockStride = sizeof(SoAFragment[N, P, T, B])
  raw.blockDataOffset = (cast[uint](addr blockValue.data) -
    cast[uint](addr blockValue)).int

proc configureRawLayout[N: static int, P: static bool, B: object](
    raw: var RawFragmentInterface, blockValue: var VecFragment[N, P, B],
    component: var B) =
  raw.layout = makeAoSTypeLayout[B](N)
  raw.blockStride = sizeof(VecFragment[N, P, B])
  raw.blockDataOffset = (cast[uint](addr blockValue.data) -
    cast[uint](addr blockValue)).int

proc configureSparseRawLayout[Slen: static int, P: static bool, T: tuple, B: object](
    raw: var RawFragmentInterface, sparseValue: var SoAFragment[Slen, P, T, B],
    component: var B) =
  raw.sparseLayout = makeObjectTypeLayout(sparseValue.data, component, Slen)
  raw.sparseStride = sizeof(SoAFragment[Slen, P, T, B])
  raw.sparseDataOffset = (cast[uint](addr sparseValue.data) -
    cast[uint](addr sparseValue)).int

proc configureSparseRawLayout[Slen: static int, P: static bool, B: object](
    raw: var RawFragmentInterface, sparseValue: var VecFragment[Slen, P, B],
    component: var B) =
  raw.sparseLayout = makeAoSTypeLayout[B](Slen)
  raw.sparseStride = sizeof(VecFragment[Slen, P, B])
  raw.sparseDataOffset = (cast[uint](addr sparseValue.data) -
    cast[uint](addr sparseValue)).int

proc getRawInterface*[N: static[int], P: static[bool], T, S: AllFragment and HasLayoutConfig, B: object and HasDefault](
    f: var FragmentArray[N, P, T, S, B]): RawFragmentInterface =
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

proc getBlock*(raw: RawFragmentInterface, blockId: int): pointer {.inline.} =
  rawAddress(raw.blocksPtr[].getDensePtrRaw(blockId, raw.blockStride), raw.blockDataOffset)

proc getSparseBlock*(raw: RawFragmentInterface, physIdx: int): pointer {.inline.} =
  rawAddress(raw.sparsePtr[].getDensePtrRaw(physIdx, raw.sparseStride), raw.sparseDataOffset)

proc copySlotBetween*(dstLayout: ObjectTypeLayout, dst: pointer, dstIndex: int,
    srcLayout: ObjectTypeLayout, src: pointer, srcIndex: int) {.inline.} =
  assert dstIndex >= 0 and srcIndex >= 0
  for field in 0 ..< dstLayout.nFields:
    let stride = dstLayout.strides[field]
    copyMem(rawAddress(dst, dstLayout.offsets[field] + dstIndex * stride),
      rawAddress(src, srcLayout.offsets[field] + srcIndex * stride), stride)

proc copySlotDenseDense*(layout: ObjectTypeLayout, dst, src: pointer,
    dstIndex, srcIndex: int) {.inline.} =
  copySlotBetween(layout, dst, dstIndex, layout, src, srcIndex)

proc writeAosToDense*(layout: ObjectTypeLayout, dst: pointer, index: int,
    src: pointer) =
  assert index >= 0
  for field in 0 ..< layout.nFields:
    let stride = layout.strides[field]
    copyMem(rawAddress(dst, layout.offsets[field] + index * stride),
      rawAddress(src, layout.aosOffsets[field]), stride)

proc readAosFromDense*(layout: ObjectTypeLayout, dst: pointer, src: pointer,
    index: int) =
  assert index >= 0
  for field in 0 ..< layout.nFields:
    let stride = layout.strides[field]
    copyMem(rawAddress(dst, layout.aosOffsets[field]),
      rawAddress(src, layout.offsets[field] + index * stride), stride)

proc resize*(raw: RawFragmentInterface, n: int) =
  check(n >= 0, "Can't resize to negative size. Got " & $n)
  raw.blocksPtr[].setLenRaw(n, raw.blockStride)
  raw.blkTicksPtr[].setLen(n)

proc newBlockAt*(raw: RawFragmentInterface, i: int) =
  check(i >= 0, "newBlockAt: block index cannot be negative (got " & $i & ").")
  checkWarn(i < 65535,
    "newBlockAt: block index=" & $i & " is unusually large.")
  raw.blocksPtr[].ensureSlotZeroed(i, raw.blockStride)
  if i >= raw.blkTicksPtr[].len:
    raw.blkTicksPtr[].setLen(i + 1)

proc newSparseBlock*(raw: RawFragmentInterface, offset: int, m: uint) =
  let i = offset shr BIT_DIVIDER
  if i >= raw.toSparsePtr[].len:
    raw.toSparsePtr[].setLen(i + 1)
  if raw.toSparsePtr[][i] == 0:
    if raw.freeBlocksPtr[].len > 0:
      raw.toSparsePtr[][i] = raw.freeBlocksPtr[].pop()
    else:
      raw.toSparsePtr[][i] = raw.sparseTicksPtr[].len + 1
      raw.sparseTicksPtr[].setLen(raw.sparseTicksPtr[].len + 1)
    raw.sparsePtr[].ensureSlotZeroed(raw.toSparsePtr[][i] - 1, raw.sparseStride)
  raw.sparseMaskPtr[].setL0Block(i, m.BitBlock)

proc newSparseBlocks*(raw: RawFragmentInterface, offset: int, masks: openArray[uint]) =
  let base = offset shr BIT_DIVIDER
  for c in 0 ..< masks.len:
    let m = masks[c]
    let i = base + c
    if i >= raw.toSparsePtr[].len:
      raw.toSparsePtr[].setLen(i + 1)
    if raw.toSparsePtr[][i] == 0:
      if raw.freeBlocksPtr[].len > 0:
        raw.toSparsePtr[][i] = raw.freeBlocksPtr[].pop()
      else:
        raw.toSparsePtr[][i] = raw.sparseTicksPtr[].len + 1
        raw.sparseTicksPtr[].setLen(raw.sparseTicksPtr[].len + 1)
      raw.sparsePtr[].ensureSlotZeroed(raw.toSparsePtr[][i] - 1, raw.sparseStride)
    raw.sparseMaskPtr[].setL0Block(i, m.BitBlock)

proc freeSparseBlock*(raw: RawFragmentInterface, i: int) =
  if i < raw.toSparsePtr[].len and raw.toSparsePtr[][i] != 0:
    raw.freeBlocksPtr[].add(raw.toSparsePtr[][i])
    raw.sparsePtr[].unsetRaw(raw.toSparsePtr[][i] - 1, raw.sparseStride)
    raw.toSparsePtr[][i] = 0
    raw.sparseMaskPtr[].setL0Block(i, 0'u.BitBlock)

proc activateSparseBit*(raw: RawFragmentInterface, i: uint) =
  let bid = i shr BIT_DIVIDER
  if bid.int >= raw.toSparsePtr[].len or raw.toSparsePtr[][bid] == 0:
    raw.newSparseBlock(i.int, 0'u)
  raw.sparseMaskPtr[].set(i.int)

proc activateSparseBit*(raw: RawFragmentInterface, idxs: openArray[uint]) =
  for i in idxs:
    let bid = i shr BIT_DIVIDER
    if bid.int >= raw.toSparsePtr[].len or raw.toSparsePtr[][bid] == 0:
      raw.newSparseBlock(i.int, 0'u)
  raw.sparseMaskPtr[].setBatch(@idxs)

proc deactivateSparseBit*(raw: RawFragmentInterface, i: uint) =
  raw.sparseMaskPtr[].unset(i.int)
  let bid = i.int shr BIT_DIVIDER
  if raw.sparseMaskPtr[].getL0(bid) == 0'u.BitBlock:
    raw.freeSparseBlock(bid)

proc deactivateSparseBit*(raw: RawFragmentInterface, idxs: openArray[uint]) =
  raw.sparseMaskPtr[].unsetBatch(@idxs)
  for i in idxs:
    let bid = i.int shr BIT_DIVIDER
    if raw.sparseMaskPtr[].hasL0(bid) and raw.sparseMaskPtr[].getL0(bid) == 0'u.BitBlock:
      raw.freeSparseBlock(bid)

proc overrideVals*(raw: RawFragmentInterface, dst, src: uint32) =
  let dstBlock = dst shr ID_SHIFT
  let dstIndex = dst and ID_MASK.uint32
  let srcBlock = src shr ID_SHIFT
  let srcIndex = src and ID_MASK.uint32
  raw.layout.copySlotDenseDense(raw.getBlock(dstBlock.int),
    raw.getBlock(srcBlock.int), dstIndex.int, srcIndex.int)

proc overrideDS*(raw: RawFragmentInterface, dst, src: uint32) =
  ## Copy from sparse slot `src` to dense slot `dst`.
  let dstBlock = dst shr ID_SHIFT
  let dstIndex = dst and ID_MASK.uint32
  let sbid = src shr BIT_DIVIDER
  let si = src and BIT_REMAINDER.uint32
  let physIdx = raw.toSparsePtr[][sbid] - 1
  copySlotBetween(raw.layout, raw.getBlock(dstBlock.int), dstIndex.int,
    raw.sparseLayout, raw.getSparseBlock(physIdx), si.int)

proc overrideSD*(raw: RawFragmentInterface, dst, src: uint32) =
  ## Copy from dense slot `src` to sparse slot `dst`.
  let srcBlock = src shr ID_SHIFT
  let srcIndex = src and ID_MASK.uint32
  let sbid = dst shr BIT_DIVIDER
  let si = dst and BIT_REMAINDER.uint32
  let physIdx = raw.toSparsePtr[][sbid] - 1
  copySlotBetween(raw.sparseLayout, raw.getSparseBlock(physIdx), si.int,
    raw.layout, raw.getBlock(srcBlock.int), srcIndex.int)

proc overrideValsBatch*(raw: RawFragmentInterface, ids: openArray[uint32],
    swapIds, addIds: openArray[uint32]) =
  assert ids.len == swapIds.len and ids.len == addIds.len
  for i in 0 ..< ids.len:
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

proc clear*(raw: RawFragmentInterface) =
  raw.clearDenseChanges()
  raw.clearSparseChanges()
  for i in 0 ..< raw.blkTicksPtr[].len:
    raw.blkTicksPtr[][i] = 0
  raw.blocksPtr[].clearRaw()
  raw.sparsePtr[].clearRaw()
  raw.toSparsePtr[].setLen(0)
  raw.freeBlocksPtr[].setLen(0)
  raw.sparseMaskPtr[].clear()
  raw.tickPtr[] = 0

proc initFragArr*[N: static int, P: static bool, T, S: AllFragment, B: object]():
    FragmentArray[N, P, T, S, B] =
  result = FragmentArray[N, P, T, S, B](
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

proc newVecFragArr*[N: static int, P: static bool, T: object](): FragmentArray[N, P, VecFragment[N,P,T], VecFragment[UINT_BITS,P,T], T] =
  result = initFragArr[N, P, VecFragment[N, P, T], VecFragment[UINT_BITS, P, T], T]()

when not IS_NIM3:
  proc toSoATuple(T: NimNode, N: int): NimNode =
    ## Transform an object type into a tuple-of-arrays (SoA-compatible) type.
    ##
    ## Each field of the original object becomes an `array[N, FieldType]`
    ## entry in the resulting tuple.
    ##
    ## This is used at compile time by macros to derive SoA storage layouts.
    var res = newNimNode(nnkTupleTy)
    let o = T.getType()[2]

    for f in o:
      let v = f.getType()
      var identdef = newNimNode(nnkIdentDefs)
      var brack = newNimNode(nnkBracketExpr)
      var intl = newNimNode(nnkIntLit)

      identdef.add(ident(f.strVal))
      identdef.add(brack)
      identdef.add(newNimNode(nnkEmpty))

      brack.add(ident"array")
      brack.add(intl)

      if v.kind == nnkBracketExpr:
        if v[0].strVal == "distinct":
          brack.add ident(v.getTypeInst.strVal)
        elif v[0].strVal == "array":
          v[0] = ident v[0].strVal

          if v[1].kind == nnkBracketExpr:
            var temp = newNimNode(nnkInfix)
            temp.add(ident "..")
            temp.add(v[1][1])
            temp.add(v[1][2])
            v[1] = temp

          v[2] = ident v[2].strVal
          brack.add(v)
        elif v[0].strVal == "set":
          v[0] = ident(v[0].strVal)
          if v[1].kind == nnkEnumTy:
            v[1] = ident(v[1].getTypeInst.strVal)

          brack.add(v)

      elif v.kind == nnkEnumTy or v.kind == nnkObjectTy:
        brack.add(ident(v.getTypeInst.strVal))
      else:
        brack.add(ident(v.strVal))

      intl.intVal = N

      res.add(identdef)

    return res

  macro toSoAFragmentTy*(Ty: typedesc, N: static int = DEFAULT_BLK_SIZE,
      P: static bool = false): untyped =
    let T = Ty.getTypeInst()[1]
    let S = sizeof(uint)*8
    let ty = toSoATuple(Ty.getType[1], N)
    return quote("@") do:
      SoAFragment[`@N`, `@P`,`@ty`,`@T`]

  template toVecTy*[T](ty: typedesc[T], N: static int = DEFAULT_BLK_SIZE,
      P: static bool = false): untyped = FragmentArray[N, P, VecFragment[N, P, T], VecFragment[sizeof(uint)*8, P, T], T]
  macro soaCastTo*(obj: untyped, Ty: typedesc, N: static int,
      P: static bool = false): untyped =
    ## Cast an existing value to a `FragmentArray` of the given type.
    ##
    ## This is a low-level operation and assumes the underlying layout
    ## already matches the requested FragmentArray.
    let T = Ty.getTypeInst()[1]
    let S = sizeof(uint)*8
    let ty = toSoATuple(Ty.getType[1], N)
    let sy = toSoATuple(Ty.getType[1], S)

    return quote("@") do:
      cast[FragmentArray[`@N`, `@P`, SoAFragment[`@N`, `@P`,`@ty`,`@T`], SoAFragment[`@S`, `@P`,`@sy`,`@T`], `@T`]](`@obj`)

  template vecCastTo*(obj: untyped, Ty: typedesc, N: static int = DEFAULT_BLK_SIZE, P: static bool = false): untyped =
    cast[FragmentArray[N, P, VecFragment[N, P, Ty], VecFragment[UINT_BITS, P, Ty], Ty]](obj)

  macro newSoAFragArr*(Ty: typedesc, N: static int = DEFAULT_BLK_SIZE,
      P: static bool = false): untyped =
    ## Allocate and initialize a new `FragmentArray`.
    ##
    ## This sets up empty dense storage and pre-allocates sparse structures.
    let T = Ty.getTypeInst()[1]
    let ty = toSoATuple(Ty.getType[1], N)
    let sy = toSoATuple(Ty.getType[1], sizeof(uint)*8)
    let S = sizeof(uint)*8
    return quote("@") do:
      var f: FragmentArray[`@N`, `@P`, SoAFragment[`@N`, `@P`,`@ty`,`@T`], SoAFragment[`@S`, `@P`,`@sy`,`@T`], `@T`]
      f = initFragArr[`@N`, `@P`, SoAFragment[`@N`, `@P`,`@ty`,`@T`], SoAFragment[`@S`, `@P`,`@sy`,`@T`], `@T`]()
      f
else:
  template toSoATuple*(ty: typedesc, N: static[int] = DEFAULT_BLK_SIZE): untyped {.requires: N > 0, plugin: "deps/fragment"}
  
  template toSoAFragmentTy*[T: object, N: static int, P: static bool](): untyped {.untyped, requires: N > 0.} = 
    SoAFragment[N, P, toSoATuple(T, N), T]
  
  template soaCastTo*[T: object, N: static int, P: static bool](obj: pointer): untyped = 
    cast[FragmentArray[N, P,
      SoAFragment[N, P, toSoATuple(T, N), T],
      SoAFragment[SPARSE_BLOCK_SIZE, P, toSoATuple(T, SPARSE_BLOCK_SIZE), T], T]](obj)

  template vecCastTo*(obj: pointer, Ty: typedesc, N: static[int] = DEFAULT_BLK_SIZE,
      P: static[bool] = false): untyped {.untyped, requires: N > 0.} =
    cast[FragmentArray[N, P, VecFragment[N, P, Ty], VecFragment[UINT_BITS, P, Ty], Ty]](obj)

  proc newSoAFragArr*[T: object, N: static int, P: static bool](): untyped {.requires: N > 0.} =

    var f: FragmentArray[N, P,
      SoAFragment[N, P, toSoATuple(T, N), T],
      SoAFragment[SPARSE_BLOCK_SIZE, P, toSoATuple(T, SPARSE_BLOCK_SIZE), T], T]
    f = initFragArr[N, P,
      SoAFragment[N, P, toSoATuple(T, N), T],
      SoAFragment[SPARSE_BLOCK_SIZE, P, toSoATuple(T, SPARSE_BLOCK_SIZE), T], T]()

    f

  template newSoAFragArr*[T: object](ty: typedesc[T], N: static[int] = DEFAULT_BLK_SIZE,
      P: static[bool] = false): untyped {.untyped, requires: N > 0.} =
    newSoAFragArr[T, N, P]()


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
      c: C, idx: I): T {.plugin: "deps/object".}

  template toObjectParam*[T: object, C: tuple, I: uint](Ty: typedesc[T],
      c: C, idx: I): T {.plugin: "deps/object".}

  template toObjectParam*[T: object, N: static[int], I: uint](Ty: typedesc[T],
      c: array[N, T], idx: I): T = c[idx]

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

proc overrideVals*[N: static int, P: static bool, T, S: AllFragment, B: object](
    b: var FragmentArray[N, P, T, S, B], dst, src: int)  =
  let value = b[src.uint]
  b[dst.uint] = value

template overrideVals[N: static int, P: static bool, T: tuple, B: object](b: var SoAFragment[N, P, T, B], i, j: int) =
  ## Override one value with a type-erased copy where permitted.
  let value = b[j.uint]
  b[i.uint] = value

proc overrideValsBatch*[N: static[int], P: static[bool], T, S: AllFragment and HasLayoutConfig, B: object and HasDefault](f: var FragmentArray[N, P, T, S, B],
    ids, swapIds, addIds: seq[uint32]) =
  assert ids.len == swapIds.len and ids.len == addIds.len
  when supportsCopyMem(B):
    f.getRawInterface().overrideValsBatch(ids, swapIds, addIds)
  else:
    for i in 0 ..< ids.len:
      let incoming = f[ids[i].uint]
      let displaced = f[swapIds[i].uint]
      f[addIds[i].uint] = incoming
      f[ids[i].uint] = displaced

template overrideVals*(f, archId, ents, ids, toSwap, toAdd: untyped) =
  ## Redirect to the aggressive batch macro.
  f.overrideValsBatch(ids, toSwap, toAdd)

template setChanged*[N: static int, P: static bool, T, S: AllFragment and HasTick, B: object](f: var FragmentArray[N, P, T, S, B], id: uint) =
  ## Mark a dense block as modified.
  let (bid, i) = getFragmentMeta[N](id)

  f.tick += 1
  f.blkTicks[bid] = f.tick
  f.blocks[bid].setFragmentTick(i, f.tick)
  f.changeFilter.dSet(bid * N + i)

template setChangedSparse*[N: static int, P: static bool, T, S: AllFragment and HasTick, B: object](f: var FragmentArray[N, P, T, S, B], id: uint) =
  ## Mark a sparse entry as modified.
  let sbid = id shr BIT_DIVIDER.uint
  let si = id and BIT_REMAINDER.uint
  let physIdx = f.toSparse[sbid] - 1

  f.tick += 1
  f.sparseTicks[physIdx] = f.tick
  f.sparse[physIdx].setFragmentTick(si, f.tick)
  f.changeFilter.sSet(id.int)

template getDenseBlock*[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B], block_id: int): untyped = f.blocks[block_id.uint]
template getSparseBlock*[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B], block_id: int): untyped = f.sparse[f.toSparse[block_id.uint]-1]
template getDenseField*[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B], block_id: int, f0: untyped): untyped =
  ## Return a pointer to the column of data in dense storage of the field for a given block id
  ## Example
  ## ```nim
  ## var data = f.getDenseField(bid, x) # Get the columns of x data
  ## ```
  addr f.getDenseBlock(block_id).data.f0
template getSparseField*[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B], block_id: int,
    f0: untyped): untyped =
  ## Return a pointer to the column of data in sparse storage of the field for a given block id
  ## Example
  ## ```nim
  ## var data = f.getSparseField(bid, x) # Get the columns of x data
  ## ```
  addr f.getSparseBlock(block_id).data.f0
template getBlockTick[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B],
    block_id: SomeInteger): uint64 = f.blkTicks[block_id.uint]
template getSparseTick[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B],
    block_id: SomeInteger): uint64 = f.sparseTicks[block_id.uint]

template getDataType*[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B]): typedesc[B] =
  ## Return the AoS component type stored in this array.
  B

proc newSparseBlock*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B],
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

proc newSparseBlocks*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B],
    offset: int, masks: seq[uint]) =
  ## Allocate multiple sparse blocks at once.
  let base = offset shr BIT_DIVIDER

  for c in 0..<masks.len:
    let m = masks[c]
    let i = base + c
    let j = i shr BIT_DIVIDER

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

proc freeSparseBlock*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B], i: int) =
  ## Free a sparse block and recycle its index for future use.
  if i < f.toSparse.len and f.toSparse[i] != 0:
    f.freeBlocks.add(f.toSparse[i])
    f.sparse.unset(f.toSparse[i]-1)
    f.toSparse[i] = 0
    f.sparseMask.setL0Block(i, 0'u.BitBlock)

proc newBlockAt*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B], i: int) =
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

template getBlock*[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B],
    i: uint): untyped =
  ## Get the dense block from a packed ID.
  f.blocks[getBlockId(i).int]

template activateSparseBit*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B], i: uint) =
  ## Mark a sparse index as active.
  let bid = i.uint shr BIT_DIVIDER.uint
  if bid.int >= f.toSparse.len or f.toSparse[bid] == 0:
    f.newSparseBlock(i.int, 0'u)
  f.sparseMask.set(i.int)

template activateSparseBit*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B],
    idxs: seq[uint]) =
  ## Mark multiple sparse indices as active.
  ## Optimized to allocate blocks first then set bits in batch.
  for i in idxs:
    let bid = i shr BIT_DIVIDER
    if bid.int >= f.toSparse.len or f.toSparse[bid] == 0:
      f.newSparseBlock(i.int, 0'u)
  f.sparseMask.setBatch(@idxs)

template deactivateSparseBit*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B], i: uint) =
  ## Deactivate a sparse index.
  f.sparseMask.unset(i.int)
  let bid = i.int shr BIT_DIVIDER
  if f.sparseMask.getL0(bid) == 0'u.BitBlock:
    f.freeSparseBlock(bid)


proc deactivateSparseBit*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B],
    idxs: seq[uint]) =
  ## Deactivate multiple sparse indices.
  f.sparseMask.unsetBatch(@idxs)
  # Check and free blocks that became empty
  for i in idxs:
    let bid = i.int shr BIT_DIVIDER
    if f.sparseMask.hasL0(bid) and f.sparseMask.getL0(bid) == 0'u.BitBlock:
      f.freeSparseBlock(bid)

func `[]=`*[N: static int, P: static bool, T: tuple, B: object](blk: var SoAFragment[N, P, T, B], i: uint, v: B) =
  ## Write a value into a fragment slot.
  check(i.int < N, "Invalid access. " & $(i.int) &
      "is out of bound for block of size " & $N)
  toObjectMod(B, blk.data, i.uint, v)

func `[]`*[N: static int, P: static bool, T: tuple, B: object](blk: SoAFragment[N, P, T, B], i: uint): B =
  ## Read a value from a fragment slot.
  check(i.int < N, "Invalid access. " & $(i.int) &
      "is out of bound for block of size " & $N)

  toObject(B, blk.data, i.uint)

func `[]=`*[N: static int, P: static bool, B: object](blk: var VecFragment[N, P, B], i: uint, v: B) =
  ## Write a value into a fragment slot.
  check(i.int < N, "Invalid access. " & $(i.int) &
      "is out of bound for block of size " & $N)
  blk.data[i] = v

func `[]`*[N: static int, P: static bool, B: object](blk: VecFragment[N, P,B], i: uint): B =
  ## Read a value from a fragment slot.
  check(i.int < N, "Invalid access. " & $(i.int) &
      "is out of bound for block of size " & $N)

  blk.data[i]

func `[]`*[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B],
    i: uint): B =
  ## Read a value using a packed (block,index) ID.
  let (blk, idx) = getFragmentMeta[N](i)

  check(f.blocks.contains(blk), "Invalid access. " & $blk &
      "is out of bound. The component only has " & $(f.blocks.len) & "blocks")
  f.blocks[blk][idx.uint]

func `[]=`*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B], i: uint, v: B) =
  ## Write a value using a packed (block,index) ID.
  let (blk, idx) = getFragmentMeta[N](i)

  check(f.blocks.contains(blk), "Invalid access. Trying to access missing block at " & $blk)

  when P: setChanged(f, i.uint)
  f.blocks[blk][idx.uint] = v

template len[N: static int, P: static bool, T: tuple, B: object](blk: SoAFragment[N, P, T, B]): int =
  ## Return the capacity of a fragment.
  N
iterator iter*[N: static int, P: static bool, T: tuple, B: object](blk: SoAFragment[N, P, T, B]): B =
  ## Iterate over all values in a fragment.
  for i in 0..<N:
    yield blk[i.uint]

iterator pairs*[N: static int, P: static bool, T: tuple, B: object](blk: SoAFragment[N, P, T, B]): (int, B) =
  ## Iterate over (index, value) pairs in a fragment.
  for i in 0..<N:
    yield (i, blk[i.uint])

iterator iter*[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B]): B =
  ## Iterate over all values in the fragment array.
  for blk in f.blocks:
    for d in iter(blk):
      yield d

iterator pairs*[N: static int, P: static bool, T, S: AllFragment, B: object](f: FragmentArray[N, P, T, S, B]): (int, B) =
  ## Iterate over (global index, value) pairs.
  var j = 0
  for blk in f.blocks:
    for i in 0..<N:
      yield (i+j*N, blk[i.uint])

proc clearDenseChanges*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B]) =
  ## Clear all dense change tracking state.
  f.changeFilter.dLayer.clear()

proc clearSparseChanges*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B]) =
  ## Clear all sparse change tracking state.
  f.changeFilter.sLayer.clear()

proc clear*[N: static int, P: static bool, T, S: AllFragment, B: object](f: var FragmentArray[N, P, T, S, B]) =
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

