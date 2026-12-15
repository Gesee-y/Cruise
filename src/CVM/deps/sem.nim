  # ###################################################################################################################################### #
 # ############################################################ SEMANTIC PASS ########################################################### #
# ###################################################################################################################################### #

proc resolveSymbol(cache: var TypeCache, n: CIRNode) =
  let isType = n.name in cache.functions or n.name in cache.nameToId or n.name in cache.equivalences
  if getSymType(n.name) < 0:    
    if isType:
      if cache.typeKind(n.name) == RefType:
        reportError n.info, "Ref types are not allowed on GPU: `" & n.name & "`."

      return
    else:
      reportError n.info, """Unable to resolve symbol `""" & n.name & """`. May be a symbol inaccessible from the current module or not natively supported by GPU"""

  setSymDeath(n.name, n.info)

proc extendLifetime(cache: var TypeCache, n: CIRNode, pos: LineInfo) =
  if n.kind == cnkSymDef:
    setSymDeath(n.getArg(0).name, pos)
  elif n.kind == cnkSym:
    setSymDeath(n.name, pos)

proc ensureArrayType(cache: var TypeCache, tyName: string): int =
  result = cache.nameToId.getOrDefault(tyName, -1)
  if result >= 0 or not tyName.startsWith("array["):
    return
  let comma = tyName.find(',')
  if comma < 0 or tyName[^1] != ']':
    return
  let countStr = tyName[6 ..< comma]
  let elemName = tyName[comma + 1 .. ^2]
  var count = 0
  try:
    count = parseInt(countStr)
  except:
    return
  let elemId = cache.nameToId.getOrDefault(elemName, -1)
  let elemSize = if elemId >= 0 and elemId < cache.instances.len: max(1, cache.instances[elemId].size) else: 4
  result = cache.instances.len
  cache.nameToId[tyName] = result
  cache.instances.add TypeInst(
    kind: ObjectType,
    name: tyName,
    size: max(1, count) * elemSize,
    returnType: elemName
  )

proc isValidDefinition(cache: var TypeCache, n: CIRNode, allowContainer = false): bool =
  result = true
  let ty = n.getArg(1).name
  let vname = n.getArg(0).name
  let tyName = cache.equivalences.getOrDefault(ty, ty)
  var typeId = cache.nameToId.getOrDefault(tyName, -1)
  if typeId < 0:
    let shortName = firstDotPart(ty)
    let shortEq = cache.equivalences.getOrDefault(shortName, shortName)
    typeId = cache.nameToId.getOrDefault(shortEq, -1)
  if typeId < 0:
    typeId = cache.ensureArrayType(tyName)
  if typeId < 0 or typeId >= cache.instances.len:
    if n.getArg(1).kind == cnkSym:
      cache.addMissingType(n.getArg(1).symId)
    reportError n.info, "Unknown type `" & tyName & "` for variable/uniform `" & vname  & "`. Maybe the type is not native to GPU or undeclared in the current module."
    return false

  if cache.instances[typeId].kind in {ProcType, RefType}:
    reportError n.info, "Can't declare variable `" & vname & "` of type `" & tyName & "` `ref` or `proc` because pointers are unsupported."
    return false
  if not allowContainer and cache.instances[typeId].kind == ContainerType and cache.instances[typeId].alias:
    reportError n.info, "Container type `" & tyName & "` for `" & vname & "` is only supported on `{.ssbo.}` shader parameters."
    return false

proc getTypeName(cache: TypeCache, n: CIRNode): string =
  result = cache.equivalences.getOrDefault(n.name, n.name)

proc getTypeId(cache: var TypeCache, n: CIRNode): int =
  let tyName = cache.getTypeName(n)
  result = cache.nameToId.getOrDefault(tyName, -1)
  if result < 0:
    result = cache.ensureArrayType(tyName)
  if result < 0 and n.kind == cnkSym:
    cache.addMissingType(n.symId)

proc registerSymWithLiveness(cache: var TypeCache, symDef: CIRNode, allowContainer = false): int =
  {.assume: symDef.args.len >= 2.}
  let vname = symDef.getArg(0).name
  if not cache.isValidDefinition(symDef, allowContainer = allowContainer):
    return -1
  let typeId = cache.getTypeId(symDef.getArg(1))
  setSymType(vname, typeId)
  setLiveness(vname, CLiveness(birth: symDef.getArg(0).info, dead: symDef.getArg(0).info))
  result = typeId

proc registerDefinition(cache: var TypeCache, n: CIRNode) =
  discard cache.registerSymWithLiveness(n)

proc registerUniform(cache: var TypeCache, n: CIRNode) =
  let typeId = cache.registerSymWithLiveness(n.getArg(0))
  if typeId >= 0:
    cache.addUniform(n.getArg(0).getArg(0).name, typeId)

proc registerFragment(cache: var TypeCache, n: CIRNode) =
  let vname = n.getArg(0).name
  let tyName = cache.getTypeName(n.getArg(1))
  if tyName != "vec4f":
    reportError n.info, "Fragment shader output should be a `vec4f`"
  if cache.registerSymWithLiveness(n) >= 0:
    cache.shaderParams.fragOut = vname

proc addShaderBlockItem(items: var seq[ShaderBlockItem], name, typeName: string,
                        size: int, info: LineInfo) =
  var offset = 0
  for item in items:
    offset = max(offset, item.offset + item.size)
  if offset + size > 128:
    reportError info, "Shader input/output block exceeds 128 bytes"
    return
  items.add ShaderBlockItem(name: name, typeName: typeName,
                            offset: offset, size: size)

proc registerVertex(cache: var TypeCache, n: CIRNode) =
  if cache.registerSymWithLiveness(n) >= 0:
    cache.shaderParams.vertOut = n.getArg(0).name

proc registerVertexVarying(cache: var TypeCache, n: CIRNode) =
  let typeId = cache.registerSymWithLiveness(n)
  if typeId >= 0:
    let size = max(1, cache.typeSize(typeId))
    addShaderBlockItem(cache.shaderParams.vertVaryings, n.getArg(0).name, cache.getTypeName(n.getArg(1)), size, n.info)

proc registerFragmentInput(cache: var TypeCache, n: CIRNode) =
  let typeId = cache.registerSymWithLiveness(n)
  if typeId >= 0:
    let size = max(1, cache.typeSize(typeId))
    addShaderBlockItem(cache.shaderParams.fragInputs, n.getArg(0).name, cache.getTypeName(n.getArg(1)), size, n.info)

proc registerVertexInput(cache: var TypeCache, n: CIRNode) =
  let typeId = cache.registerSymWithLiveness(n)
  if typeId >= 0:
    let size = max(1, cache.typeSize(typeId))
    addShaderBlockItem(cache.shaderParams.vertInputs, n.getArg(0).name, cache.getTypeName(n.getArg(1)), size, n.info)

proc registerSSBO(cache: var TypeCache, n: CIRNode) =
  let typeId = cache.registerSymWithLiveness(n, allowContainer = true)
  if typeId >= 0:
    cache.addSSBO(n.getArg(0).name, typeId)

proc registerTexture(cache: var TypeCache, n: CIRNode) =
  let vname = n.getArg(0).getArg(0).name
  if cache.isValidDefinition(n.getArg(0)):
    let typeId = cache.nameToId.getOrDefault("sampler2D", -1)
    setSymType(vname, typeId)
    cache.addTexture(vname, typeId)

proc registerGlobalIndex(cache: var TypeCache, n: CIRNode) =
  let typeId = cache.registerSymWithLiveness(n)
  if typeId >= 0:
    cache.addGlobalIndex(n.getArg(0).name, typeId)

proc isWildCardType(ty: string): bool =
  return ty == "int" or ty == "float" or ty == "uint"

proc isInplaceOperator(op: string): bool =
  op.startsWith("+=") or op.startsWith("-=") or
    op.startsWith("*=") or op.startsWith("/=")

proc inplaceBaseOperator(op: string): string =
  if op.len > 0 and op.isInplaceOperator: $op[0] else: ""

proc isVectorTypeName(typeName: string): bool =
  typeName in ["vec2f", "vec3f", "vec4f", "vec2i", "vec3i", "vec4i"]

proc isSameNumericFamily(lhsType, rhsType: string): bool =
  (lhsType.startsWith("float") and rhsType.startsWith("float")) or
  (lhsType.startsWith("int") and rhsType.startsWith("int")) or
  (lhsType.startsWith("uint") and rhsType.startsWith("uint"))

proc isInplaceTypeCompatible(cache: TypeCache, lhsType, rhsType: string): bool =
  result = false
  if lhsType == rhsType:
    return true
  if isSameNumericFamily(lhsType, rhsType):
    return cache.typeSize(lhsType) == cache.typeSize(rhsType)
  if lhsType.isVectorTypeName and lhsType.len > 0:
    let component = lhsType[^1]
    return cache.typeSize(rhsType) == 4 and
           ((component == 'f' and rhsType.startsWith("float")) or
            (component == 'i' and rhsType.startsWith("int")))

proc findSimilar(p: ProcOverloadNode, ty: string, info: LineInfo, pos: int): string =
  result = ty
  var tys: seq[string] = @[]
  for k in p.children.keys:
    if k.startsWith(ty):
      tys.add k

  if tys.len > 0:
    result = tys[0]

    if tys.len > 1:
      if pos == 0: 
        result = tys[^1]
        return
      let tyStr = tys.join(" | ")
      reportError info, "Multiple type for call argument at `" & $pos & "`: `" & tyStr  & "`."

proc inferTypeOrAdd*(cache: var TypeCache, node: var CIRNode): string =
  result = "auto"
  case node.kind
  of cnkIntLit: 
    result = "int"
  of cnkUintLit: 
    result = "uint"
  of cnkFloatLit: 
    result = "float"
  of cnkCharLit: 
    result = "char"
  of cnkBoolLit: 
    result = "bool"
  
  of cnkSym, cnkRSym:
    let typeId = getSymType(node.name)
    if typeId < 0 or typeId >= cache.instances.len:
      reportError node.info, "Failed to get symbol type `" & node.name & "`."
      return 
    result = cache.instances[typeId].name
      
  of cnkDotExpr:
    {.assume: node.args.len >= 2.}
    var r = cache.inferTypeOrAdd(node.getArg(0))
    var current = node.getArg(1)
    var fields: seq[string] = @[]

    while current.kind == cnkDotExpr:
      {.assume: current.args.len >= 2.}
      # Since fields name are unique and already validated
      # We can normalize them to only the first part of the Nimony's symbol
      let f = firstDotPart(current.getArg(0).name)
      current = current.getArg(1)
      fields.add(f)
    
    fields.add(firstDotPart(current.name))
    result = cache.typeName(cache.getType(r, fields))

  of cnkObjConstr, cnkBracket:
    {.assume: node.args.len >= 1.}
    result = node.getArg(0).name

  of cnkArrAt:
    {.assume: node.args.len >= 2.}
    let t = cache.inferTypeOrAdd(node.getArg(0))
    result = cache.typeReturn(t)

  of cnkInfix:
    {.assume: node.args.len >= 3.}
    if node.getArg(0).name.isInplaceOperator:
      result = cache.inferTypeOrAdd(node.getArg(1))
    else:
      if node.getArg(0).kind == cnkSym:
        resolveCall(cache, node)
      {.assume: node.args.len >= 1.}
      let tid = node.getArg(0).tid
      if tid >= 0 and tid < cache.instances.len:
        result = cache.instances[tid].returnType

  of cnkPrefix, cnkCall:
    {.assume: node.args.len >= 1.}
    if node.getArg(0).kind == cnkSym:
      resolveCall(cache, node)
    {.assume: node.args.len >= 1.}
    let tid = node.getArg(0).tid
    if tid >= 0 and tid < cache.instances.len:
      result = cache.instances[tid].returnType

  of cnkConv:
    {.assume: node.args.len >= 2.}
    result = node.getArg(0).name

  of cnkFma, cnkRsqrt:
    {.assume: node.args.len >= 1.}
    var operand = node.getArg(0)
    result = cache.inferTypeOrAdd(operand)
    
  else:
    reportError node.info, "Failed to infer type of expression ```" & renderIR(node) & "```."
    return

  result = cache.equivalences.getOrDefault(result, result)

# A version of inferType that doesn't modify it's argument
# Made to be used post-sem, reduce copies
proc inferType*(cache: var TypeCache, node: CIRNode): string =
  result = "auto"
  case node.kind
  of cnkIntLit: 
    result = "int"
  of cnkUintLit: 
    result = "uint"
  of cnkFloatLit: 
    result = "float"
  of cnkCharLit: 
    result = "char"
  of cnkBoolLit: 
    result = "bool"
  
  of cnkSym:
    let typeId = getSymType(node.name)
    if typeId >= 0 and typeId < cache.instances.len:
      result = cache.instances[typeId].name
  of cnkRSym:
    if node.tid >= 0 and node.tid < cache.instances.len:
      result = cache.instances[node.tid].name
  of cnkDotExpr:
    {.assume: node.args.len >= 2.}
    var r = cache.inferType(node.getArg(0))
    var current = node.getArg(1)
    var fields: seq[string] = @[]

    while current.kind == cnkDotExpr:
      {.assume: current.args.len >= 2.}
      let f = firstDotPart(current.getArg(0).name)
      current = current.getArg(1)
      fields.add(f)
    
    fields.add(firstDotPart(current.name))
    result = cache.typeName(cache.getType(r, fields))

  of cnkObjConstr, cnkBracket:
    {.assume: node.args.len >= 1.}
    result = node.getArg(0).name

  of cnkArrAt:
    {.assume: node.args.len >= 2.}
    let t = cache.inferType(node.getArg(0))
    result = cache.typeReturn(t)

  of cnkInfix:
    {.assume: node.args.len >= 3.}
    if node.getArg(0).name.isInplaceOperator:
      result = cache.inferType(node.getArg(1))
    else:
      let tid = node.getArg(0).tid
      if tid >= 0 and tid < cache.instances.len:
        result = cache.instances[tid].returnType

  of cnkPrefix, cnkCall:
    {.assume: node.args.len >= 1.}
    let tid = node.getArg(0).tid
    if tid >= 0 and tid < cache.instances.len:
      result = cache.instances[tid].returnType

  of cnkConv:
    {.assume: node.args.len >= 2.}
    result = node.getArg(0).name

  of cnkFma, cnkRsqrt:
    {.assume: node.args.len >= 1.}
    var operand = node.getArg(0)
    result = cache.inferType(operand)
    
  else:
    return

  result = cache.equivalences.getOrDefault(result, result)

proc resolveProc*(c: TypeCache, n: CIRNode, argTypes: seq[string]): int =
  let fullName = n.getArg(0).name
  let shortName = firstDotPart(fullName)
  let name = if shortName in c.functions: shortName else: fullName

  if name notin c.functions:
    reportError n.info, "Unknown function `" & name & "`. Maybe the function is not native to GPU or not declared in the current module."
    return -1
  
  let overload = c.functions.getOrDefault(name)
  if overload.nodes.len == 0:
    return -1

  var currentNodeId = 0
  result = overload.nodes[0].tid
  var pos = 0
  
  for argTy in argTypes:

    # This guard is true as `pos` is increased `argTypes.len` times, starting from 0
    {.assume: pos >= 0 and pos < argTypes.len.}
    if currentNodeId < 0 or currentNodeId >= overload.nodes.len:
      return -1
    var nextId = overload.nodes[currentNodeId].children.getOrDefault(argTy, -1)
    if nextId < 0 and isWildCardType(argTy):
      let errInfo = n.getArg(pos).info
      let ty = overload.nodes[currentNodeId].findSimilar(argTy, errInfo, pos)
      nextId = overload.nodes[currentNodeId].children.getOrDefault(ty, -1)
    if nextId < 0 and name in ["==", "!=", "<", "<="] and c.typeKind(argTy) == EnumType:
      nextId = overload.nodes[currentNodeId].children.getOrDefault("int32", -1)
    
    if nextId >= 0 and nextId < overload.nodes.len:
      currentNodeId = nextId
      result = overload.nodes[currentNodeId].tid
    else:
      if overload.nodes[0].tid >= 0:
        return overload.nodes[0].tid

      var argStr = argTypes.join(", ")
      reportError n.info, "Unknown overload for function `" & name & "`. Maybe arguments of types " & argStr & " are unsupported."
      return -1

    inc pos

proc resolveCall(cache: var TypeCache, n: var CIRNode) =
  let fullName = n.getArg(0).name
  let shortName = firstDotPart(fullName)
  let funcName = if shortName in cache.functions: shortName else: fullName
  var argTypes: seq[string] = @[]

  for i in 1 ..< n.args.len:
    cache.resolveNode(n.getArg(i), inFunc=true)
    {.assume: i < n.args.len.}
    argTypes.add(cache.inferTypeOrAdd(n.getArg(i)))
    
  let procId = cache.resolveProc(n, argTypes)
  n.getArg(0) = newCIRRSym(n.getArg(0).info, funcName, procId)

proc makeCaseInfix(info: LineInfo, op: string, lhs, rhs: CIRNode): CIRNode =
  result = newCIRNode(info, cnkInfix)
  result.add(newCIRSym(info, op))
  result.add(lhs)
  result.add(rhs)

proc buildRangeMatchCond(info: LineInfo, selRef, item: CIRNode): CIRNode =
  if item.kind == cnkRange and item.args.len >= 2:
    let geLow = makeCaseInfix(info, "<=", item.getArg(0), selRef)
    let leHigh = makeCaseInfix(info, "<=", selRef, item.getArg(1))
    result = makeCaseInfix(info, "and", geLow, leHigh)
  else:
    result = makeCaseInfix(info, "==", selRef, item)

proc buildOfBranchCond(info: LineInfo, selRef, rangesNode: CIRNode): CIRNode =
  assert rangesNode.args.len > 0, "Case `of` branch must have at least one range/value."
  result = buildRangeMatchCond(info, selRef, rangesNode.getArg(0))
  for i in 1 ..< rangesNode.args.len:
    let nextCond = buildRangeMatchCond(info, selRef, rangesNode.getArg(i))
    result = makeCaseInfix(info, "or", result, nextCond)

proc lowerCaseStmt(cache: var TypeCache, n: var CIRNode, inFunc: bool) =
  cache.resolveNode(n.getArg(0), inFunc = inFunc)
  let selType = cache.inferTypeOrAdd(n.getArg(0))
  let info = n.info

  var needTemp = n.getArg(0).kind notin {cnkSym, cnkRSym}
  var selRef = n.getArg(0)
  var tmpDecl = default(CIRNode)
  if needTemp:
    let tmpName = "`caseSel_" & $info.line & "_" & $info.col & "_" & $symCount()
    tmpDecl = newCIRNode(info, cnkVarTy)
    var sd = newCIRNode(info, cnkSymDef)
    sd.add(newCIRSym(info, tmpName))
    sd.add(newCIRSym(info, selType))
    tmpDecl.add(sd)
    tmpDecl.add(n.getArg(0))
    selRef = newCIRSym(info, tmpName)

  var ifNode = newCIRNode(info, cnkIfStmt)
  for i in 1 ..< n.args.len:
    let branch = n.getArg(i)
    case branch.kind
    of cnkOfBranch:
      {.assume: branch.args.len >= 1.}
      let cond = buildOfBranchCond(branch.info, selRef, branch.getArg(0))
      var elifNode = newCIRNode(branch.info, cnkElifBranch)
      elifNode.add(cond)
      if branch.args.len > 1:
        elifNode.add(branch.getArg(1))
      ifNode.add(elifNode)
    of cnkElifBranch, cnkElse:
      ifNode.add(branch)
    else:
      discard

  if needTemp:
    var stmts = newCIRNode(info, cnkStmtList)
    stmts.add(tmpDecl)
    stmts.add(ifNode)
    n = stmts
  else:
    n = ifNode

  cache.resolveNode(n, inFunc = inFunc)

proc assignBranchResult(branchBody: var CIRNode, tmpSym: CIRNode) =
  if branchBody.kind == cnkStmtList and branchBody.args.len > 0:
    assignBranchResult(branchBody.getArg(^1), tmpSym)
  else:
    var asgn = newCIRNode(branchBody.info, cnkAsgn)
    asgn.add(tmpSym)
    asgn.add(branchBody)
    branchBody = asgn

proc firstBranchValue(ifNode: CIRNode): CIRNode =
  if ifNode.args.len == 0:
    return newCIRNode(ifNode.info, cnkEmpty)
  let b = ifNode.getArg(0)
  var cur = if b.kind == cnkElifBranch and b.args.len > 1: b.getArg(1)
            elif b.kind == cnkElse and b.args.len > 0: b.getArg(0)
            else: newCIRNode(ifNode.info, cnkEmpty)
  while cur.kind in {cnkStmtList, cnkStmtListExpr} and cur.args.len > 0:
    cur = cur.getArg(^1)
  result = cur

proc hoistIfExpr(cache: var TypeCache, expr: var CIRNode, hoisted: var seq[CIRNode], inFunc: bool) =
  case expr.kind
  of cnkIfStmt:
    var sample = firstBranchValue(expr)
    cache.resolveNode(sample, inFunc = inFunc)
    let ifType = cache.inferTypeOrAdd(sample)
    let tmpName = "`ifTmp_" & $expr.info.line & "_" & $expr.info.col & "_" & $symCount()
    var tmpDecl = newCIRNode(expr.info, cnkVarTy)
    var sd = newCIRNode(expr.info, cnkSymDef)
    sd.add(newCIRSym(expr.info, tmpName))
    sd.add(newCIRSym(expr.info, ifType))
    tmpDecl.add(sd)

    let tmpSym = newCIRSym(expr.info, tmpName)
    for branch in expr.args.mitems:
      if branch.kind == cnkElifBranch and branch.args.len > 1:
        assignBranchResult(branch.getArg(1), tmpSym)
      elif branch.kind == cnkElse and branch.args.len > 0:
        assignBranchResult(branch.getArg(0), tmpSym)

    hoisted.add(tmpDecl)
    hoisted.add(expr)
    expr = tmpSym
  of cnkStmtListExpr:
    if expr.args.len > 0:
      let lastIdx = expr.args.len - 1
      for i in 0 ..< lastIdx:
        if i < expr.args.len:
          hoisted.add(expr.getArg(i))
      if expr.args.len > 0:
        expr = expr.getArg(^1)
        cache.hoistIfExpr(expr, hoisted, inFunc)
  of cnkSym, cnkRSym, cnkIntLit, cnkUintLit, cnkCharLit, cnkFloatLit, cnkBoolLit, cnkEmpty:
    discard
  else:
    let startIdx = if expr.kind in {cnkCall, cnkInfix, cnkPrefix, cnkConv}: 1 else: 0
    for i in startIdx ..< expr.args.len:
      cache.hoistIfExpr(expr.getArg(i), hoisted, inFunc)

proc wrapHoisted(cache: var TypeCache, n: var CIRNode, hoisted: seq[CIRNode], inFunc: bool): bool =
  if hoisted.len == 0:
    return false
  var stmts = newCIRNode(n.info, cnkStmtList)
  for h in hoisted:
    stmts.add(h)
  stmts.add(n)
  n = stmts
  cache.resolveNode(n, inFunc = inFunc)
  return true

proc resolveNode(cache: var TypeCache, n: var CIRNode, inFunc = false) =
  case n.kind
  of cnkSym:
    cache.resolveSymbol(n)
  of cnkShaderName:
    setProgramName(n.getArg(0).name)
  of cnkRSym, cnkIntLit, cnkUintLit, cnkCharLit, cnkFloatLit, cnkBoolLit,
     cnkDiscardStmt, cnkEmpty, cnkContinueStmt, cnkBreakStmt, cnkWritOnly,
     cnkReadOnly:
    discard
  of cnkSymDef:
    cache.registerDefinition(n)
  of cnkUniform:
    cache.registerUniform(n)
  of cnkSSBO:
    cache.registerSSBO(n)
  of cnkTexture:
    cache.registerTexture(n)
  of cnkGlobalIndex:
    cache.registerGlobalIndex(n)
  of cnkFragmentOutput:
    cache.registerFragment(n)
  of cnkVertexOutput:
    cache.registerVertex(n)
  of cnkVertexVarying:
    cache.registerVertexVarying(n)
  of cnkVertexInput:
    cache.registerVertexInput(n)
  of cnkFragmentInput:
    cache.registerFragmentInput(n)
  of cnkTriggerGLSL33Transpilation:
    addTranspilation(tmGLSL33)
  of cnkTriggerCLTranspilation:
    addTranspilation(tmOpenCL)
  of cnkVarTy:
    if n.args.len > 1:
      var hoisted: seq[CIRNode] = @[]
      cache.hoistIfExpr(n.getArg(1), hoisted, inFunc)
      if cache.wrapHoisted(n, hoisted, inFunc): return
    for arg in n.args.mitems:
      cache.resolveNode(arg, inFunc = inFunc)
  of cnkReturnStmt:
    if n.args.len > 0 and n.getArg(0).kind != cnkEmpty:
      var hoisted: seq[CIRNode] = @[]
      cache.hoistIfExpr(n.getArg(0), hoisted, inFunc)
      if cache.wrapHoisted(n, hoisted, inFunc): return
    for arg in n.args.mitems:
      cache.resolveNode(arg, inFunc = inFunc)
  of cnkAsgn:
    var hoisted: seq[CIRNode] = @[]
    cache.hoistIfExpr(n.getArg(1), hoisted, inFunc)
    if cache.wrapHoisted(n, hoisted, inFunc): return
    cache.resolveNode(n.getArg(0), inFunc=inFunc)
    cache.resolveNode(n.getArg(1), inFunc=inFunc)
    let ty = cache.inferTypeOrAdd(n.getArg(0))
    if cache.typeKind(ty) == ContainerType:
      reportError n.info, "Can't assign a container to a variable. This would cause aliasing on GPU."
  of cnkInfix:
    if n.getArg(0).name.isInplaceOperator:
      cache.resolveNode(n.getArg(1), inFunc = inFunc)
      cache.resolveNode(n.getArg(2), inFunc = inFunc)
      let lhsType = cache.inferTypeOrAdd(n.getArg(1))
      let rhsType = cache.inferTypeOrAdd(n.getArg(2))
      if not isInplaceTypeCompatible(cache, lhsType, rhsType):
        reportError n.info, "In-place operator `" & n.getArg(0).name &
          "` requires matching scalar types or a compatible vector/scalar pair; got `" &
          lhsType & "` and `" & rhsType & "`."
    else:
      if not inFunc:
        reportError n.info, "Top level statements are unsupported on GPU."
      cache.resolveCall(n)

  of cnkCall, cnkPrefix:
    if not inFunc:
      reportError n.info, "Top level statements are unsupported on GPU."
    cache.resolveCall(n)
  of cnkDotExpr:
    cache.resolveNode(n.getArg(0), inFunc = inFunc)
  of cnkFuncDef:
    cache.resolveNode(n.getArg(1), inFunc = true)
    cache.resolveNode(n.getArg(3), inFunc = true)
  of cnkForStmt:
    cache.resolveNode(n.getArg(0), inFunc = inFunc)
    
    # Loop info
    cache.resolveNode(n.getArg(1).getArg(1), inFunc = inFunc)
    cache.resolveNode(n.getArg(1).getArg(2), inFunc = inFunc)
    cache.resolveNode(n.getArg(2), inFunc = inFunc)
    
    # Can't fail since the structure is already valid, just there to satisfy nimony
    if n.getArg(2).args.len > 0:
      let endInfo = LineInfo(line: n.getArg(2).getArg(^1).info.line+1, col: 0)
      cache.extendLifetime(n.getArg(0).getArg(0).getArg(0), endInfo)

      # Also extend the lifetime of the loop start and end position, to avoid them being recycled befors the end of the loop
      cache.extendLifetime(n.getArg(1).getArg(1), endInfo)
      cache.extendLifetime(n.getArg(1).getArg(2), endInfo)
  of cnkTypeEqv:
    cache.equivalences[n.getArg(0).name] = n.getArg(1).name
  of cnkCaseStmt:
    if not inFunc:
      reportError n.info, "Top level statements are unsupported on GPU."
    cache.lowerCaseStmt(n, inFunc)
  of cnkBracket:
    if not inFunc:
      reportError n.info, "Top level statements are unsupported on GPU."
    if n.args.len > 0 and n.getArg(0).kind == cnkSym:
      discard cache.getTypeId(n.getArg(0))
    for i in 1..<n.args.len:
      cache.resolveNode(n.getArg(i), inFunc = inFunc)
  of cnkObjConstr:
    if not inFunc:
      reportError n.info, "Top level statements are unsupported on GPU."
    if n.args.len > 0 and n.getArg(0).kind == cnkSym:
      discard cache.getTypeId(n.getArg(0))
    for i in 1..<n.args.len:
      {.assume: i < n.args.len and n.getArg(i).args.len >= 2.}
      cache.resolveNode(n.getArg(i).getArg(1), inFunc = inFunc)
      {.assume: i < n.args.len and n.getArg(i).args.len >= 2.}
      n.getArg(i).getArg(0).n = firstDotPart(n.getArg(i).getArg(0).name)
  else:
    if not inFunc and n.kind notin {cnkStmtList, cnkSection}:
      reportError n.info, "Top level statements are unsupported on GPU."
    for arg in n.args.mitems:
      cache.resolveNode(arg, inFunc = inFunc)

proc semPass*(cache: var TypeCache, root: var CIRNode) =
  cache.resolveNode(root, inFunc=false)
