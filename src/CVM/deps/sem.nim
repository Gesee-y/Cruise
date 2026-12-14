  # ###################################################################################################################################### #
 # ############################################################ SEMANTIC PASS ########################################################### #
# ###################################################################################################################################### #

proc resolveSymbol(cache: var TypeCache, n: CIRNode) =
  let isType = n.name in cache.functions or n.name in cache.nameToId or n.name in cache.equivalences
  if cache.variables.getOrDefault(n.name, -1) < 0:    
    if isType:
      if cache.getType(n.name).kind == RefType:
        reportSemError n.info, "Ref types are not allowed on GPU: `" & n.name & "`."

      return
    else:
      reportSemError n.info, """Unable to resolve symbol `""" & n.name & """`. May be a symbol inaccessible from the current module or not natively supported by GPU"""

  try:
    cache.liveness[n.name].dead = n.info
  except:
    discard

proc extendLifetime(cache: var TypeCache, n: CIRNode, pos: LineInfo) =
  if n.kind in {cnkSym, cnkSymDef}:
    try:
      let name = if n.kind == cnkSymDef: n.args[0].name else: n.name
      cache.liveness[name].dead = pos
    except:
      discard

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
  let elemSize = if elemId >= 0: max(1, cache.instances[elemId].size) else: 4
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
  let ty = n.args[1].name
  let vname = n.args[0].name
  let tyName = cache.equivalences.getOrDefault(ty, ty)
  var typeId = cache.nameToId.getOrDefault(tyName, -1)
  if typeId < 0:
    let shortName = ty.split(".")[0]
    let shortEq = cache.equivalences.getOrDefault(shortName, shortName)
    typeId = cache.nameToId.getOrDefault(shortEq, -1)
  if typeId < 0:
    typeId = cache.ensureArrayType(tyName)
  if typeId < 0:
    if n.args[1].kind == cnkSym:
      cache.addMissingType(n.args[1].symId)
    reportSemError n.info, "Unknown type `" & tyName & "` for variable/uniform `" & vname  & "`. Maybe the type is not native to GPU or undeclared in the current module."
    return false

  if cache.instances[typeId].kind in {ProcType, RefType}:
    reportSemError n.info, "Can't declare variable `" & vname & "` of type `" & tyName & "` `ref` or `proc` because pointers are unsupported."
    return false
  if not allowContainer and cache.instances[typeId].kind == ContainerType and cache.instances[typeId].alias:
    reportSemError n.info, "Container type `" & tyName & "` for `" & vname & "` is only supported on `{.ssbo.}` shader parameters."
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

proc registerDefinition(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].name
  if cache.isValidDefinition(n):
    let typeId = cache.getTypeId(n.args[1])
    cache.variables[vname] = typeId
    cache.liveness[vname] = CLiveness(birth: n.args[0].info, dead: n.args[0].info)

proc registerUniform(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].args[0].name
  if cache.isValidDefinition(n.args[0]):
    let typeId = cache.getTypeId(n.args[0].args[1])
    cache.variables[vname] = typeId
    cache.liveness[vname] = CLiveness(birth: n.args[0].info, dead: n.args[0].info)
    cache.addUniform(vname, typeId)

proc registerFragment(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].name
  let tyName = cache.getTypeName(n.args[1])
  if tyName != "vec4f":
    reportSemError n.info, "Fragment shader output should be a `vec4f`"
  if cache.isValidDefinition(n):
    let typeId = cache.getTypeId(n.args[1])
    cache.variables[vname] = typeId
    cache.shaderParams.fragOut = vname
    cache.liveness[vname] = CLiveness(birth: n.args[0].info, dead: n.args[0].info)

proc addShaderBlockItem(items: var seq[ShaderBlockItem], name, typeName: string,
                        size: int, info: LineInfo) =
  var offset = 0
  for item in items:
    offset = max(offset, item.offset + item.size)
  if offset + size > 128:
    reportSemError info, "Shader input/output block exceeds 128 bytes"
    return
  items.add ShaderBlockItem(name: name, typeName: typeName,
                            offset: offset, size: size)

proc registerVertex(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].name
  if cache.isValidDefinition(n):
    let typeId = cache.getTypeId(n.args[1])
    cache.variables[vname] = typeId
    cache.shaderParams.vertOut = vname
    cache.liveness[vname] = CLiveness(birth: n.args[0].info, dead: n.args[0].info)

proc registerVertexVarying(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].name
  if cache.isValidDefinition(n):
    let typeId = cache.getTypeId(n.args[1])
    cache.variables[vname] = typeId
    let size = max(1, cache.getType(typeId).size)
    addShaderBlockItem(cache.shaderParams.vertVaryings, vname, cache.getTypeName(n.args[1]), size, n.info)
    cache.liveness[vname] = CLiveness(birth: n.args[0].info, dead: n.args[0].info)

proc registerFragmentInput(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].name
  if cache.isValidDefinition(n):
    let typeId = cache.getTypeId(n.args[1])
    cache.variables[vname] = typeId
    let size = max(1, cache.getType(typeId).size)
    addShaderBlockItem(cache.shaderParams.fragInputs, vname, cache.getTypeName(n.args[1]), size, n.info)
    cache.liveness[vname] = CLiveness(birth: n.args[0].info, dead: n.args[0].info)

proc registerVertexInput(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].name
  if cache.isValidDefinition(n):
    let typeId = cache.getTypeId(n.args[1])
    cache.variables[vname] = typeId
    let size = max(1, cache.getType(typeId).size)
    addShaderBlockItem(cache.shaderParams.vertInputs, vname, cache.getTypeName(n.args[1]), size, n.info)
    cache.liveness[vname] = CLiveness(birth: n.args[0].info, dead: n.args[0].info)

proc registerSSBO(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].name
  if cache.isValidDefinition(n, allowContainer = true):
    let typeId = cache.getTypeId(n.args[1])
    cache.variables[vname] = typeId
    cache.liveness[vname] = CLiveness(birth: n.args[0].info, dead: n.args[0].info)
    cache.addSSBO(vname, typeId)

proc registerTexture(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].args[0].name
  if cache.isValidDefinition(n.args[0]):
    let typeId = cache.nameToId.getOrDefault("sampler2D", -1)
    cache.variables[vname] = typeId
    cache.addTexture(vname, typeId)

proc registerGlobalIndex(cache: var TypeCache, n: CIRNode) =
  let vname = n.args[0].name
  if cache.isValidDefinition(n):
    let typeId = cache.getTypeId(n.args[1])
    cache.variables[vname] = typeId
    cache.liveness[vname] = CLiveness(birth: n.args[0].info, dead: n.args[0].info)
    cache.addGlobalIndex(vname, typeId)

proc isWildCardType(ty: string): bool =
  return ty == "int" or ty == "float" or ty == "uint"

proc isInplaceOperator(op: string): bool =
  op.startsWith("+=") or op.startsWith("-=") or
    op.startsWith("*=") or op.startsWith("/=")

proc inplaceBaseOperator(op: string): string =
  if op.isInplaceOperator: $op[0] else: ""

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
    return cache.getType(lhsType).size == cache.getType(rhsType).size
  if lhsType.isVectorTypeName:
    let component = lhsType[^1]
    return cache.getType(rhsType).size == 4 and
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
      reportSemError info, "Multiple type for call argument at `" & $pos & "`: `" & tyStr  & "`."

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
    let typeId = cache.variables.getOrDefault(node.name, -1)
    if typeId < 0:
      reportSemError node.info, "Failed to get symbol type `" & node.name & "`."
      return 
    result = cache.instances[typeId].name
      
  of cnkDotExpr:
    var r = cache.inferTypeOrAdd(node.args[0])
    var current = node.args[1]
    var fields: seq[string] = @[]

    while current.kind == cnkDotExpr:
      # Since fields name are unique and already validated
      # We can normalize them to only the first part of the Nimony's symbol
      let f = current.args[0].name.split(".")[0]
      current = current.args[1]
      fields.add(f)
    
    fields.add(current.name.split(".")[0])
    result = cache.getType(r, fields).name

  of cnkObjConstr, cnkBracket:
    result = node.args[0].name

  of cnkArrAt:
    let t = cache.inferTypeOrAdd(node.args[0])
    result = cache.getType(t).returnType

  of cnkInfix:
    if node.args[0].name.isInplaceOperator:
      result = cache.inferTypeOrAdd(node.args[1])
    else:
      if node.args[0].kind == cnkSym:
        resolveCall(cache, node)
      let tid = node.args[0].tid
      if tid >= 0 and tid < cache.instances.len:
        result = cache.instances[tid].returnType

  of cnkPrefix, cnkCall:
    if node.args[0].kind == cnkSym:
      resolveCall(cache, node)
    
    let tid = node.args[0].tid
    if tid >= 0 and tid < cache.instances.len:
      result = cache.instances[tid].returnType

  of cnkConv:
    result = node.args[0].name

  of cnkFma, cnkRsqrt:
    var operand = node.args[0]
    result = cache.inferTypeOrAdd(operand)
    
  else:
    reportSemError node.info, "Failed to infer type of expression ```" & renderIR(node) & "```."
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
    let typeId = cache.variables.getOrDefault(node.name, -1)
    result = cache.instances[typeId].name
  of cnkRSym:
    result = cache.instances[node.tid].name
  of cnkDotExpr:
    var r = cache.inferType(node.args[0])
    var current = node.args[1]
    var fields: seq[string] = @[]

    while current.kind == cnkDotExpr:
      let f = current.args[0].name.split(".")[0]
      current = current.args[1]
      fields.add(f)
    
    fields.add(current.name.split(".")[0])
    result = cache.getType(r, fields).name

  of cnkObjConstr, cnkBracket:
    result = node.args[0].name

  of cnkArrAt:
    let t = cache.inferType(node.args[0])
    result = cache.getType(t).returnType

  of cnkInfix:
    if node.args[0].name.isInplaceOperator:
      result = cache.inferType(node.args[1])
    else:
      let tid = node.args[0].tid
      if tid >= 0 and tid < cache.instances.len:
        result = cache.instances[tid].returnType

  of cnkPrefix, cnkCall:
    let tid = node.args[0].tid
    if tid >= 0 and tid < cache.instances.len:
      result = cache.instances[tid].returnType

  of cnkConv:
    result = node.args[0].name

  of cnkFma, cnkRsqrt:
    var operand = node.args[0]
    result = cache.inferType(operand)
    
  else:
    return

  result = cache.equivalences.getOrDefault(result, result)

proc resolveProc*(c: TypeCache, n: CIRNode, argTypes: seq[string]): int =
  let fullName = n.args[0].name
  let shortName = fullName.split(".")[0]
  let name = if shortName in c.functions: shortName else: fullName

  if name notin c.functions:
    reportSemError n.info, "Unknown function `" & name & "`. Maybe the function is not native to GPU or not declared in the current module."
    return -1
  
  let overload = c.functions.getOrDefault(name)
  if overload.nodes.len == 0:
    return -1

  var currentNodeId = 0
  result = overload.nodes[0].tid
  var pos = 0
  
  for argTy in argTypes:
    var nextId = overload.nodes[currentNodeId].children.getOrDefault(argTy, -1)
    if nextId < 0 and isWildCardType(argTy):
      let ty = overload.nodes[currentNodeId].findSimilar(argTy, n.args[pos].info, pos)
      nextId = overload.nodes[currentNodeId].children.getOrDefault(ty, -1)
    if nextId < 0 and name in ["==", "!=", "<", "<="] and c.getType(argTy).kind == EnumType:
      nextId = overload.nodes[currentNodeId].children.getOrDefault("int32", -1)
    
    if nextId >= 0:
      currentNodeId = nextId
      result = overload.nodes[currentNodeId].tid
    else:
      if overload.nodes[0].tid >= 0:
        return overload.nodes[0].tid

      var argStr = argTypes.join(", ")
      reportSemError n.info, "Unknown overload for function `" & name & "`. Maybe arguments of types " & argStr & " are unsupported."
      return -1

    inc pos

proc resolveCall(cache: var TypeCache, n: var CIRNode) =
  let fullName = n.args[0].name
  let shortName = fullName.split(".")[0]
  let funcName = if shortName in cache.functions: shortName else: fullName
  var argTypes: seq[string] = @[]

  for i in 1 ..< n.args.len:
    cache.resolveNode(n.args[i], inFunc=true)
    argTypes.add(cache.inferTypeOrAdd(n.args[i]))
    
  let procId = cache.resolveProc(n, argTypes)
  n.args[0] = newCIRRSym(n.args[0].info, funcName, procId)

proc makeCaseInfix(info: LineInfo, op: string, lhs, rhs: CIRNode): CIRNode =
  result = newCIRNode(info, cnkInfix)
  result.add(newCIRSym(info, op))
  result.add(lhs)
  result.add(rhs)

proc buildRangeMatchCond(info: LineInfo, selRef, item: CIRNode): CIRNode =
  if item.kind == cnkRange and item.args.len >= 2:
    let geLow = makeCaseInfix(info, "<=", item.args[0], selRef)
    let leHigh = makeCaseInfix(info, "<=", selRef, item.args[1])
    result = makeCaseInfix(info, "and", geLow, leHigh)
  else:
    result = makeCaseInfix(info, "==", selRef, item)

proc buildOfBranchCond(info: LineInfo, selRef, rangesNode: CIRNode): CIRNode =
  assert rangesNode.args.len > 0, "Case `of` branch must have at least one range/value."
  result = buildRangeMatchCond(info, selRef, rangesNode.args[0])
  for i in 1 ..< rangesNode.args.len:
    let nextCond = buildRangeMatchCond(info, selRef, rangesNode.args[i])
    result = makeCaseInfix(info, "or", result, nextCond)

proc lowerCaseStmt(cache: var TypeCache, n: var CIRNode, inFunc: bool) =
  cache.resolveNode(n.args[0], inFunc = inFunc)
  let selType = cache.inferTypeOrAdd(n.args[0])
  let info = n.info

  var needTemp = n.args[0].kind notin {cnkSym, cnkRSym}
  var selRef = n.args[0]
  var tmpDecl = default(CIRNode)
  if needTemp:
    let tmpName = "`caseSel_" & $info.line & "_" & $info.col & "_" & $cache.variables.len
    tmpDecl = newCIRNode(info, cnkVarTy)
    var sd = newCIRNode(info, cnkSymDef)
    sd.add(newCIRSym(info, tmpName))
    sd.add(newCIRSym(info, selType))
    tmpDecl.add(sd)
    tmpDecl.add(n.args[0])
    selRef = newCIRSym(info, tmpName)

  var ifNode = newCIRNode(info, cnkIfStmt)
  for i in 1 ..< n.args.len:
    let branch = n.args[i]
    case branch.kind
    of cnkOfBranch:
      let cond = buildOfBranchCond(branch.info, selRef, branch.args[0])
      var elifNode = newCIRNode(branch.info, cnkElifBranch)
      elifNode.add(cond)
      if branch.args.len > 1:
        elifNode.add(branch.args[1])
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
    assignBranchResult(branchBody.args[^1], tmpSym)
  else:
    var asgn = newCIRNode(branchBody.info, cnkAsgn)
    asgn.add(tmpSym)
    asgn.add(branchBody)
    branchBody = asgn

proc firstBranchValue(ifNode: CIRNode): CIRNode =
  if ifNode.args.len == 0:
    return newCIRNode(ifNode.info, cnkEmpty)
  let b = ifNode.args[0]
  var cur = if b.kind == cnkElifBranch and b.args.len > 1: b.args[1]
            elif b.kind == cnkElse and b.args.len > 0: b.args[0]
            else: newCIRNode(ifNode.info, cnkEmpty)
  while cur.kind in {cnkStmtList, cnkStmtListExpr} and cur.args.len > 0:
    cur = cur.args[^1]
  result = cur

proc hoistIfExpr(cache: var TypeCache, expr: var CIRNode, hoisted: var seq[CIRNode], inFunc: bool) =
  case expr.kind
  of cnkIfStmt:
    var sample = firstBranchValue(expr)
    cache.resolveNode(sample, inFunc = inFunc)
    let ifType = cache.inferTypeOrAdd(sample)
    let tmpName = "`ifTmp_" & $expr.info.line & "_" & $expr.info.col & "_" & $cache.variables.len
    var tmpDecl = newCIRNode(expr.info, cnkVarTy)
    var sd = newCIRNode(expr.info, cnkSymDef)
    sd.add(newCIRSym(expr.info, tmpName))
    sd.add(newCIRSym(expr.info, ifType))
    tmpDecl.add(sd)

    let tmpSym = newCIRSym(expr.info, tmpName)
    for branch in expr.args.mitems:
      if branch.kind == cnkElifBranch and branch.args.len > 1:
        assignBranchResult(branch.args[1], tmpSym)
      elif branch.kind == cnkElse and branch.args.len > 0:
        assignBranchResult(branch.args[0], tmpSym)

    hoisted.add(tmpDecl)
    hoisted.add(expr)
    expr = tmpSym
  of cnkStmtListExpr:
    if expr.args.len > 0:
      for i in 0 ..< expr.args.len - 1:
        hoisted.add(expr.args[i])
      expr = expr.args[^1]
      cache.hoistIfExpr(expr, hoisted, inFunc)
  of cnkSym, cnkRSym, cnkIntLit, cnkUintLit, cnkCharLit, cnkFloatLit, cnkBoolLit, cnkEmpty:
    discard
  else:
    let startIdx = if expr.kind in {cnkCall, cnkInfix, cnkPrefix, cnkConv}: 1 else: 0
    for i in startIdx ..< expr.args.len:
      cache.hoistIfExpr(expr.args[i], hoisted, inFunc)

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
    cache.programName = n.args[0].name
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
    cache.transpilation.incl(tmGLSL33)
  of cnkTriggerCLTranspilation:
    cache.transpilation.incl(tmOpenCL)
  of cnkVarTy:
    if n.args.len > 1:
      var hoisted: seq[CIRNode] = @[]
      cache.hoistIfExpr(n.args[1], hoisted, inFunc)
      if cache.wrapHoisted(n, hoisted, inFunc): return
    for arg in n.args.mitems:
      cache.resolveNode(arg, inFunc = inFunc)
  of cnkReturnStmt:
    if n.args.len > 0 and n.args[0].kind != cnkEmpty:
      var hoisted: seq[CIRNode] = @[]
      cache.hoistIfExpr(n.args[0], hoisted, inFunc)
      if cache.wrapHoisted(n, hoisted, inFunc): return
    for arg in n.args.mitems:
      cache.resolveNode(arg, inFunc = inFunc)
  of cnkAsgn:
    var hoisted: seq[CIRNode] = @[]
    cache.hoistIfExpr(n.args[1], hoisted, inFunc)
    if cache.wrapHoisted(n, hoisted, inFunc): return
    cache.resolveNode(n.args[0], inFunc=inFunc)
    cache.resolveNode(n.args[1], inFunc=inFunc)

    let ty = cache.inferTypeOrAdd(n.args[0])
    if cache.getType(ty).kind == ContainerType:
      reportSemError n.info, "Can't assign a container to a variable. This would cause aliasing on GPU."
  of cnkInfix:
    if n.args.len == 3 and n.args[0].name.isInplaceOperator:
      cache.resolveNode(n.args[1], inFunc = inFunc)
      cache.resolveNode(n.args[2], inFunc = inFunc)
      let lhsType = cache.inferTypeOrAdd(n.args[1])
      let rhsType = cache.inferTypeOrAdd(n.args[2])
      if not isInplaceTypeCompatible(cache, lhsType, rhsType):
        reportSemError n.info, "In-place operator `" & n.args[0].name &
          "` requires matching scalar types or a compatible vector/scalar pair; got `" &
          lhsType & "` and `" & rhsType & "`."
    else:
      if not inFunc:
        reportSemError n.info, "Top level statements are unsupported on GPU."
      cache.resolveCall(n)

  of cnkCall, cnkPrefix:
    if not inFunc:
      reportSemError n.info, "Top level statements are unsupported on GPU."
    cache.resolveCall(n)
  of cnkDotExpr:
    cache.resolveNode(n.args[0], inFunc = inFunc)
  of cnkFuncDef:
    cache.resolveNode(n.args[1], inFunc = true)
    cache.resolveNode(n.args[3], inFunc = true)
  of cnkForStmt:
    cache.resolveNode(n.args[0], inFunc = inFunc)
    
    # Loop info
    if n.args[1].args.len >= 3:
      cache.resolveNode(n.args[1].args[1], inFunc = inFunc)
      cache.resolveNode(n.args[1].args[2], inFunc = inFunc)
    cache.resolveNode(n.args[2], inFunc = inFunc)
    
    # Can't fail since the structure is already valid, just there to satisfy nimony
    let endInfo = LineInfo(line: n.args[2].args[^1].info.line+1, col: 0)
    cache.extendLifetime(n.args[0].args[0].args[0], endInfo)

    # Also extend the lifetime of the loop start and end position, to avoid them being recycled befors the end of the loop
    cache.extendLifetime(n.args[1].args[1], endInfo)
    cache.extendLifetime(n.args[1].args[2], endInfo)
  of cnkTypeEqv:
    cache.equivalences[n.args[0].name] = n.args[1].name
  of cnkCaseStmt:
    if not inFunc:
      reportSemError n.info, "Top level statements are unsupported on GPU."
    cache.lowerCaseStmt(n, inFunc)
  of cnkBracket:
    if not inFunc:
      reportSemError n.info, "Top level statements are unsupported on GPU."
    if n.args.len > 0 and n.args[0].kind == cnkSym:
      discard cache.getTypeId(n.args[0])
    for i in 1..<n.args.len:
      cache.resolveNode(n.args[i], inFunc = inFunc)
  of cnkObjConstr:
    if not inFunc:
      reportSemError n.info, "Top level statements are unsupported on GPU."
    if n.args.len > 0 and n.args[0].kind == cnkSym:
      discard cache.getTypeId(n.args[0])
    for i in 1..<n.args.len:
      cache.resolveNode(n.args[i].args[1], inFunc = inFunc)
      n.args[i].args[0].n = n.args[i].args[0].name.split(".")[0]
  else:
    if not inFunc and n.kind notin {cnkStmtList, cnkSection}:
      reportSemError n.info, "Top level statements are unsupported on GPU."
    for arg in n.args.mitems:
      cache.resolveNode(arg, inFunc = inFunc)

proc semPass*(cache: var TypeCache, root: var CIRNode) =
  cache.resolveNode(root, inFunc=false)
