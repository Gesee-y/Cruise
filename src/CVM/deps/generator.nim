  # ###################################################################################################################################### #
 # ########################################################## CODE GENERATOR ############################################################ #
# ###################################################################################################################################### #

# ################################################################################################################################ #
# ############################################################ TYPES ############################################################# #
# ################################################################################################################################ #

type
  CMemLoc = int ## Virtual-memory byte address.

  # Function call data
  # The position to the function + the current stack size will get patched in the call
  CallPatch = object
    targetPos: int
    frameInfoPos: int

  CBytecode = object
    data: seq[uint32]
    allocator: CVramAllocator
    ## Maps each proc name to its starting word index in `data`.
    ## Entries start at -1 (placeholder) and are backpatched by `genFunc`.
    procTable: Table[string, int]
    callToPatch: Table[string, seq[CallPatch]]
    frameSizes: Table[string, int]
    currentPos: int

  LoopContext = object
    continueTarget: int        ## Target word index for continue (if >= 0)
    continuePatches: seq[int]   ## Positions to backpatch for continue jumps
    breakPatches: seq[int]   ## Positions to backpatch for break jumps

  CodeGenCtx = object
    cache: TypeCache
    code: CBytecode
    entryPoint: int
    currentProcName: string
    loops: seq[LoopContext]

# ################################################################################################################################ #
# ############################################################ CONSTANTS ######################################################### #
# ################################################################################################################################ #

const
  INT_SIZE    = 4
  FLOAT_SIZE  = 4
  CHAR_SIZE   = 1
  OPCODE_BITS = 8
  REGA_BITS   = 8
  REGB_BITS   = 8
  REGA_POS    = REGB_BITS            ##  8: shift for the destination field
  OPCODE_POS  = REGA_POS + REGA_BITS ## 16: shift for the opcode field
  SIZE_POS    = 24                   ## 24: shift for the size field (unused 8 bits)
  REG_MASK    = 0xFF

# ################################################################################################################################ #
# ########################################################## HELPER PROCS ######################################################## #
# ################################################################################################################################ #

proc isLaneTypedOp(op: string): bool =
  op in ["+", "-", "*", "/", "%", "mod"]

proc elementInfo(cache: TypeCache, tyName: string): tuple[isFloat: bool, elemBytes: int, lanes: int] =
  let norm = cache.equivalences.getOrDefault(tyName, tyName)
  let totalSize = max(1, cache.typeSize(tyName))
  let isFloat = tyName.isFloatName or norm.isFloatName or
    ((tyName.startsWith("vec") or norm.startsWith("vec")) and
     (tyName.endsWith("f") or norm.endsWith("f")))
  if tyName.startsWith("vec") or norm.startsWith("vec"):
    let elemBytes = 4
    result = (isFloat: isFloat, elemBytes: elemBytes, lanes: max(1, totalSize div elemBytes))
  else:
    let elemBytes = if totalSize == 1 or totalSize == 2 or totalSize == 4 or totalSize == 8: totalSize else: 4
    result = (isFloat: isFloat, elemBytes: elemBytes, lanes: 1)

# Translate a string op to a vm opcode
# Mostly just arithmethics for infix
# Pretty straight forward
proc isUnsignedIntType(cache: TypeCache, tyName: string): bool =
  let norm = cache.equivalences.getOrDefault(tyName, tyName)
  let shortName = lastDotPart(tyName)
  let shortNorm = lastDotPart(norm)
  shortName.startsWith("uint") or shortNorm.startsWith("uint")

proc opcodeFor(op: string, isFloat, isUnsigned: bool, elemBytes: int = 4): VMOpCode =
  case op
  of "+":
    if isFloat:
      case elemBytes
      of 2: vocAddf16
      of 8: vocAddf64
      else: vocAddf
    else:
      case elemBytes
      of 1: vocAddi8
      of 2: vocAddi16
      of 8: vocAddi64
      else: vocAddi
  of "-":
    if isFloat:
      case elemBytes
      of 2: vocSubf16
      of 8: vocSubf64
      else: vocSubf
    else:
      case elemBytes
      of 1: vocSubi8
      of 2: vocSubi16
      of 8: vocSubi64
      else: vocSubi
  of "*":
    if isFloat:
      case elemBytes
      of 2: vocMulf16
      of 8: vocMulf64
      else: vocMulf
    else:
      case elemBytes
      of 1: vocMuli8
      of 2: vocMuli16
      of 8: vocMuli64
      else: vocMuli
  of "/":
    if isFloat:
      case elemBytes
      of 2: vocDivf16
      of 8: vocDivf64
      else: vocDivf
    else:
      case elemBytes
      of 1: vocDivi8
      of 2: vocDivi16
      of 8: vocDivi64
      else: vocDivi
  of "%", "mod":
    case elemBytes
    of 1: vocMod8
    of 2: vocMod16
    of 8: vocMod64
    else: vocMod
  of "and":
    vocAnd
  of "or":
    vocOr
  of "xor":
    vocXor
  of "==":
    if isFloat: return vocEqf 
    else: return vocEqi
  of "!=":
    if isFloat: return vocNeqf 
    else: return vocNeqi
  # There is no `>` and `>=` in nimony since their are just template
  # For `a > b` it just generate `b < a`
  of "<":
    if isFloat: return vocLtf 
    elif isUnsigned: return vocLtu
    else: return vocLti
  of "<=":
    if isFloat: return vocLef 
    elif isUnsigned: return vocLeu
    else: return vocLei

  # This path is almost impossible the get to, since the check is done before entering the function so.
  else: assert false, "Failed to get infix opcode for `" & op & "`."

proc emitBinaryOp(ctx: var CodeGenCtx, op: string, dst, src: int, tyName: string, lanesOverride: int = -1) =
  let info = ctx.cache.elementInfo(tyName)
  let code = opcodeFor(op, info.isFloat, ctx.cache.isUnsignedIntType(tyName), info.elemBytes)
  let instSize =
    if isLaneTypedOp(op):
      if lanesOverride > 0: lanesOverride else: info.lanes
    else:
      max(1, ctx.cache.typeSize(tyName))
  ctx.emitInst(code, dst, src, instSize)

# Get the opcode but for immediate values
proc immediateOpcodeFor(op: string, isFloat: bool): VMOpCode =
  case op
  of "+":
    if isFloat: vocAddCf else: vocAddCi
  of "-":
    if isFloat: vocSubCf else: vocSubCi
  of "*":
    if isFloat: vocMulCf else: vocMulCi
  else: assert false, "No immediate opcode for `" & op & "`."

# Same but fetch opcode for prefix operations
proc prefixOpcodeFor(op: string, isFloat: bool): VMOpCode =
  case op
  of "not":
    vocNot
  of "-":
    if isFloat: return vocNegf 
    else: return vocNegi
  else: assert false, "Failed to get prefix opcode for `" & op & "`."

# Get us the conversion selector for a cnkConv when used on a runtime value
proc conversionTypeName(cache: TypeCache, typeName: string): string =
  let canonicalName = cache.equivalences.getOrDefault(typeName, typeName)
  firstDotPart(canonicalName)

proc conversionType(cache: TypeCache, typeName: string): VMConvType =
  let name = conversionTypeName(cache, typeName)
  if name == "bool":
    return vctBool
  if name == "float" or name.startsWith("float"):
    return vctFloat
  if name == "char" or name == "uint" or name.startsWith("uint"):
    return vctUnsignedInt
  if name == "int" or name.startsWith("int"):
    return vctSignedInt
  assert false, "Unsupported conversion type: " & typeName

proc conversionSize(cache: TypeCache, typeName: string): int =
  let canonicalName = conversionTypeName(cache, typeName)
  result = max(1, cache.typeSize(canonicalName))
  assert result == 1 or result == 2 or result == 4 or result == 8,
    "Unsupported conversion width " & $result & " for " & typeName

proc conversionOpcode(sourceType, targetType: VMConvType): VMOpCode =
  case sourceType
  of vctSignedInt:
    case targetType
    of vctSignedInt, vctUnsignedInt: vocConvInt
    of vctFloat: vocConvIntToFloat
    of vctBool: vocConvIntToBool
  of vctUnsignedInt:
    case targetType
    of vctFloat: vocConvUIntToFloat
    of vctBool: vocConvUIntToBool
    else: assert false, "Unsigned integer width changes use move instructions"
  of vctFloat:
    case targetType
    of vctSignedInt: vocConvFloatToInt
    of vctUnsignedInt: vocConvFloatToUInt
    of vctFloat: vocConvFloat
    of vctBool: vocConvFloatToBool
  of vctBool:
    case targetType
    of vctFloat: vocConvUIntToFloat
    else: assert false, "Boolean to integer width changes use move instructions"

# Generate one intruction of any kind
# The layout is [size - 1 byte] [op - 1 byte] [reg1 - one byte] [reg2 - one byte] 
proc genInstruction(op: VMOpCode, dst, src: CMemLoc, size: int = 1): uint32 {.inline.} =
  (uint32(size and 0xFF) shl SIZE_POS) or (uint32(op) shl OPCODE_POS) or (uint32(dst and 0xFF) shl REGA_POS) or uint32(src and 0xFF)

proc emitInst(ctx: var CodeGenCtx, op: VMOpCode, dst, src: CMemLoc, size: int) {.inline.} =
  ctx.code.data.add(genInstruction(op, dst, src, size))
  inc ctx.code.currentPos

proc emitWord(ctx: var CodeGenCtx, word: uint32) {.inline.} =
  ctx.code.data.add(word)
  inc ctx.code.currentPos

# Fetch a literal value under all the potential wrapper it could have
proc unwrapLiteral(node: CIRNode): CIRNode =
  result = node
  while result.kind in {cnkConv, cnkCast} and result.args.len > 0:
    result = result.getArg(^1)

proc isImmediateLiteral(node: CIRNode): bool =
  unwrapLiteral(node).isLit

# Get the bits of an immediate value
proc immediateBits(node: CIRNode, isFloat: bool, size: int): uint64 =
  let literal = unwrapLiteral(node)
  if isFloat:
    var value: float64
    case literal.kind
    # Integers needs a conversion to float first because they aren't represented in the same way as float
    of cnkIntLit: value = float64(literal.intVal)
    of cnkUintLit: value = float64(literal.uintVal)
    of cnkBoolLit: value = if literal.boolVal: 1.0 else: 0.0
    of cnkCharLit: value = float64(ord(literal.charVal))
    of cnkFloatLit: value = literal.floatVal
    else: assert false, "Expected numeric immediate literal"
    if size <= 4:
      return uint64(cast[uint32](float32(value)))
    return cast[uint64](value)

  case literal.kind
  of cnkIntLit: cast[uint64](int64(literal.intVal))
  of cnkUintLit: uint64(literal.uintVal)
  of cnkBoolLit: uint64(ord(literal.boolVal))
  of cnkCharLit: uint64(ord(literal.charVal))
  else: assert false, "Expected integer immediate literal"

# Emit instructions for an immediate value
# Immediates can't be greater than 4 bytes (needed to make them fit in the bytecode)
proc emitImmediate(ctx: var CodeGenCtx, op: VMOpCode, dst: CMemLoc,
                   value: uint64, size: int) =
  ctx.emitInst(op, dst, 0, size)
  ctx.emitWord(uint32(value and 0xFFFF_FFFF'u64))

proc emitImmediate64(ctx: var CodeGenCtx, dst: CMemLoc, value: uint64) =
  ctx.emitInst(vocMovCi, dst, 0, 4)
  ctx.emitWord(uint32(value and 0xFFFF_FFFF'u64))
  ctx.emitInst(vocMovCi, dst + 4, 0, 4)
  ctx.emitWord(uint32(value shr 32))

# If an allocation is a temporary one, it should get freed
proc freeIfTemp(ctx: var CodeGenCtx, alloc: CAllocation) {.inline.} =
  if alloc.isTemp:
    ctx.code.allocator.free(alloc)

# Directly emit instruction for builtin functions
proc builtinOpcode(name, typeName: string): VMOpCode =
  let isFloat = typeName.isFloatName
  let isUnsigned = typeName.isUintName
  case name
  of "abs":
    if isFloat: vocAbsf
    elif isUnsigned: vocAbsu
    else: vocAbsi
  of "min":
    if isFloat: vocMinf
    elif isUnsigned: vocMinu
    else: vocMini
  of "max":
    if isFloat: vocMaxf
    elif isUnsigned: vocMaxu
    else: vocMaxi
  of "sqrt": vocSqrtf
  of "rsqrt", "inversesqrt": vocRsqrtf
  of "cos": vocCosf
  of "sin": vocSinf
  of "floor": vocFloorf
  of "fract": vocFractf
  of "sample": vocSample2D
  else: assert false, "Unsupported builtin opcode: " & name

proc unaryMathOpcode(name: string): VMOpCode =
  case name
  of "tan": vocTan
  of "asin": vocAsin
  of "acos": vocAcos
  of "atan": vocAtan
  of "exp": vocExp
  of "log": vocLog
  of "exp2": vocExp2
  of "log2": vocLog2
  of "ceil": vocCeil
  of "trunc": vocTrunc
  of "round": vocRound
  of "sign": vocSign
  of "radians": vocRadians
  of "degrees": vocDegrees
  of "sinh": vocSinh
  of "cosh": vocCosh
  of "tanh": vocTanh
  of "asinh": vocAsinh
  of "acosh": vocAcosh
  of "atanh": vocAtanh
  of "abs": vocAbsf
  of "inversesqrt": vocRsqrtf
  of "sqrt": vocSqrtf
  of "sin": vocSinf
  of "cos": vocCosf
  of "floor": vocFloorf
  of "fract": vocFractf
  else: assert false, "Unsupported unary shading function: " & name

# ################################################################################################################################ #
# ##################################################### VARIABLE RESOLUTION ###################################################### #
# ################################################################################################################################ #

# Try to get the allocation for a symbol node
proc resolveSymbol(ctx: var CodeGenCtx, c: CIRNode): CAllocation =
  if hasLiveness(c.name):
    let l = getLiveness(c.name)
    return ctx.code.allocator.lookup(l.birth.line, l.birth.col)
  else:
    return CAllocation(pos: -1)

# Fetch the allocation for the field path (a.x.y.z) or a node
proc getFieldReg(ctx: var CodeGenCtx, baseReg: CAllocation, c: CIRNode): CAllocation =
  result = baseReg
  var offset = 0
  var dummyArg0 = c.getArg(0)
  var basetype = ctx.cache.inferType(dummyArg0)
  var currentType = basetype
  var current = c.getArg(1)

  # We just successively fetch fields and add their offset to the result
  while current.kind == cnkDotExpr:
    let f = firstDotPart(current.getArg(0).name)
    let curTid = ctx.cache.getType(currentType)
    current = current.getArg(1)
    if curTid >= 0 and curTid < ctx.cache.instances.len:
      let fid = ctx.cache.instances[curTid].nameToId.getOrDefault(f, -1)
      if fid >= 0 and fid < ctx.cache.getTypeInstance(curTid).fields.len:
        let fieldOff = ctx.cache.getTypeField(curTid, fid).offset
        let fieldTy = ctx.cache.getTypeField(curTid, fid).ty
        offset += fieldOff
        currentType = fieldTy
  
  # Getting the last field
  let f = firstDotPart(current.name)
  let lastTid = ctx.cache.getType(currentType)
  if lastTid >= 0 and lastTid < ctx.cache.instances.len:
    let fid = ctx.cache.instances[lastTid].nameToId.getOrDefault(f, -1)
    if fid >= 0 and fid < ctx.cache.getTypeInstance(lastTid).fields.len:
      let fieldOff = ctx.cache.getTypeField(lastTid, fid).offset
      let fieldTy = ctx.cache.getTypeField(lastTid, fid).ty
      offset += fieldOff
      currentType = fieldTy
  
  let newPos = result.pos + offset
  assert newPos > 0, "getFieldReg: `newPos` index overflowed"
  {.assume: newPos >= 0 and newPos < high(int).} 
  result.pos = newPos
  result.size = max(0, ctx.cache.typeSize(currentType))
  result.isTemp = false # Should not be freed, only the master register can get freed

# ################################################################################################################################ #
# ############################################################# EXPRESSIONS ###################################################### #
# ################################################################################################################################ #

proc getMatVecMulCode(op, lhsTyName, rhsTyName: string): VMOpCode =
  result = vocNoOp
  if op == "*" and lhsTyName.startsWith("mat") and rhsTyName.startsWith("vec"):
    if lhsTyName == "mat2f" and rhsTyName == "vec2f": 
      result = vocMmatvec2f
    elif lhsTyName == "mat2i" and rhsTyName == "vec2i": 
      result = vocMmatvec2i
    elif lhsTyName == "mat3f" and rhsTyName == "vec3f": 
      result = vocMmatvec3f
    elif lhsTyName == "mat3i" and rhsTyName == "vec3i": 
      result = vocMmatvec3i
    elif lhsTyName == "mat4f" and (rhsTyName == "vec4f" or rhsTyName == "vec3f"): 
      result = vocMmatvec4f
    elif lhsTyName == "mat4i" and (rhsTyName == "vec4i" or rhsTyName == "vec3i"): 
      result = vocMmatvec4i

proc getMatMulCode(op, lhsTyName, rhsTyName: string): VMOpCode =
  result = vocNoOp
  if op == "*" and lhsTyName.startsWith("mat") and rhsTyName.startsWith("mat"):
    if lhsTyName == "mat2f" and rhsTyName == "mat2f": result = vocMmat2f
    elif lhsTyName == "mat2i" and rhsTyName == "mat2i": result = vocMmat2i
    elif lhsTyName == "mat3f" and rhsTyName == "mat3f": result = vocMmat3f
    elif lhsTyName == "mat3i" and rhsTyName == "mat3i": result = vocMmat3i
    elif lhsTyName == "mat4f" and rhsTyName == "mat4f": result = vocMmat4f
    elif lhsTyName == "mat4i" and rhsTyName == "mat4i": result = vocMmat4i

proc getVecScalarCode(op, lhsTyName, rhsTyName: string): tuple[code: VMOpCode, size: int] =
  result = (vocNoOp, 0)
  let isLhsVec = lhsTyName.startsWith("vec")
  let isRhsVec = rhsTyName.startsWith("vec")
  if (isLhsVec and not isRhsVec) or (isRhsVec and not isLhsVec):
    let vecTyName = if isLhsVec: lhsTyName else: rhsTyName
    let vecDim = if vecTyName.contains("2"): 2 elif vecTyName.contains("3"): 3 else: 4
    let opIsFloat = vecTyName.endsWith("f")
    result.size = vecDim * 4
    
    case op
    of "*": result.code = if opIsFloat: vocVecMulf else: vocVecMuli
    of "+": result.code = if opIsFloat: vocVecAddf else: vocVecAddi
    of "-": result.code = if opIsFloat: vocVecSubf else: vocVecSubi
    else: discard

# Generate the bytecode for a given expression in the register `target` if valid
proc genExpr(ctx: var CodeGenCtx, c: CIRNode, target: CAllocation = CAllocation(pos: -1)): CAllocation =
  result = default(CAllocation)
  case c.kind
  of cnkInfix:
    let opName = c.getArg(0).name
    let opTypeName = ctx.cache.inferType(c)
    let operandTyName = ctx.cache.inferType(c.getArg(1))
    let opIsFloat  = operandTyName.isFloatName or
      (operandTyName.startsWith("vec") and operandTyName.endsWith("f"))
    let opSize = max(1, ctx.cache.typeSize(operandTyName))
    let retSize = max(1, ctx.cache.typeSize(opTypeName))

    var lhsNode = c.getArg(1)
    var rhsNode = c.getArg(2)

    let lhsTyName = ctx.cache.inferType(lhsNode)
    let rhsTyName = ctx.cache.inferType(rhsNode)

    var mmatvecOp = getMatVecMulCode(opName, lhsTyName, rhsTyName)
    if mmatvecOp != vocNoOp:
      let r1 = ctx.genExpr(lhsNode)
      let r2 = ctx.genExpr(rhsNode)
      result = if target.size >= retSize: target else: ctx.code.allocator.alloc(retSize)
      if result.pos != r2.pos:
        ctx.emitInst(vocMov, result.pos, r2.pos, r2.size)
      ctx.emitInst(mmatvecOp, result.pos, r1.pos, r2.size)
      ctx.freeIfTemp(r1)
      ctx.freeIfTemp(r2)
      return

    var mmatOp = getMatMulCode(opName, lhsTyName, rhsTyName)
    if mmatOp != vocNoOp:
      let r1 = ctx.genExpr(lhsNode)
      let r2 = ctx.genExpr(rhsNode)
      let retSize = max(1, opSize)
      result = if target.size >= retSize: target else: ctx.code.allocator.alloc(retSize)
      if result.pos != r1.pos:
        ctx.emitInst(vocMov, result.pos, r1.pos, retSize)
      ctx.emitInst(mmatOp, result.pos, r2.pos, retSize)
      ctx.freeIfTemp(r1)
      ctx.freeIfTemp(r2)
      return


    let vecMulResult = getVecScalarCode(opName, lhsTyName, rhsTyName)
    let vecOp = vecMulResult.code
    let vecSize = max(1, vecMulResult.size)
    if vecOp != vocNoOp:
      let vecOnLeft = lhsTyName.startsWith("vec")
      let vecTyName = if vecOnLeft: lhsTyName else: rhsTyName
      let rVec = ctx.genExpr(if vecOnLeft: lhsNode else: rhsNode)
      let rScalar = ctx.genExpr(if vecOnLeft: rhsNode else: lhsNode)
      let vecDim = vecSize div 4
      if not vecOnLeft and opName == "-":
        result = if target.size >= vecSize and target.pos != rVec.pos: target
                 else: ctx.code.allocator.alloc(vecSize)
        for lane in 0 ..< vecDim:
          ctx.emitInst(vocMov, result.pos + lane * FLOAT_SIZE, rScalar.pos, FLOAT_SIZE)
        let subOp = if vecTyName.endsWith("f"): vocSubf else: vocSubi
        ctx.emitInst(subOp, result.pos, rVec.pos, vecDim)
      else:
        result = if target.size >= vecSize: target
                 elif rVec.isTemp: rVec
                 else: ctx.code.allocator.alloc(vecSize)
        if result.pos != rVec.pos:
          ctx.emitInst(vocMov, result.pos, rVec.pos, vecSize)
        ctx.emitInst(vecOp, result.pos, rScalar.pos, vecDim)
      if result.pos != rVec.pos:
        ctx.freeIfTemp(rVec)
      ctx.freeIfTemp(rScalar)
      return

    # Addition and multiplication are commutative, so put a literal on the
    # immediate side regardless of which operand it appeared on.
    if opName in ["+", "*"] and lhsNode.isImmediateLiteral and
       not rhsNode.isImmediateLiteral:
      swap(lhsNode, rhsNode)

    let operandInfo = ctx.cache.elementInfo(operandTyName)
    # Generate immediate operations instead of a load + op we do a variant with the second operand as a constant
    if opName in ["+", "-", "*"] and operandInfo.lanes == 1 and operandInfo.elemBytes == 4 and rhsNode.isImmediateLiteral:
      let lhs = ctx.genExpr(lhsNode)
      result = if target.pos != -1: target
               elif lhs.isTemp: lhs
               else: ctx.code.allocator.alloc(opSize)
      if result.pos != lhs.pos:
        ctx.emitInst(vocMov, result.pos, lhs.pos, opSize)
      let imm = immediateBits(rhsNode, opIsFloat, opSize)
      ctx.emitImmediate(immediateOpcodeFor(opName, opIsFloat), result.pos, imm, opSize)
      if result.pos != lhs.pos:
        ctx.freeIfTemp(lhs)
      return

    if opName in ["and", "or"] and operandTyName == "bool":
      let r1 = ctx.genExpr(lhsNode)
      result = if target.pos != -1: target
               elif r1.isTemp: r1
               else: ctx.code.allocator.alloc(1)
      if result.pos != r1.pos:
        ctx.emitInst(vocMov, result.pos, r1.pos, 1)
      ctx.freeIfTemp(r1)
      ctx.emitInst(vocJmpFalse, result.pos, 0, 0)
      let falsePatch = ctx.code.data.len
      ctx.emitWord(0u32)
      if opName == "and":
        let r2 = ctx.genExpr(rhsNode, target = result)
        if r2.pos != result.pos:
          ctx.emitInst(vocMov, result.pos, r2.pos, 1)
        ctx.freeIfTemp(r2)
        if falsePatch >= 0 and falsePatch < ctx.code.data.len:
          ctx.code.data[falsePatch] = uint32(ctx.code.data.len)
      else:
        ctx.emitInst(vocJmp, 0, 0, 0)
        let endPatch = ctx.code.data.len
        ctx.emitWord(0u32)
        if falsePatch >= 0 and falsePatch < ctx.code.data.len:
          ctx.code.data[falsePatch] = uint32(ctx.code.data.len)
        let r2 = ctx.genExpr(rhsNode, target = result)
        if r2.pos != result.pos:
          ctx.emitInst(vocMov, result.pos, r2.pos, 1)
        ctx.freeIfTemp(r2)
        if endPatch >= 0 and endPatch < ctx.code.data.len:
          ctx.code.data[endPatch] = uint32(ctx.code.data.len)
      return

    # Generating regular opcode
    # Use `load` for constant
    # etc etc 
    let r1 = ctx.genExpr(lhsNode)
    let r2 = ctx.genExpr(rhsNode)

    if target.pos != -1:
      result = target
    elif r1.isTemp:
      result = r1
    elif r2.isTemp and opName in ["+", "*", "and", "or", "xor", "==", "!="]:
      result = r2
    else:
      result = ctx.code.allocator.alloc(opSize)

    if result.pos == r1.pos:
      ctx.emitBinaryOp(opName, result.pos, r2.pos, operandTyName)
    elif result.pos == r2.pos:
      if opName in ["+", "*", "and", "or", "xor", "==", "!="]:
        ctx.emitBinaryOp(opName, result.pos, r1.pos, operandTyName)
      else:
        # If the op is non commutative we are forced to use a temporary
        let tmp = ctx.code.allocator.alloc(opSize)
        ctx.emitInst(vocMov, tmp.pos, r1.pos, opSize)
        ctx.emitBinaryOp(opName, tmp.pos, result.pos, operandTyName)
        ctx.emitInst(vocMov, result.pos, tmp.pos, opSize)
        ctx.freeIfTemp(tmp)
    else:
      ctx.emitInst(vocMov, result.pos, r1.pos, opSize)
      ctx.emitBinaryOp(opName, result.pos, r2.pos, operandTyName)

    if result.pos != r1.pos:
      ctx.freeIfTemp(r1)
    if result.pos != r2.pos:
      ctx.freeIfTemp(r2)
    return

  of cnkFma:
    # The instruction size carries the scalar/vector byte size. The trailing
    # word carries only the two additional source registers.
    var lhsNode = c.getArg(0)
    let tyName = ctx.cache.inferType(lhsNode)
    let opSize = max(1, ctx.cache.typeSize(tyName))
    let isVector = tyName.startsWith("vec")
    let isFloat = tyName.startsWith("float") or
      (isVector and tyName.endsWith("f"))

    let lhs = ctx.genExpr(c.getArg(0))
    let rhs = ctx.genExpr(c.getArg(1))
    let addend = ctx.genExpr(c.getArg(2))
    result = if target.size >= opSize: target
             elif lhs.isTemp: lhs
             else: ctx.code.allocator.alloc(opSize)

    ctx.emitInst(if isFloat: vocMaddf else: vocMaddi,
                 result.pos, lhs.pos, opSize)
    ctx.emitWord(uint32(rhs.pos and REG_MASK) or
                 (uint32(addend.pos and REG_MASK) shl 8))

    if target.pos != -1 and result.pos != target.pos:
      ctx.emitInst(vocMov, target.pos, result.pos, opSize)
      ctx.code.allocator.free(result)
      result = target

    if result.pos != lhs.pos:
      ctx.freeIfTemp(lhs)
    ctx.freeIfTemp(rhs)
    ctx.freeIfTemp(addend)
    return

  of cnkRsqrt:
    # Reciprocal square root, almost never explicitly written by the user
    # Result from the term rewriter
    {.assume: c.args.len >= 1.}
    var argNode = c.getArg(0)
    let typeName = ctx.cache.inferType(argNode)
    let size = max(1, ctx.cache.typeSize(typeName))
    let arg = ctx.genExpr(c.getArg(0))
    result = if target.size >= size: target else: ctx.code.allocator.alloc(size)
    ctx.emitInst(vocRsqrtf, result.pos, arg.pos, size)
    ctx.freeIfTemp(arg)
    return

  of cnkPrefix:
    # Prefix operations, those use only one register as both source and destination (this is `unary` in general)
    {.assume: c.args.len >= 2.}
    let opName = c.getArg(0).name
    var dummyNode = c
    let opTypeName = ctx.cache.inferType(dummyNode)
    let opIsFloat  = opTypeName.startsWith("float")
    let opSize = max(1, ctx.cache.typeSize(opTypeName))
    let operand = ctx.genExpr(c.getArg(1))

    if opName == "-" and opTypeName.startsWith("vec"):
      result = if target.size >= opSize: target
               else: ctx.code.allocator.alloc(opSize)
      if result.pos != operand.pos:
        ctx.emitInst(vocMov, result.pos, operand.pos, opSize)
      let dim = opSize div sizeof(float32)
      let op = if opTypeName.endsWith("f"): vocVecNegf else: vocVecNegi
      ctx.emitInst(op, result.pos, 0, dim)
      ctx.freeIfTemp(operand)
      return
    
    if target.size >= opSize:
      result = target
    else:
      result = ctx.code.allocator.alloc(opSize)

    ctx.emitInst(prefixOpcodeFor(opName, opIsFloat), result.pos, operand.pos, opSize)
    ctx.freeIfTemp(operand)
    return

  of cnkDotExpr:
    # Field access, a solved problem since 100 loc
    {.assume: c.args.len >= 2.}
    let base = ctx.genExpr(c.getArg(0))
    let fieldAlloc = ctx.getFieldReg(base, c)
    if target.size > 0 and target.pos != fieldAlloc.pos:
      let wordsToCopy = max(1, min(target.size, fieldAlloc.size))
      ctx.emitInst(vocMov, target.pos, fieldAlloc.pos, wordsToCopy)
      result = target
    else:
      result = fieldAlloc
    return

  of cnkCall:
    # Functions calls
    # If we encounter a predefined unary ops, then we generate the generic VMop for it
    {.assume: c.args.len >= 1.}
    let procName = c.getArg(0).name
    if procName in ["tan", "asin", "acos", "atan", "exp", "log", "exp2",
                    "log2", "ceil", "trunc", "round", "sign", "radians",
                    "degrees", "sinh", "cosh", "tanh", "asinh", "acosh", "atanh",
                    "inversesqrt", "sqrt", "sin", "cos", "floor", "fract"] and c.args.len == 2:
      let arg = ctx.genExpr(c.getArg(1))
      let tyName = ctx.cache.inferType(c.getArg(1))
      let argSize = max(4, ctx.cache.typeSize(tyName))
      let lanes = argSize div 4
      result = if target.size >= argSize: target else: ctx.code.allocator.alloc(argSize)
      let op = unaryMathOpcode(procName)
      for lane in 0 ..< lanes:
        ctx.emitInst(op, result.pos + lane * FLOAT_SIZE, arg.pos + lane * FLOAT_SIZE, FLOAT_SIZE)
      ctx.freeIfTemp(arg)
      return

    # If we encounter a variant of `abs` (the vectorial one)
    if procName == "abs" and c.args.len == 2 and
       ctx.cache.inferType(c.getArg(1)).startsWith("vec"):
      let arg = ctx.genExpr(c.getArg(1))
      let tyName = ctx.cache.inferType(c.getArg(1))
      let argSize = max(4, ctx.cache.typeSize(tyName))
      result = if target.size >= argSize: target else: ctx.code.allocator.alloc(argSize)
      for lane in 0 ..< argSize div FLOAT_SIZE:
        ctx.emitInst(vocAbsf, result.pos + lane * FLOAT_SIZE, arg.pos + lane * FLOAT_SIZE, FLOAT_SIZE)
      ctx.freeIfTemp(arg)
      return

    # If we encounter vectorial binary ops
    if procName in ["atan", "mod", "min", "max"] and c.args.len == 3 and
       (procName in ["atan", "mod"] or ctx.cache.inferType(c.getArg(1)).startsWith("vec")):
      let lhs = ctx.genExpr(c.getArg(1))
      let rhs = ctx.genExpr(c.getArg(2))
      let tyName = ctx.cache.inferType(c.getArg(1))
      let resultSize = max(4, ctx.cache.typeSize(tyName))
      let lanes = resultSize div 4
      result = if target.size >= resultSize: target else: ctx.code.allocator.alloc(resultSize)
      if result.pos != lhs.pos:
        ctx.emitInst(vocMov, result.pos, lhs.pos, resultSize)
      let broadcast = lanes > 1 and rhs.size == 4
      var op: VMOpCode
      case procName
      of "atan": op = vocAtan2f
      of "mod": op = vocModf
      of "min":
        op = if tyName.startsWith("vec"): vocMinf else: builtinOpcode(procName, tyName)
      else:
        op = if tyName.startsWith("vec"): vocMaxf else: builtinOpcode(procName, tyName)
      for lane in 0 ..< lanes:
        let rhsOffset = if broadcast: 0 else: lane * FLOAT_SIZE
        ctx.emitInst(op, result.pos + lane * FLOAT_SIZE, rhs.pos + rhsOffset, FLOAT_SIZE)
      ctx.freeIfTemp(lhs)
      ctx.freeIfTemp(rhs)
      return

    if procName == "faceforward":
      {.assume: c.args.len >= 4.}
      let normal = ctx.genExpr(c.getArg(1))
      let incident = ctx.genExpr(c.getArg(2))
      let refNormal = ctx.genExpr(c.getArg(3))
      let tyName = ctx.cache.inferType(c.getArg(1))
      let size = max(8, ctx.cache.typeSize(tyName))
      let lanes = size div 4
      result = if target.size >= size: target else: ctx.code.allocator.alloc(size)
      if result.pos != normal.pos:
        ctx.emitInst(vocMov, result.pos, normal.pos, size)
      ctx.emitInst(vocFaceforward, result.pos, incident.pos, lanes)
      ctx.emitWord(uint32(refNormal.pos and REG_MASK))
      ctx.freeIfTemp(normal)
      ctx.freeIfTemp(incident)
      ctx.freeIfTemp(refNormal)
      return

    if procName in ["abs", "sqrt", "rsqrt", "inversesqrt", "sin", "cos", "floor", "fract"]:
      {.assume: c.args.len >= 2.}
      var argNode = c.getArg(1)
      let typeName = ctx.cache.inferType(argNode)
      let size = max(1, ctx.cache.typeSize(typeName))
      let arg = ctx.genExpr(c.getArg(1))
      result = if target.size >= size: target else: ctx.code.allocator.alloc(size)
      let op = builtinOpcode(procName, typeName)
      if op == vocAbsu:
        if result.pos != arg.pos:
          ctx.emitInst(vocMov, result.pos, arg.pos, size)
      else:
        let opSize = if op in {vocFloorf, vocFractf}: max(1, size div 4) else: size
        ctx.emitInst(op, result.pos, arg.pos, opSize)
      ctx.freeIfTemp(arg)
      return

    if procName in ["mix", "lerp", "smoothstep", "step", "clamp"]:
      if procName == "step":
        {.assume: c.args.len >= 3.}
      else:
        {.assume: c.args.len >= 4.}
      let resultArgIndex = if procName == "step": 2
                           elif procName == "smoothstep": 3
                           else: 1
      let resultNode = c.getArg(resultArgIndex)
      let resultTy = ctx.cache.inferType(resultNode)
      let resultSize = max(4, ctx.cache.typeSize(resultTy))
      let lanes = max(1, resultSize div 4)
      let value = ctx.genExpr(resultNode, target = target)
      result = value
      var secondOperand: CAllocation
      var thirdOperand = CAllocation(pos: -1)
      var op: VMOpCode

      case procName
      of "step":
        op = vocStepf
        secondOperand = ctx.genExpr(c.getArg(1))
      of "smoothstep":
        op = vocSmoothstepf
        secondOperand = ctx.genExpr(c.getArg(1))
        thirdOperand = ctx.genExpr(c.getArg(2))
      of "mix", "lerp":
        op = vocMixf
        secondOperand = ctx.genExpr(c.getArg(2))
        thirdOperand = ctx.genExpr(c.getArg(3))
      of "clamp":
        op = vocClampf
        secondOperand = ctx.genExpr(c.getArg(2))
        thirdOperand = ctx.genExpr(c.getArg(3))
      else:
        assert false, "Unsupported scalarized shading operation: " & procName

      let secondBroadcast = secondOperand.size == FLOAT_SIZE and lanes > 1
      let thirdBroadcast = thirdOperand.pos >= 0 and thirdOperand.size == FLOAT_SIZE and lanes > 1
      for lane in 0 ..< lanes:
        let secondOffset = if secondBroadcast: 0 else: lane * FLOAT_SIZE
        ctx.emitInst(op, result.pos + lane * FLOAT_SIZE,
                     secondOperand.pos + secondOffset, FLOAT_SIZE)
        if thirdOperand.pos >= 0:
          let thirdOffset = if thirdBroadcast: 0 else: lane * FLOAT_SIZE
          ctx.emitWord(uint32((thirdOperand.pos + thirdOffset) and REG_MASK))
      ctx.freeIfTemp(secondOperand)
      ctx.freeIfTemp(thirdOperand)
      return

    if procName in ["min", "max"]:
      {.assume: c.args.len >= 3.}
      var leftNode = c.getArg(1)
      let typeName = ctx.cache.inferType(leftNode)
      let size = max(1, ctx.cache.typeSize(typeName))
      let left = ctx.genExpr(c.getArg(1))
      let right = ctx.genExpr(c.getArg(2))
      result = if target.size >= size: target else: ctx.code.allocator.alloc(size)
      let op = builtinOpcode(procName, typeName)
      if result.pos == left.pos:
        ctx.emitInst(op, result.pos, right.pos, size)
      elif result.pos == right.pos:
        ctx.emitInst(op, result.pos, left.pos, size)
      else:
        ctx.emitInst(vocMov, result.pos, left.pos, size)
        ctx.emitInst(op, result.pos, right.pos, size)
      ctx.freeIfTemp(left)
      ctx.freeIfTemp(right)
      return

    if procName == "sample":
      {.assume: c.args.len >= 3.}
      let texName = c.getArg(1).name
      let texId = ctx.cache.shaderParams.textureToId.getOrDefault(texName, 0)
      let uvAlloc = ctx.genExpr(c.getArg(2))
      let size = 16 # vec4f output
      result = if target.pos != -1: target else: ctx.code.allocator.alloc(size)
      ctx.emitInst(vocSample2D, result.pos, uvAlloc.pos, size)
      ctx.emitWord(uint32(texId))
      ctx.freeIfTemp(uvAlloc)
      return

    if procName in ["sampleLod", "textureLod"]:
      {.assume: c.args.len >= 4.}
      let texName = c.getArg(1).name
      let texId = ctx.cache.shaderParams.textureToId.getOrDefault(texName, 0)
      let uvAlloc = ctx.genExpr(c.getArg(2))
      let lodAlloc = ctx.genExpr(c.getArg(3))
      result = if target.size >= 16: target else: ctx.code.allocator.alloc(16)
      ctx.emitInst(vocSampleLod, result.pos, uvAlloc.pos, 4)
      ctx.emitWord(uint32(texId and 0xFF) or (uint32(lodAlloc.pos and 0xFF) shl 8))
      ctx.freeIfTemp(uvAlloc)
      ctx.freeIfTemp(lodAlloc)
      return

    if procName in ["newVec2", "newVec2f", "newVec3", "newVec3f", "newVec4", "newVec4f"]:
      let totalWords = if procName in ["newVec2", "newVec2f"]: 2
                       elif procName in ["newVec3", "newVec3f"]: 3
                       else: 4
      let totalBytes = totalWords * 4
      result = if target.size >= totalBytes: target else: ctx.code.allocator.alloc(totalBytes)
      var currentOffset = 0
      for i in 1 ..< c.args.len:
        if currentOffset >= totalBytes: break
        let arg = c.getArg(i)
        var argTyName = ctx.cache.inferType(arg)
        let argSize = max(4, ctx.cache.typeSize(argTyName))
        let copySize = min(argSize, totalBytes - currentOffset)
        let subTarget = CAllocation(pos: result.pos + currentOffset, size: copySize, isTemp: false)
        let argAlloc = ctx.genExpr(arg, target = subTarget)
        if argAlloc.pos != subTarget.pos:
          ctx.emitInst(vocMov, subTarget.pos, argAlloc.pos, copySize)
        ctx.freeIfTemp(argAlloc)
        currentOffset += copySize
      return

    if procName == "dot":
      {.assume: c.args.len >= 3.}
      let arg0 = c.getArg(1)
      let tyName = ctx.cache.inferType(arg0)
      let r1 = ctx.genExpr(c.getArg(1))
      let r2 = ctx.genExpr(c.getArg(2))
      result = if target.size >= 4: target else: ctx.code.allocator.alloc(4)
      let op = if tyName.contains("2"): vocDot2
               elif tyName.contains("4"): vocDot4
               else: vocDot3
      ctx.emitInst(op, result.pos, r1.pos, r2.pos)
      ctx.freeIfTemp(r1)
      ctx.freeIfTemp(r2)
      return

    if procName == "normalize":
      {.assume: c.args.len >= 2.}
      let arg0 = c.getArg(1)
      let tyName = ctx.cache.inferType(arg0)
      let dim = if tyName.contains("2"): 2 elif tyName.contains("4"): 4 else: 3
      let size = dim * 4
      let arg = ctx.genExpr(c.getArg(1))
      result = if target.size >= size: target else: ctx.code.allocator.alloc(size)
      ctx.emitInst(vocNormalize, result.pos, arg.pos, dim)
      ctx.freeIfTemp(arg)
      return

    if procName == "reflect":
      {.assume: c.args.len >= 3.}
      let arg0 = c.getArg(1)
      let tyName = ctx.cache.inferType(arg0)
      let is3D = not tyName.contains("2")
      let size = if is3D: 12 else: 8
      let r1 = ctx.genExpr(c.getArg(1))
      let r2 = ctx.genExpr(c.getArg(2))
      result = if target.size >= size: target else: ctx.code.allocator.alloc(size)
      let op = if is3D: vocReflect3 else: vocReflect2
      ctx.emitInst(op, result.pos, r1.pos, r2.pos)
      ctx.freeIfTemp(r1)
      ctx.freeIfTemp(r2)
      return

    if procName == "distance":
      {.assume: c.args.len >= 3.}
      let a = ctx.genExpr(c.getArg(1))
      let b = ctx.genExpr(c.getArg(2))
      let vecSize = max(1, a.size)
      let delta = ctx.code.allocator.alloc(vecSize)
      result = if target.size >= 4: target else: ctx.code.allocator.alloc(4)
      if delta.pos != a.pos:
        ctx.emitInst(vocMov, delta.pos, a.pos, vecSize)
      ctx.emitInst(vocSubf, delta.pos, b.pos, vecSize)
      if vecSize == 4:
        ctx.emitInst(vocAbsf, result.pos, delta.pos, 4)
      else:
        ctx.emitInst(vocLengthf, result.pos, delta.pos, vecSize div 4)
      ctx.code.allocator.free(delta)
      ctx.freeIfTemp(a)
      ctx.freeIfTemp(b)
      return

    if procName == "cross":
      {.assume: c.args.len >= 3.}
      let lhs = ctx.genExpr(c.getArg(1))
      let rhs = ctx.genExpr(c.getArg(2))
      result = if target.size >= 12: target else: ctx.code.allocator.alloc(12)
      if result.pos != lhs.pos:
        ctx.emitInst(vocMov, result.pos, lhs.pos, 12)
      ctx.emitInst(vocCross3, result.pos, rhs.pos, 3)
      ctx.freeIfTemp(lhs)
      ctx.freeIfTemp(rhs)
      return

    if procName == "length":
      {.assume: c.args.len >= 2.}
      let arg = ctx.genExpr(c.getArg(1))
      let tyName = ctx.cache.inferType(c.getArg(1))
      result = if target.size >= 4: target else: ctx.code.allocator.alloc(4)
      let argSize = ctx.cache.typeSize(tyName)
      if argSize == 4:
        ctx.emitInst(vocAbsf, result.pos, arg.pos, 4)
      else:
        ctx.emitInst(vocLengthf, result.pos, arg.pos, argSize div 4)
      ctx.freeIfTemp(arg)
      return

    if procName == "refract":
      {.assume: c.args.len >= 4.}
      let incident = ctx.genExpr(c.getArg(1))
      let normal = ctx.genExpr(c.getArg(2))
      let eta = ctx.genExpr(c.getArg(3))
      let tyName = ctx.cache.inferType(c.getArg(1))
      let bytes = max(8, ctx.cache.typeSize(tyName))
      let lanes = bytes div 4
      result = if target.size >= bytes: target else: ctx.code.allocator.alloc(bytes)
      if result.pos != incident.pos:
        ctx.emitInst(vocMov, result.pos, incident.pos, bytes)
      ctx.emitInst(vocRefractf, result.pos, normal.pos, lanes)
      ctx.emitWord(uint32(eta.pos and 0xFF))
      ctx.freeIfTemp(incident)
      ctx.freeIfTemp(normal)
      ctx.freeIfTemp(eta)
      return

    if procName == "pow":
      {.assume: c.args.len >= 3.}
      let arg0 = c.getArg(1)
      let tyName = ctx.cache.inferType(arg0)
      let isFloat = tyName.startsWith("float") or tyName.startsWith("vec")
      let count = max(1, ctx.cache.typeSize(tyName) div 4)
      let r1 = ctx.genExpr(c.getArg(1))
      let r2 = ctx.genExpr(c.getArg(2))
      let r1Size = max(1, r1.size)
      result = if target.size >= r1Size: target else: ctx.code.allocator.alloc(r1Size)
      if result.pos != r1.pos:
        ctx.emitInst(vocMov, result.pos, r1.pos, r1Size)
      let op = if isFloat: vocPowf else: vocPowi
      ctx.emitInst(op, result.pos, r2.pos, count)
      ctx.freeIfTemp(r1)
      ctx.freeIfTemp(r2)
      return

    if procName == "matrixCompMult":
      {.assume: c.args.len >= 3.}
      let tyName = ctx.cache.inferType(c.getArg(1))
      let matrixSize = max(16, ctx.cache.typeSize(tyName))
      let lhs = ctx.genExpr(c.getArg(1))
      let rhs = ctx.genExpr(c.getArg(2))
      result = if target.size >= matrixSize: target else: ctx.code.allocator.alloc(matrixSize)
      if result.pos != lhs.pos:
        ctx.emitInst(vocMov, result.pos, lhs.pos, matrixSize)
      ctx.emitInst(vocMatrixCompMult, result.pos, rhs.pos, matrixSize div 4)
      ctx.freeIfTemp(lhs)
      ctx.freeIfTemp(rhs)
      return

    if procName == "determinant":
      {.assume: c.args.len >= 2.}
      let tyName = ctx.cache.inferType(c.getArg(1))
      let dim = if tyName.contains("2"): 2 elif tyName.contains("3"): 3 else: 4
      let matrix = ctx.genExpr(c.getArg(1))
      result = if target.size >= INT_SIZE: target else: ctx.code.allocator.alloc(INT_SIZE)
      let op = if dim == 2: vocDet2 elif dim == 3: vocDet3 else: vocDet4
      ctx.emitInst(op, result.pos, matrix.pos, result.size)
      ctx.freeIfTemp(matrix)
      return

    if procName == "transpose":
      {.assume: c.args.len >= 2.}
      let tyName = ctx.cache.inferType(c.getArg(1))
      let (op, size) = if tyName.contains("2"): (vocTranspose2, 16)
                       elif tyName.contains("3"): (vocTranspose3, 36)
                       else: (vocTranspose4, 64)
      let arg = ctx.genExpr(c.getArg(1))
      result = if target.size >= size: target else: ctx.code.allocator.alloc(size)
      ctx.emitInst(op, result.pos, arg.pos, size)
      ctx.freeIfTemp(arg)
      return

    if procName in ["inverse", "invert"]:
      {.assume: c.args.len >= 2.}
      let tyName = ctx.cache.inferType(c.getArg(1))
      let (op, size) = if tyName.contains("2"): (vocInvert2, 16)
                       elif tyName.contains("3"): (vocInvert3, 36)
                       else: (vocInvert4, 64)
      let arg = ctx.genExpr(c.getArg(1))
      result = if target.size >= size: target else: ctx.code.allocator.alloc(size)
      ctx.emitInst(op, result.pos, arg.pos, size)
      ctx.freeIfTemp(arg)
      return

    let returnTypeName = ctx.cache.inferType(c)
    let returnSize = if returnTypeName in ["", "void", "auto"]: 0
                     else: max(0, ctx.cache.typeSize(returnTypeName))
    result = if returnSize == 0: CAllocation(pos: 0, size: 0)
             elif target.size >= returnSize: target
             else: ctx.code.allocator.alloc(returnSize)
    var argAllocs: seq[CAllocation] = @[]
    var argumentBytes = 0

    for i in 1 ..< c.args.len:
      let argAlloc = ctx.genExpr(c.getArg(i))
      ctx.emitInst(vocPush, argAlloc.pos, 0, argAlloc.size)
      argumentBytes += argAlloc.size
      argAllocs.add(argAlloc)

    # The call header has one byte for a register-file offset (memory is 256
    # bytes). Compute after argument evaluation so nested calls cannot overlap.
    let frameOffset = min(255, ctx.code.allocator.highWaterMark)

    let procPos = ctx.code.procTable.getOrDefault(procName, -1)

    ctx.emitInst(vocCall, frameOffset, result.pos, returnSize)
    let targetPos = ctx.code.data.len
    ctx.emitWord(if procPos >= 0: uint32(procPos) else: 0u32)
    let frameInfoPos = ctx.code.data.len
    let calleeFrameSize = ctx.code.frameSizes.getOrDefault(procName, -1)
    let packedFrameInfo = (uint32(max(0, calleeFrameSize)) shl 16) or
                          uint32(argumentBytes and 0xFFFF)
    ctx.emitWord(packedFrameInfo)

    if c.getArg(0).kind in {cnkSym, cnkRSym} and c.getArg(0).tid >= 0 and c.getArg(0).tid < ctx.cache.instances.len:
      # Will return auto if this fail, but since we passed sem, we know it can't happen
      let procInst = ctx.cache.getTypeInstance(max(0, c.getArg(0).tid))
      var paramOffset = 0
      for i in 0 ..< min(procInst.fields.len, argAllocs.len):
        if i >= procInst.fields.len or i >= argAllocs.len or i + 1 >= c.args.len:
          break
        let f = procInst.fields[i]
        let fsize = max(1, ctx.cache.typeSize(f.ty))

        # Var/Out parameter gets back the value. For the VM simplicity, everythin is passed by value
        # So that's why we need to copy back
        if (VarF in f.subinfo or OutF in f.subinfo) and c.getArg(i + 1).kind in {cnkSym, cnkRSym}:
          ctx.emitInst(vocMov, argAllocs[i].pos, frameOffset + paramOffset, fsize)
        paramOffset += fsize

    for argAlloc in argAllocs:
      ctx.freeIfTemp(argAlloc)

    if procPos < 0 or calleeFrameSize < 0:
      var list = ctx.code.callToPatch.getOrDefault(procName, @[])
      list.add(CallPatch(targetPos: targetPos, frameInfoPos: frameInfoPos))
      ctx.code.callToPatch[procName] = list
    return

  of cnkConv:
    {.assume: c.args.len >= 2.}
    let targetTypeName = conversionTypeName(ctx.cache, c.getArg(0).name)
    let sourceTypeName = conversionTypeName(ctx.cache, ctx.cache.inferType(c.getArg(1)))
    let targetType = conversionType(ctx.cache, targetTypeName)
    let sourceType = conversionType(ctx.cache, sourceTypeName)
    let targetSize = conversionSize(ctx.cache, targetTypeName)
    let sourceSize = conversionSize(ctx.cache, sourceTypeName)
    let moveOnlyIntegerConversion =
      sourceType in {vctUnsignedInt, vctBool} and
      targetType in {vctSignedInt, vctUnsignedInt}

    let sourceIsIntegerLiteral =
      c.getArg(1).kind in {cnkIntLit, cnkUintLit, cnkBoolLit, cnkCharLit}
    let sourceIsFloatLiteral =
      targetType == vctFloat and c.getArg(1).kind == cnkFloatLit
    if sourceIsIntegerLiteral or sourceIsFloatLiteral:
      result = if target.size >= targetSize: target
               else: ctx.code.allocator.alloc(targetSize)
      if targetType == vctBool:
        var nonzero = false
        let literal = c.getArg(1)
        case literal.kind
        of cnkIntLit: nonzero = literal.intVal != 0
        of cnkUintLit: nonzero = literal.uintVal != 0
        of cnkBoolLit: nonzero = literal.boolVal
        of cnkCharLit: nonzero = ord(literal.charVal) != 0
        else: discard
        ctx.emitImmediate(vocMovCi, result.pos, uint64(ord(nonzero)), targetSize)
      elif targetType == vctFloat:
        let bits = immediateBits(c.getArg(1), true, targetSize)
        if targetSize == 8:
          ctx.emitImmediate64(result.pos, bits)
        else:
          ctx.emitImmediate(vocMovCf, result.pos, bits, targetSize)
      else:
        let bits = immediateBits(c.getArg(1), false, targetSize)
        if targetSize == 8:
          ctx.emitImmediate64(result.pos, bits)
        else:
          ctx.emitImmediate(vocMovCi, result.pos, bits, targetSize)
      return

    if sourceSize == targetSize and
        (sourceType == targetType or moveOnlyIntegerConversion):
      return ctx.genExpr(c.getArg(1), target = target)

    let source = ctx.genExpr(c.getArg(1))
    result = if target.size >= targetSize: target
             else: ctx.code.allocator.alloc(targetSize)

    if moveOnlyIntegerConversion:
      if targetSize > sourceSize:
        if result.pos == source.pos:
          ctx.emitInst(vocMovCi, result.pos + sourceSize, 0,
                       targetSize - sourceSize)
          ctx.emitWord(0'u32)
        else:
          ctx.emitInst(vocMovCi, result.pos, 0, targetSize)
          ctx.emitWord(0'u32)
          ctx.emitInst(vocMov, result.pos, source.pos, sourceSize)
      elif result.pos != source.pos:
        ctx.emitInst(vocMov, result.pos, source.pos, targetSize)
    else:
      ctx.emitInst(conversionOpcode(sourceType, targetType), result.pos,
                   source.pos, packConversionSize(sourceSize, targetSize))

    if source.isTemp and source.pos != result.pos:
      ctx.freeIfTemp(source)
    return

  of cnkBoolLit:
    result = if target.pos != -1: target else: ctx.code.allocator.alloc(1)
    ctx.emitInst(vocMovCi, result.pos, 0, CHAR_SIZE)
    ctx.emitWord(if c.boolVal: 1u32 else: 0u32)
    return

  of cnkSym, cnkRSym:
    if c.name in ctx.cache.enumValues:
      let enumVal = ctx.cache.enumValues.getOrDefault(c.name, 0)
      let tyId = getSymType(c.name)
      let eSize = if tyId >= 0 and tyId < ctx.cache.instances.len: max(1, ctx.cache.instances[tyId].size) else: 4
      result = if target.size >= eSize: target else: ctx.code.allocator.alloc(eSize)
      ctx.emitInst(vocLoadi, result.pos, 0, eSize)
      ctx.emitWord(uint32(enumVal))
      return

    let localAlloc = ctx.resolveSymbol(c)
    if localAlloc.size > 0:
      if target.size > 0 and target.pos != localAlloc.pos:
        let wordsToCopy = max(1, min(target.size, localAlloc.size))
        ctx.emitInst(vocMov, target.pos, localAlloc.pos, wordsToCopy)
        result = target
      else:
        result = localAlloc
      return

    # Uniforms: load via vocLoadUni
    if c.name in ctx.cache.shaderParams.uniformToId:
      let uOffset = ctx.cache.shaderParams.uniformToId.getOrDefault(c.name, 0)
      let tyId = getSymType(c.name)
      let uSize = if tyId >= 0 and tyId < ctx.cache.instances.len: max(1, ctx.cache.instances[tyId].size) else: 1
      result = 
        if target.size >= uSize: 
          target 
        else: 
          let l = getLiveness(c.name)
          let bp = l.birth
          let lline = max(0, int(l.dead.line))
          let lcol  = max(0, int(l.dead.col))
          let bline = max(0, int(bp.line))
          let bcol = max(0, int(bp.col))
          ctx.code.allocator.alloc(uSize, bline, bcol, lline, lcol)
      
      ctx.emitInst(vocLoadUni, result.pos, uOffset, uSize)
      return

    # Global index fallback if not bound to a local register
    if c.name == ctx.cache.shaderParams.globalIndex.name:
      let gTid = ctx.cache.shaderParams.globalIndex.tid
      let gSize = if gTid >= 0 and gTid < ctx.cache.instances.len: max(1, ctx.cache.instances[gTid].size) else: 1
      result = if target.size >= gSize: target else: ctx.code.allocator.alloc(gSize)
      ctx.emitInst(vocLoadGI, result.pos, 0, gSize)
      return

    result = localAlloc
    return

  of cnkArrAt:
    {.assume: c.args.len >= 2.}
    var dummyNode = c.getArg(0)
    let containerTypeName = ctx.cache.inferType(dummyNode)
    let elemTypeName = ctx.cache.typeReturn(containerTypeName)
    let elemSize = max(1, ctx.cache.typeSize(elemTypeName))

    let indexAlloc = ctx.genExpr(c.getArg(1))
    let dest = if target.size >= elemSize: target else: ctx.code.allocator.alloc(elemSize)

    if c.getArg(0).name in ctx.cache.shaderParams.ssboToId:
      let bufId = ctx.cache.shaderParams.ssboToId.getOrDefault(c.getArg(0).name, 0)
      ctx.emitInst(vocLoadBuf, dest.pos, bufId, elemSize)
      ctx.emitWord(uint32(indexAlloc.pos))
    else:
      let arrAlloc = ctx.genExpr(c.getArg(0))
      ctx.emitInst(vocLoadAt, dest.pos, arrAlloc.pos, elemSize)
      ctx.emitWord(uint32(indexAlloc.pos))
      ctx.freeIfTemp(arrAlloc)

    ctx.freeIfTemp(indexAlloc)
    return dest

  of cnkArrAsgnAt:
    ctx.genArrAsgn(c)
    return

  of cnkIntLit:
    result = if target.size >= INT_SIZE: target else: ctx.code.allocator.alloc(INT_SIZE)
    ctx.emitInst(vocMovCi, result.pos, 0, INT_SIZE)
    ctx.emitWord(cast[uint32](c.intVal))
    return

  of cnkUintLit:
    result = if target.size >= INT_SIZE: target else: ctx.code.allocator.alloc(INT_SIZE)
    ctx.emitInst(vocMovCi, result.pos, 0, INT_SIZE)
    ctx.emitWord(cast[uint32](c.uintVal))
    return

  of cnkFloatLit:
    result = if target.size >= FLOAT_SIZE: target else: ctx.code.allocator.alloc(FLOAT_SIZE)
    ctx.emitInst(vocMovCf, result.pos, 0, FLOAT_SIZE)
    ctx.emitWord(cast[uint32](float32(c.floatVal)))
    return

  of cnkCharLit:
    result = if target.size >= CHAR_SIZE: target else: ctx.code.allocator.alloc(CHAR_SIZE)
    ctx.emitInst(vocMovCi, result.pos, 0, CHAR_SIZE)
    ctx.emitWord(uint32(ord(c.charVal)))
    return

  of cnkBracket:
    {.assume: c.args.len >= 1.}
    let typeName = c.getArg(0).name
    let tid = ctx.cache.getType(typeName)
    {.assume: tid >= 0 and tid < ctx.cache.instances.len.}
    let totalSize = max(1, ctx.cache.instances[tid].size)
    let elemTypeName = ctx.cache.instances[tid].returnType
    let elemSize = max(1, ctx.cache.typeSize(elemTypeName))
    result = if target.size >= totalSize: target else: ctx.code.allocator.alloc(totalSize)
    for i in 1 ..< c.args.len:
      let elemTarget = CAllocation(pos: result.pos + (i - 1) * elemSize, size: elemSize, isTemp: false)
      let valAlloc = ctx.genExpr(c.getArg(i), target = elemTarget)
      if valAlloc.pos != elemTarget.pos:
        let copyBytes = min(elemSize, max(1, valAlloc.size))
        ctx.emitInst(vocMov, elemTarget.pos, valAlloc.pos, copyBytes)
      ctx.freeIfTemp(valAlloc)
    return

  of cnkObjConstr:
    let typeName = c.getArg(0).name
    let tid = ctx.cache.getType(typeName)

    # Can't safely be assumed because sem already checked this
    assert tid > 0, "cnkObjConstr: type id is unknown or auto"
    {.assume: tid > 0.}
    let totalSize = max(1, ctx.cache.getTypeInstance(tid).size)
    if target.size >= totalSize:
      result = target
    else:
      result = ctx.code.allocator.alloc(totalSize)

    for i in 1 ..< c.args.len:
      let kv = c.getArg(i)
      let fieldName = kv.getArg(0).name
      let fid = ctx.cache.getTypeInstance(tid).nameToId.getOrDefault(fieldName)

      # Safe to assume, nimony semcheck already ensure that the field is always valid
      {.assume: fid >= 0.}
      let fieldOff = ctx.cache.getTypeField(tid, fid).offset
      let fieldTy = ctx.cache.getTypeField(tid, fid).ty
      let fsize = max(1, ctx.cache.typeSize(fieldTy))
      let fieldTarget = CAllocation(pos: result.pos + fieldOff, size: fsize, isTemp: false)
      let valAlloc = ctx.genExpr(kv.getArg(1), target = fieldTarget)
      if valAlloc.pos != fieldTarget.pos:
        let copyWords = min(fsize, max(1, valAlloc.size))
        ctx.emitInst(vocMov, fieldTarget.pos, valAlloc.pos, copyWords)
      ctx.freeIfTemp(valAlloc)
  
    return

  else:
    discard

# ################################################################################################################################ #
# ############################################################## STATEMENTS ###################################################### #
# ################################################################################################################################ #

proc getElemSize(ctx: CodeGenCtx, name: string, current = -1): int =
  result = current
  if name != "":
    result = ctx.cache.typeSize(name)
    result = ctx.getElemSize(ctx.cache.typeReturn(name), result)

proc genVar(ctx: var CodeGenCtx, c: CIRNode) =
  {.assume: c.args.len >= 1 and c.getArg(0).args.len >= 2.}
  let symDef = c.getArg(0)
  let varName {.used.} = symDef.getArg(0).name
  let typeName = symDef.getArg(1).name
  let tid = ctx.cache.getType(typeName)
  {.assume: tid >= 0.}
  let elemSize = ctx.getElemSize(ctx.cache.getTypeInstance(tid).returnType)
  let l = getLiveness(varName)
  let bp = l.birth
  var lline = l.dead.line
  var lcol  = l.dead.col

  let alloc = ctx.code.allocator.alloc(max(1, ctx.cache.getTypeInstance(tid).size), max(0, int(bp.line)), 
    max(0, int(bp.col)), max(0, int(lline)), max(0, int(lcol)), elemSize = max(0, elemSize))
  if c.args.len > 1:
    let initAlloc = ctx.genExpr(c.getArg(1), target = alloc)
    if initAlloc.pos != alloc.pos:
      let wordsToCopy = max(1, min(alloc.size, max(1, initAlloc.size)))
      ctx.emitInst(vocMov, alloc.pos, initAlloc.pos, wordsToCopy)
    ctx.freeIfTemp(initAlloc)

proc genAsgn(ctx: var CodeGenCtx, c: CIRNode) =
  {.assume: c.args.len >= 2.}
  let lhsAlloc = ctx.genExpr(c.getArg(0))
  let rhs = ctx.genExpr(c.getArg(1), target = lhsAlloc)
  if lhsAlloc.size > 0 and rhs.pos != lhsAlloc.pos:
    let wordsToCopy = max(1, min(lhsAlloc.size, max(1, rhs.size)))
    ctx.emitInst(vocMov, lhsAlloc.pos, rhs.pos, wordsToCopy)
  ctx.freeIfTemp(rhs)

proc genIf(ctx: var CodeGenCtx, c: CIRNode) =
  var endPatches: seq[int] = @[]
  let hasElse = c.args.len > 0 and c.getArg(^1).kind == cnkElse

  for i, branch in c.args:
    case branch.kind
    of cnkElifBranch:
      {.assume: branch.args.len >= 2.}
      let condAlloc = ctx.genExpr(branch.getArg(0))
      ctx.emitInst(vocJmpFalse, condAlloc.pos, 0, 0)
      let falsePatch = ctx.code.data.len
      ctx.emitWord(0u32)
      ctx.freeIfTemp(condAlloc)

      ctx.genStmt(branch.getArg(1))

      let isLast = (i == c.args.len - 1) and not hasElse
      if not isLast:
        ctx.emitInst(vocJmp, 0, 0, 0)
        let endPatch = ctx.code.data.len
        ctx.emitWord(0u32)
        endPatches.add(endPatch)

      if falsePatch >= 0 and falsePatch < ctx.code.data.len:
        ctx.code.data[falsePatch] = uint32(ctx.code.data.len)

    of cnkElse:
      {.assume: branch.args.len >= 1.}
      ctx.genStmt(branch.getArg(0))

    else: discard

  let endTarget = uint32(ctx.code.data.len)
  for pos in endPatches:
    if pos >= 0 and pos < ctx.code.data.len:
      ctx.code.data[pos] = endTarget

proc genBreak(ctx: var CodeGenCtx, c: CIRNode) =
  if ctx.loops.len == 0:
    return
  ctx.emitInst(vocJmp, 0, 0, 0)
  let patch = ctx.code.data.len
  ctx.emitWord(0u32)
  {.assume: ctx.loops.len > 0.}
  ctx.loops[^1].breakPatches.add(patch)

proc genContinue(ctx: var CodeGenCtx, c: CIRNode) =
  if ctx.loops.len == 0:
    return
  ctx.emitInst(vocJmp, 0, 0, 0)
  {.assume: ctx.loops.len > 0.}
  if ctx.loops[^1].continueTarget >= 0:
    ctx.emitWord(uint32(ctx.loops[^1].continueTarget))
  else:
    let patch = ctx.code.data.len
    ctx.emitWord(0u32)
    {.assume: ctx.loops.len > 0.}
    ctx.loops[^1].continuePatches.add(patch)

proc genWhile(ctx: var CodeGenCtx, c: CIRNode) =
  {.assume: c.args.len >= 2.}
  let loopStart = ctx.code.data.len
  let condAlloc = ctx.genExpr(c.getArg(0))

  ctx.emitInst(vocJmpFalse, condAlloc.pos, 0, 0)
  let exitPatch = ctx.code.data.len
  ctx.emitWord(0u32)
  ctx.freeIfTemp(condAlloc)

  ctx.loops.add(LoopContext(continueTarget: loopStart, continuePatches: @[], breakPatches: @[]))

  ctx.genStmt(c.getArg(1))

  {.assume: ctx.loops.len > 0.}
  let loopCtx = ctx.loops.pop()

  ctx.emitInst(vocJmp, 0, 0, 0)
  ctx.emitWord(uint32(loopStart))

  let exitTarget = uint32(ctx.code.data.len)
  if exitPatch >= 0 and exitPatch < ctx.code.data.len:
    ctx.code.data[exitPatch] = exitTarget
  for patch in loopCtx.breakPatches:
    if patch >= 0 and patch < ctx.code.data.len:
      ctx.code.data[patch] = exitTarget

proc genFor(ctx: var CodeGenCtx, c: CIRNode) =
  # c.getArg(0) = cnkSection containing cnkVarTy for the loop variable
  # c.getArg(1) = cnkInfix (iterator)
  # c.getArg(2) = body
  {.assume: c.args.len >= 3 and c.getArg(0).args.len >= 1 and c.getArg(0).getArg(0).args.len >= 1 and c.getArg(1).args.len >= 3.}
  let loopVarNode = c.getArg(0).getArg(0)
  ctx.genVar(loopVarNode)

  let symDef = loopVarNode.getArg(0)
  let varName {.used.} = symDef.getArg(0).name
  let varAlloc = ctx.resolveSymbol(symDef.getArg(0))

  let iter = c.getArg(1)
  let opStr = iter.getArg(0).name
  let isExclusive = opStr.contains("<")

  # Start value
  let startAlloc = ctx.genExpr(iter.getArg(1), target = varAlloc)
  if startAlloc.pos != varAlloc.pos:
    ctx.emitInst(vocMov, varAlloc.pos, startAlloc.pos, varAlloc.size)
  ctx.freeIfTemp(startAlloc)

  # Stop value
  let stopAlloc = ctx.genExpr(iter.getArg(2))

  let loopStart = ctx.code.data.len
  let cmpOp = if isExclusive: vocLti else: vocLei

  # We allocate the result with the same size as the loop variable
  # To avoid truncating 
  let condAlloc = ctx.code.allocator.alloc(max(1, varAlloc.size))
  ctx.emitInst(vocMov, condAlloc.pos, varAlloc.pos, varAlloc.size)
  ctx.emitInst(cmpOp, condAlloc.pos, stopAlloc.pos, varAlloc.size)

  ctx.emitInst(vocJmpFalse, condAlloc.pos, 0, 0)
  let exitPatch = ctx.code.data.len
  ctx.emitWord(0u32)
  ctx.freeIfTemp(condAlloc)

  ctx.loops.add(LoopContext(continueTarget: -1, continuePatches: @[], breakPatches: @[]))

  # Body
  ctx.genStmt(c.getArg(2))

  {.assume: ctx.loops.len > 0.}
  let loopCtx = ctx.loops.pop()

  # Step target: where continue jumps
  let stepTarget = uint32(ctx.code.data.len)
  for patch in loopCtx.continuePatches:
    if patch >= 0 and patch < ctx.code.data.len:
      ctx.code.data[patch] = stepTarget

  # Increment: varAlloc += 1
  ctx.emitInst(vocAddCi, varAlloc.pos, 0, varAlloc.size)
  ctx.emitWord(1u32)
  
  # Jump back to condition
  ctx.emitInst(vocJmp, 0, 0, 0)
  ctx.emitWord(uint32(loopStart))

  # Backpatch exit
  let exitTarget = uint32(ctx.code.data.len)
  if exitPatch >= 0 and exitPatch < ctx.code.data.len:
    ctx.code.data[exitPatch] = exitTarget
  for patch in loopCtx.breakPatches:
    if patch >= 0 and patch < ctx.code.data.len:
      ctx.code.data[patch] = exitTarget

  ctx.freeIfTemp(stopAlloc)

proc genRet(ctx: var CodeGenCtx, c: CIRNode) =
  {.assume: c.args.len >= 1.}
  if c.getArg(0).kind != cnkEmpty:
    let retTarget = CAllocation(pos: 0, size: max(0, ctx.cache.typeSize(ctx.cache.inferType(c.getArg(0)))), isTemp: false)
    let retAlloc = ctx.genExpr(c.getArg(0), target = retTarget)
    if retAlloc.pos != 0:
      ctx.emitInst(vocMov, 0, retAlloc.pos, max(1, retAlloc.size))
    ctx.freeIfTemp(retAlloc)
  ctx.emitInst(vocRet, 0, 0, 0)

proc genDiscard(ctx: var CodeGenCtx, c: CIRNode) =
  {.assume: c.args.len >= 1.}
  if c.getArg(0).kind != cnkEmpty:
    let disAlloc = ctx.genExpr(c.getArg(0))
    ctx.freeIfTemp(disAlloc)

proc genCallStmt(ctx: var CodeGenCtx, c: CIRNode) =
  let alloc = ctx.genExpr(c)
  ctx.freeIfTemp(alloc)

proc genArrAsgn(ctx: var CodeGenCtx, c: CIRNode) =
  {.assume: c.args.len >= 3.}
  var dummyNode = c.getArg(0)
  let containerTypeName = ctx.cache.inferType(dummyNode)
  let elemTypeName = ctx.cache.typeReturn(containerTypeName)
  let elemSize = max(1, ctx.cache.typeSize(elemTypeName))

  let indexAlloc = ctx.genExpr(c.getArg(1))
  let valAlloc = ctx.genExpr(c.getArg(2))

  if c.getArg(0).kind in {cnkSym, cnkRSym} and c.getArg(0).name in ctx.cache.shaderParams.ssboToId:
    let bufId = ctx.cache.shaderParams.ssboToId.getOrDefault(c.getArg(0).name, 0)
    ctx.emitInst(vocStoreBuf, valAlloc.pos, bufId, elemSize)
    ctx.emitWord(uint32(indexAlloc.pos))
  else:
    let arrAlloc = ctx.genExpr(c.getArg(0))
    ctx.emitInst(vocStoreAt, valAlloc.pos, arrAlloc.pos, elemSize)
    ctx.emitWord(uint32(indexAlloc.pos))
    ctx.freeIfTemp(arrAlloc)

  ctx.freeIfTemp(valAlloc)
  ctx.freeIfTemp(indexAlloc)

proc allocShaderParam(ctx: var CodeGenCtx, param: CIRNode): CAllocation =
  let name = param.getArg(0).name
  let typeName = param.getArg(1).name
  let live = getLiveness(name)
  let birth = live.birth
  var deadLine = live.dead.line
  var deadCol = live.dead.col
  result = ctx.code.allocator.alloc(max(1, ctx.cache.typeSize(typeName)), max(0, int(birth.line)), max(0, int(birth.col)),
                                    max(0, int(deadLine)), max(0, int(deadCol)))

proc shaderBlockOffset(items: seq[ShaderBlockItem], name: string): int =
  for item in items:
    if item.name == name:
      return item.offset
  return 0

proc genFunc(ctx: var CodeGenCtx, c: CIRNode) =
  let name = c.getArg(0).name
  var isMainEntry = false # Keeps track of wheteher it's the main function
  if firstDotPart(name) == MAIN_ENTRY_NAME:
    isMainEntry = true # Yup it is
    ctx.entryPoint = ctx.code.currentPos
  ctx.currentProcName = name
  ctx.code.procTable[name] = ctx.code.currentPos
  let parentAllocator = ctx.code.allocator
  ctx.code.allocator = newVramAllocator()
  
  # Stack offset, yeah could have a better name but who cares ?
  var offset = 0
  if c.getArg(1).kind == cnkParams:
    for param in c.getArg(1).args:
      if param.kind in {cnkSSBO, cnkTexture}:
        # SSBO and Texture parameters are bound as buffers / samplers, not passed on stack or loaded into registers
        continue
      {.assume: param.args.len >= 2.}
      if param.kind == cnkGlobalIndex:
        # this is when encountering the global index used in compute shaders and stuffs
        # We just load it (and kill it immediately if not used) at the start of the function
        let paramName = param.getArg(0).name
        let paramTyName = param.getArg(1).name
        let l = getLiveness(paramName)
        let bp = l.birth
        var lline = l.dead.line
        var lcol  = l.dead.col
        let fsize = max(1, ctx.cache.typeSize(paramTyName))
        let alloc = ctx.code.allocator.alloc(fsize, max(0, int(bp.line)), max(0, int(bp.col)), max(0, int(lline)), max(0, int(lcol)))
        ctx.emitInst(vocLoadGI, alloc.pos, 0, fsize)
      elif param.kind in {cnkVertexInput, cnkFragmentInput}:
        # When writing regular shader, here we handle vertex and fragment inputs
        let alloc = ctx.allocShaderParam(param)
        let inputOp = if param.kind == cnkVertexInput:
          vocLoadVertexInput else: vocLoadFragmentInput
        let inputOffset = if param.kind == cnkVertexInput:
          ctx.cache.shaderParams.vertInputs.shaderBlockOffset(param.getArg(0).name)
        else:
          ctx.cache.shaderParams.fragInputs.shaderBlockOffset(param.getArg(0).name)
        ctx.emitInst(inputOp, alloc.pos, inputOffset, alloc.size)
      elif param.kind in {cnkVertexOutput, cnkVertexVarying, cnkFragmentOutput}:
        # Here it's just about the output of the shader
        # Pretty straight forward
        if param.kind in {cnkVertexOutput, cnkFragmentOutput} and c.getArg(3).args.len > 0:
          var dead = c.getArg(3).getArg(^1).info
          dead.line += 1
          setSymDeath(param.getArg(0).name, dead)
        discard ctx.allocShaderParam(param)
      else:
        let paramName = param.getArg(0).name
        let paramTyName = param.getArg(1).name
        let l = getLiveness(paramName)
        let bp = l.birth
        var lline = l.dead.line
        var lcol  = l.dead.col
        let fsize = max(1, ctx.cache.typeSize(paramTyName))
        let alloc = ctx.code.allocator.alloc(fsize, max(0, int(bp.col)), max(0, int(lline)), max(0, int(lcol)))
        ctx.emitInst(vocSMov, alloc.pos, offset, fsize)
        offset += fsize

  if ctx.code.callToPatch.hasKey(name):
    let patchList = ctx.code.callToPatch.getOrDefault(name, @[])
    for patch in patchList:
      if patch.targetPos >= 0 and patch.targetPos < ctx.code.data.len:
        ctx.code.data[patch.targetPos] = uint32(ctx.code.currentPos)

  ctx.genStmt(c.getArg(3))

  if isMainEntry:
    # Here we will try to set the shader output
    # It's better to do it once and for all at the end of the shader
    # Since it would be way more cumbersome to do it with the output itself (to much edge case)
    for param in c.getArg(1).args:
      if param.kind in {cnkVertexOutput, cnkVertexVarying, cnkFragmentOutput}:
        {.assume: param.args.len >= 1.}
        let paramName = param.getArg(0).name
        let live = getLiveness(paramName)
        let output = ctx.code.allocator.lookup(live.birth.line, live.birth.col)
        case param.kind
        of cnkVertexOutput:
          ctx.emitInst(vocStoreVertexOutput, output.pos, 0, output.size)
        of cnkVertexVarying:
          let outputOffset = ctx.cache.shaderParams.vertVaryings
            .shaderBlockOffset(paramName)
          ctx.emitInst(vocStoreVertexVarying, output.pos,
                       outputOffset, output.size)
        of cnkFragmentOutput:
          ctx.emitInst(vocStoreFragmentOutput, output.pos, 0, output.size)
        else: discard

  ctx.emitInst(vocRet, 0, 0, 0)

  let frameSize = ctx.code.allocator.highWaterMark
  ctx.code.frameSizes[name] = frameSize
  for patch in ctx.code.callToPatch.getOrDefault(name, @[]):
    if patch.targetPos >= 0 and patch.targetPos < ctx.code.data.len:
      ctx.code.data[patch.targetPos] = uint32(ctx.code.procTable.getOrDefault(name, 0))
    if patch.frameInfoPos >= 0 and patch.frameInfoPos < ctx.code.data.len:
      ctx.code.data[patch.frameInfoPos] = (uint32(frameSize) shl 16) or
        (ctx.code.data[patch.frameInfoPos] and 0xFFFF'u32)
  if ctx.code.callToPatch.hasKey(name):
    ctx.code.callToPatch.del(name)
  ctx.code.allocator = parentAllocator

proc genInfix(ctx: var CodeGenCtx, c: CIRNode, target: CAllocation = CAllocation(pos: -1)): CAllocation =
  {.assume: c.args.len >= 3.}
  result = default(CAllocation)
  let sourceOp = c.getArg(0).name
  let inplaceOp = sourceOp.inplaceBaseOperator
  
  var lhsNode = c.getArg(1)
  var rhsNode = c.getArg(2)

  let lhsTyName = ctx.cache.inferType(lhsNode)
  let rhsTyName = ctx.cache.inferType(rhsNode)

  let lhs = ctx.genExpr(lhsNode)
  let rhs = ctx.genExpr(rhsNode)
  let lhsInfo = ctx.cache.elementInfo(lhsTyName)
  if lhsTyName.startsWith("vec"):
    if rhsTyName.startsWith("vec"):
      ctx.emitBinaryOp(inplaceOp, lhs.pos, rhs.pos, lhsTyName)
    elif inplaceOp in ["+", "-", "*"]:
      let (vecOp, _) = getVecScalarCode(inplaceOp, lhsTyName, rhsTyName)
      if vecOp != vocNoOp:
        ctx.emitInst(vecOp, lhs.pos, rhs.pos, lhsInfo.lanes)
      else:
        for lane in 0 ..< lhsInfo.lanes:
          ctx.emitBinaryOp(inplaceOp, lhs.pos + lane * lhsInfo.elemBytes, rhs.pos, lhsTyName, lanesOverride = 1)
    else:
      for lane in 0 ..< lhsInfo.lanes:
        ctx.emitBinaryOp(inplaceOp, lhs.pos + lane * lhsInfo.elemBytes, rhs.pos, lhsTyName, lanesOverride = 1)
  else:
    ctx.emitBinaryOp(inplaceOp, lhs.pos, rhs.pos, lhsTyName)
  
  # Inplace operations like v[i] += 2
  if lhsNode.kind == cnkArrAt:
    {.assume: lhsNode.args.len >= 2.}
    let containerName = lhsNode.getArg(0).name
    let index = ctx.genExpr(lhsNode.getArg(1))
    let containerType = ctx.cache.inferType(lhsNode.getArg(0))
    let elemType = ctx.cache.typeReturn(containerType)
    let elemSize = max(1, ctx.cache.typeSize(elemType))
    if containerName in ctx.cache.shaderParams.ssboToId:
      let bufferId = ctx.cache.shaderParams.ssboToId.getOrDefault(containerName, 0)
      ctx.emitInst(vocStoreBuf, lhs.pos, bufferId, elemSize)
      ctx.emitWord(uint32(index.pos))
    else:
      let container = ctx.genExpr(lhsNode.getArg(0))
      ctx.emitInst(vocStoreAt, lhs.pos, container.pos, elemSize)
      ctx.emitWord(uint32(index.pos))
      ctx.freeIfTemp(container)
    ctx.freeIfTemp(index)
  ctx.freeIfTemp(rhs)
  return lhs

proc genStmt*(ctx: var CodeGenCtx, c: CIRNode) =
  case c.kind
  of cnkEmpty: discard
  of cnkStmtList, cnkSection:
    for n in c.args:
      ctx.genStmt(n)
  of cnkUniform, cnkTexture:
    # Uniform and Texture declarations are handled by shader params; no code emitted
    discard
  of cnkVarTy:
    ctx.genVar(c)
  of cnkAsgn:
    ctx.genAsgn(c)
  of cnkArrAsgnAt:
    ctx.genArrAsgn(c)
  of cnkIfStmt:
    ctx.genIf(c)
  of cnkWhileStmt:
    ctx.genWhile(c)
  of cnkForStmt:
    ctx.genFor(c)
  of cnkReturnStmt:
    ctx.genRet(c)
  of cnkDiscardStmt:
    ctx.genDiscard(c)
  of cnkCall:
    ctx.genCallStmt(c)
  of cnkInfix:
    {.assume: c.args.len >= 3.}
    if c.getArg(0).name.inplaceBaseOperator.len > 0:
      let value = ctx.genInfix(c)
      ctx.freeIfTemp(value)
  of cnkFuncDef:
    ctx.genFunc(c)
  of cnkBreakStmt:
    ctx.genBreak(c)
  of cnkContinueStmt:
    ctx.genContinue(c)
  of cnkObjConstr:
    let alloc = ctx.genExpr(c)
    ctx.freeIfTemp(alloc)
  else:
    discard

proc predeclareFunctions(ctx: var CodeGenCtx, root: CIRNode) =
  let items = if root.kind in {cnkStmtList, cnkSection}: root.args else: @[root]
  for item in items:
    if item.kind == cnkFuncDef:
      {.assume: item.args.len >= 4.}
      let fnName = item.getArg(0).name
      ctx.code.procTable[fnName] = -1
