# ################################################################################################################################################## #
# ############################################################# FRAGMENT ARRAYS #################################################################### #
# ################################################################################################################################################## #

import std/typetraits
import ./constants, ./checks, ./sparseset, ./hibitset, ./query_filter
export constants, checks, sparseset, hibitset, query_filter
when not IS_NIM3:
  import std/macros

type
  SoAFragment*[N: static int, P: static bool, T, B] = object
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
    data*: T
    ticks*: array[N, uint64]

  VecFragment*[N: static int, P: static bool, B] = object
    ## Vector Storage
    data*: array[N, B]
    ticks*: array[N, uint64]

  FragmentArray*[N: static int, P: static bool, T: object, S: object, B] = ref object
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
    changeFilter*: QueryFilter
    ## Dense activation mask.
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
    ## Non-owning, type-erased view of the active dense blocks in an array.
    layout*: ObjectTypeLayout
    denseData: pointer
    sparseMap: pointer
    sparseLength: int
    denseLength: int
    blockStride: int
    blockDataOffset: int
    blockSize*: int

proc rawAddress(p: pointer, byteOffset: int): pointer {.inline.} =
  cast[pointer](cast[uint](p) + byteOffset.uint)

proc makeObjectTypeLayout[T: tuple, B: object](columns: var T, value: var B,
    blockSize: int): ObjectTypeLayout =
  result.size = sizeof(B)
  let columnsBase = cast[uint](addr columns)
  for name, column in fieldPairs(columns):
    result.offsets.add((cast[uint](unsafeAddr column) - columnsBase).int)
    result.strides.add(sizeof(column) div blockSize)
  let valueBase = cast[uint](addr value)
  for name, field in fieldPairs(value):
    result.aosOffsets.add((cast[uint](unsafeAddr field) - valueBase).int)
  result.nFields = result.offsets.len

proc getRawInterface*[N: static[int], P: static[bool], T: object, S: object, B](
    f: FragmentArray[N, P, T, S, B]): RawFragmentInterface =
  ## Build a short-lived raw view. Rebuild it after changing the block set.
  when not supportsCopyMem(B):
    {.error: "raw fragment operations require a bitwise-copyable component type".}
  var component: B
  when T is SoAFragment:
    var blockValue: T
    result.layout = makeObjectTypeLayout(blockValue.data, component, N)
    result.blockStride = sizeof(T)
    result.blockDataOffset = (cast[uint](addr blockValue.data) -
      cast[uint](addr blockValue)).int
  elif T is VecFragment:
    result.layout.nFields = 1
    result.layout.size = sizeof(B)
    result.layout.offsets = @[0]
    result.layout.strides = @[sizeof(B)]
    result.layout.aosOffsets = @[0]
    var blockValue: T
    result.blockStride = sizeof(T)
    result.blockDataOffset = (cast[uint](addr blockValue.data) -
      cast[uint](addr blockValue)).int
  else:
    {.error: "raw fragment interface supports SoAFragment and VecFragment only".}
  result.sparseLength = f.blocks.sparseLen
  result.denseLength = f.blocks.denseLen
  result.denseData = f.blocks.rawDenseData
  result.sparseMap = f.blocks.rawSparseMap
  result.blockSize = N

proc getBlock*(raw: RawFragmentInterface, blockId: int): pointer =
  assert blockId >= 0 and blockId < raw.sparseLength
  let denseIndex = cast[ptr UncheckedArray[int]](raw.sparseMap)[blockId] - 1
  assert denseIndex >= 0 and denseIndex < raw.denseLength
  result = rawAddress(raw.denseData,
    denseIndex * raw.blockStride + raw.blockDataOffset)

proc copySlotDenseDense*(layout: ObjectTypeLayout, dst, src: pointer,
    dstIndex, srcIndex: int) =
  assert dstIndex >= 0 and srcIndex >= 0
  for field in 0 ..< layout.nFields:
    let stride = layout.strides[field]
    copyMem(rawAddress(dst, layout.offsets[field] + dstIndex * stride),
      rawAddress(src, layout.offsets[field] + srcIndex * stride), stride)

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

proc overrideVals*(raw: RawFragmentInterface, dst, src: uint32) =
  let dstBlock = dst shr ID_SHIFT
  let dstIndex = dst and ID_MASK.uint32
  let srcBlock = src shr ID_SHIFT
  let srcIndex = src and ID_MASK.uint32
  raw.layout.copySlotDenseDense(raw.getBlock(dstBlock.int),
    raw.getBlock(srcBlock.int), dstIndex.int, srcIndex.int)

proc overrideValsBatch*(raw: RawFragmentInterface, ids: openArray[uint32],
    swapIds, addIds: openArray[uint32]) =
  assert ids.len == swapIds.len and ids.len == addIds.len
  for i in 0 ..< ids.len:
    raw.overrideVals(addIds[i], ids[i])
    raw.overrideVals(ids[i], swapIds[i])

proc newVecFragArr*[T](ty: typedesc[T], N: static int,
    P: static bool = false): FragmentArray[N, P, VecFragment[N,P,T], VecFragment[UINT_BITS,P,T], T] =
  new(result)
  result.initFragArr()

proc initFragArr*[N,P,T,S,B](fr: var FragmentArray[N,P,T,S,B]) =
  fr.toSparse = newSeqOfCap[int](INITIAL_SPARSE_SIZE*UINT_BITS)
  fr.freeBlocks = newSeq[int]()
  fr.sparseMask = newHiBitSet(INITIAL_SPARSE_SIZE)
  new(fr.changeFilter)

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

  template vecCastTo*(obj: untyped, Ty: typedesc, N: static int,
      P: static bool = false): untyped =
    cast[FragmentArray[N, P, VecFragment[N, P, Ty], VecFragment[UINT_BITS, P, Ty], Ty]](obj)

  macro newSoAFragArr*(Ty: typedesc, N: static int,
      P: static bool = false): untyped =
    ## Allocate and initialize a new `FragmentArray`.
    ##
    ## This sets up empty dense storage and pre-allocates sparse structures.
    let T = Ty.getTypeInst()[1]
    let ty = toSoATuple(Ty.getType[1], N)
    let sy = toSoATuple(Ty.getType[1], sizeof(uint)*8)
    let S = sizeof(uint)*8
    return quote("@") do:
      var f = new(FragmentArray[`@N`, `@P`, SoAFragment[`@N`, `@P`,`@ty`,`@T`], SoAFragment[`@S`, `@P`,`@sy`,`@T`], `@T`])
      f.initFragArr()
      f
else:
  template toSoATuple*(ty: typedesc, N: static[int] = DEFAULT_BLK_SIZE): untyped {.requires: N > 0, plugin: "deps/fragment"}
  
  template toSoAFragmentTy*(T: typedesc, N: static[int] = DEFAULT_BLK_SIZE, 
    P: static[bool] = false): untyped {.requires: N > 0.} = SoAFragment[N, P, toSoATuple(T, N), T]
  
  template soaCastTo*(obj: pointer, ty: typedesc, N: static[int] = DEFAULT_BLK_SIZE, 
    P: static[bool] = false): untyped = cast[FragmentArray[N, P, toSoAFragmentTy(ty, N, P), toSoAFragmentTy(ty, SPARSE_BLOCK_SIZE, P), ty]](obj)

  template vecCastTo*(obj: pointer, Ty: typedesc, N: static[int] = DEFAULT_BLK_SIZE,
      P: static[bool] = false): untyped {.untyped, requires: N > 0.} =
    cast[FragmentArray[N, P, VecFragment[N, P, Ty], VecFragment[UINT_BITS, P, Ty], Ty]](obj)

  template newSoAFragArr*(ty: typedesc, N: static[int] = DEFAULT_BLK_SIZE,
        P: static[bool] = false): untyped {.requires: N > 0.} =

    var f = new(FragmentArray[N, P, toSoAFragmentTy(ty, N, P), toSoAFragmentTy(ty, SPARSE_BLOCK_SIZE, P), ty])
    initFragArr(f)
    f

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
  proc toObject[T, C, I: SomeInteger](Ty: typedesc[T], c: C, idx: I): T =
    for fieldName, componentField, column in fieldPairs(result, c):
      componentField = column[idx]

  proc toObjectParam[T, C, I: SomeInteger](Ty: typedesc[T], c: C, idx: I): T =
    toObject(Ty, c, idx)

  proc toObjectParam[T, N: static[int], I: SomeInteger](Ty: typedesc[T],
      c: array[N, T], idx: I): T = c[idx]

  proc toObjectMod[T, C, I: SomeInteger](Ty: typedesc[T], c: var C,
      idx: I, value: T) =
    for fieldName, componentField, column in fieldPairs(value, c):
      column[idx] = componentField

template getDenseMeta*(i: SomeInteger):untyped =
  block:
    let packed = i.uint
    (packed shr ID_SHIFT, packed and ID_MASK.uint)

template toIdx*(i: untyped): untyped =
  ## Convert a packed (block,index) ID into a linear index.
  let (bid, id) = i.getDenseMeta
  id+bid*DEFAULT_BLK_SIZE

template swapVals(b: untyped, i, j: int|uint) =
  ## Swap two values inside a buffer.
  let tmp = b[i]
  b[i] = b[j]
  b[j] = tmp

proc overrideVals*[N: static int, P: static bool, T: object, S: object, B](
    b: var FragmentArray[N, P, T, S, B], dst, src: uint32) =
  ## Copy a slot through its raw layout when the component is bitwise-safe.
  when supportsCopyMem(B):
    b.getRawInterface().overrideVals(dst, src)
  else:
    let value = b[src.uint]
    b[dst.uint] = value

template overrideVals[N, P, T, B](b: var SoAFragment[N, P, T, B] | ref SoAFragment[
    N, P, T, B], i, j: int|uint) =
  ## Override one value with a type-erased copy where permitted.
  when supportsCopyMem(B):
    var component: B
    let layout = makeObjectTypeLayout(b.data, component, N)
    layout.copySlotDenseDense(addr b.data, addr b.data, i.int, j.int)
  else:
    let value = b[j]
    b[i] = value

proc overrideValsBatch*[N: static[int], P: static[bool], T: object, S: object, B](f: var FragmentArray[N, P, T, S, B],
    ids, swapIds, addIds: openArray[uint32]) =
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


template setChanged*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], id: uint) =
  ## Mark a dense block as modified.
  let (bid, i) = id.getDenseMeta

  f.tick += 1
  f.blkTicks[bid] = f.tick
  f.blocks.getMut(bid.int).ticks[i] = f.tick
  f.changeFilter.dSet((bid.int * N + i.int))

template setChangedSparse*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], id: uint) =
  ## Mark a sparse entry as modified.
  let sbid = id shr BIT_DIVIDER
  let si = id and BIT_REMAINDER
  let physIdx = f.toSparse[sbid] - 1

  f.tick += 1
  f.sparseTicks[physIdx] = f.tick
  f.sparse.getMut(physIdx).ticks[si] = f.tick
  f.changeFilter.sSet(id.int)

template getDenseBlock*(f: FragmentArray, block_id: int|uint): untyped = f.blocks[block_id]
template getSparseBlock*(f: FragmentArray, block_id: int|uint): untyped = f.sparse[f.toSparse[block_id]-1]
template getDenseField*(f: FragmentArray, block_id: int|uint,
    f0: untyped): untyped =
  ## Return a pointer to the column of data in dense storage of the field for a given block id
  ## Example
  ## ```nim
  ## var data = f.getDenseField(bid, x) # Get the columns of x data
  ## ```
  addr f.getDenseBlock(block_id).data.f0
template getSparseField*(f: FragmentArray, block_id: int|uint,
    f0: untyped): untyped =
  ## Return a pointer to the column of data in sparse storage of the field for a given block id
  ## Example
  ## ```nim
  ## var data = f.getSparseField(bid, x) # Get the columns of x data
  ## ```
  addr f.getSparseBlock(block_id).data.f0
template getBlockTick*(f: var FragmentArray,
    block_id: int|uint): uint64 = f.blkTicks[block_id]
template getSparseTick*(f: var FragmentArray,
    block_id: int|uint): uint64 = f.sparseTicks[block_id]

proc getDataType*[N, P, T, S, B](f: FragmentArray[N, P, T, S, B]): typedesc[B] =
  ## Return the AoS component type stored in this array.
  B

proc newSparseBlock*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B],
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
    f.sparse[f.toSparse[i]-1] = S()

  f.sparseMask.setL0Block(i.int, m.BitBlock)

proc newSparseBlocks*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B],
    offset: int, masks: openArray[uint]) =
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
      f.sparse[f.toSparse[i]-1] = S()

    f.sparseMask.setL0Block(i.int, m.BitBlock)

proc freeSparseBlock*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], i: int) =
  ## Free a sparse block and recycle its index for future use.
  if i < f.toSparse.len and f.toSparse[i] != 0:
    f.freeBlocks.add(f.toSparse[i])
    f.sparse.unset(f.toSparse[i]-1)
    f.toSparse[i] = 0
    f.sparseMask.setL0Block(i, 0'u.BitBlock)

proc newBlockAt*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], i: int) =
  ## Allocate a new dense block at a specific index with exponential growth.
  check(i >= 0,
    "newBlockAt: block index cannot be negative (got " & $i & ").")
  checkWarn(i < 65535,
    "newBlockAt: block index=" & $i & " is unusually large. " &
    "Verify entity IDs are not corrupted; large indices waste memory.")
  f.blocks[i] = T()
  if i >= f.blkTicks.len:
    f.blkTicks.setLen(i+1)

proc getBlockId*[N, P, T, S, B](i: int|uint): uint =
  ## Compute the block index for a linear index.
  return (i.uint shr ID_SHIFT)

proc getIdInBlock*[N, P, T, S, B](i: int|uint): uint =
  return i.uint and ID_MASK

proc getBlock*[N, P, T, S, B](f: FragmentArray[N, P, T, S, B],
    i: int): T =
  ## Get the dense block containing a given linear index.
  return f.blocks[getBlockId(f, i)]

template getBlock*[N, P, T, S, B](f: FragmentArray[N, P, T, S, B],
    i: uint): untyped =
  ## Get the dense block from a packed ID.
  f.blocks[i.getBlockID]

template activateSparseBit*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], i: int|uint) =
  ## Mark a sparse index as active.
  let bid = i shr BIT_DIVIDER
  if bid.int >= f.toSparse.len or f.toSparse[bid] == 0:
    f.newSparseBlock(i.int, 0'u)
  f.sparseMask.set(i.int)

template activateSparseBit*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B],
    idxs: openArray[uint]) =
  ## Mark multiple sparse indices as active.
  ## Optimized to allocate blocks first then set bits in batch.
  for i in idxs:
    let bid = i shr BIT_DIVIDER
    if bid.int >= f.toSparse.len or f.toSparse[bid] == 0:
      f.newSparseBlock(i.int, 0'u)
  f.sparseMask.setBatch(idxs)

template deactivateSparseBit*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], i: int|uint) =
  ## Deactivate a sparse index.
  f.sparseMask.unset(i.int)
  let bid = i.int shr BIT_DIVIDER
  if f.sparseMask.getL0(bid) == 0'u.BitBlock:
    f.freeSparseBlock(bid)


proc deactivateSparseBit*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B],
    idxs: openArray[uint]) =
  ## Deactivate multiple sparse indices.
  f.sparseMask.unsetBatch(idxs)
  # Check and free blocks that became empty
  for i in idxs:
    let bid = i.int shr BIT_DIVIDER
    if f.sparseMask.hasL0(bid) and f.sparseMask.getL0(bid) == 0'u.BitBlock:
      f.freeSparseBlock(bid)

template `[]=`*[N, P, T, B](blk: var SoAFragment[N, P, T, B] | ref SoAFragment[N,
    P, T, B], i: int|uint, v: untyped) =
  ## Write a value into a fragment slot.
  when T is tuple[]:
    discard
  else:
    check(i.int < N, "Invalid access. " & $i &
        "is out of bound for block of size " & $N)
    when P:
      setComponent(addr blk, i.uint, v)
    else:
      toObjectMod(B, blk.data, i.uint, v)

template `[]`*[N: static int, P: static bool, T, B](blk: SoAFragment[N, P, T,
    B] | ref SoAFragment[N, P, T, B], i: int|uint): untyped =
  ## Read a value from a fragment slot.
  when T is tuple[]:
    B()
  else:
    check(i.int < N, "Invalid access. " & $i &
        "is out of bound for block of size " & $N)

    when P == true:
      toObjectParam(B, blk.data, i)
    else:
      toObject(B, blk.data, i)

template `[]=`*[N, P, B](blk: var VecFragment[N, P, B] | ref VecFragment[N, P, B], i, v: untyped) =
  ## Write a value into a fragment slot.
  check(i.int < N, "Invalid access. " & $i &
      "is out of bound for block of size " & $N)
  when P:
    setComponent(addr blk, i.uint, v)
  else:
    blk.data[i] = v

template `[]`*[N: static int, P: static bool, B](blk: VecFragment[N, P,B] | ref VecFragment[N, P, B], i: untyped): untyped =
  ## Read a value from a fragment slot.
  check(i.int < N, "Invalid access. " & $i &
      "is out of bound for block of size " & $N)

  when P == true:
    toObjectParam(B, blk.data, i)
  else:
    blk.data[i]

template `[]`*[N, P, T, S, B](f: FragmentArray[N, P, T, S, B],
    i: uint32): untyped =
  ## Read a value using a packed (block,index) ID.
  let (blk, idx) = i.getDenseMeta

  check(f.blocks.contains(blk.int), "Invalid access. " & $blk &
      "is out of bound. The component only has " & $(f.blocks.len) & "blocks")
  f.blocks[blk][idx]

template `[]`*[N, P, T, S, B](f: FragmentArray[N, P, T, S, B],
    i: uint): untyped =
  ## Read a value using a linear index.
  let blk = (i div N.uint).int
  let idx = i mod N.uint
  check(f.blocks.contains(blk), "Invalid access to missing dense block " & $blk)
  f.blocks[blk][idx]

template `[]`*[N, P, T, S, B](f: FragmentArray[N, P, T, S, B],
    i: int): untyped = f[i.uint]

template `[]=`*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], i: uint32, v: untyped) =
  ## Write a value using a packed (block,index) ID.
  let (blk, idx) = i.getDenseMeta

  check(f.blocks.contains(blk.int), "Invalid access. Trying to access missing block at " & $blk)

  when P: setChanged(f, i)
  f.blocks.getMut(blk.int)[idx] = v

template `[]=`*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], i: uint, v: untyped) =
  ## Write a value using a linear index.
  let blk = (i div N.uint).int
  let idx = i mod N.uint
  check(f.blocks.contains(blk), "Invalid access to missing dense block " & $blk)
  when P:
    let packed = (blk.uint32 shl ID_SHIFT) or idx.uint32
    setChanged(f, packed.uint)
  f.blocks.getMut(blk)[idx] = v

template `[]=`*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], i: int, v: untyped) =
  f[i.uint] = v

proc len[N, P, T, B](blk: SoAFragment[N, P, T, B]): int =
  ## Return the capacity of a fragment.
  N

iterator iter*[N, P, T, B](blk: SoAFragment[N, P, T, B] | ref SoAFragment[N, P,
    T, B]): B =
  ## Iterate over all values in a fragment.
  for i in 0..<N:
    yield blk[i]

iterator pairs*[N, P, T, B](blk: SoAFragment[N, P, T, B] | ref SoAFragment[N, P,
    T, B]): (int, B) =
  ## Iterate over (index, value) pairs in a fragment.
  for i in 0..<N:
    yield (i, blk[i])

iterator iter*[N, P, T, S, B](f: FragmentArray[N, P, T, S, B]): B =
  ## Iterate over all values in the fragment array.
  for blk in f.blocks:
    for d in blk.iter:
      yield d

iterator pairs*[N, P, T, S, B](f: FragmentArray[N, P, T, S, B]): (int, B) =
  ## Iterate over (global index, value) pairs.
  var j = 0
  for blk in f.blocks:
    for i in 0..<N:
      yield (i+j*N, blk[i])

proc resize*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B], n: int) =
  ## Resize the number of dense blocks.
  check(n >= 0, "Can't resize to negative size. Got " & $n)
  f.blocks.setLen(n)
  f.blkTicks.setLen(n)

proc clearDenseChanges*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B]) =
  ## Clear all dense change tracking state.
  f.changeFilter.dLayer.clear()

proc clearSparseChanges*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B]) =
  ## Clear all sparse change tracking state.
  f.changeFilter.sLayer.clear()

proc clear*[N, P, T, S, B](f: var FragmentArray[N, P, T, S, B]) =
  f.clearDenseChanges()
  f.clearSparseChanges()

  for i in 0..<f.blkTicks.len:
    f.blkTicks[i] = 0

  for b in f.blocks.mitems:
    b = typeof(b)()

  for b in f.sparse.mitems:
    b = typeof(b)()

  f.sparse.clear()
  f.toSparse.setLen(0)
  f.freeBlocks.setLen(0)
  f.sparseMask.clear()
  f.tick = 0
