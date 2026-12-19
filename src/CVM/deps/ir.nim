  # ###################################################################################################################################### #
 # ############################################################ CODE IR ################################################################# #
# ###################################################################################################################################### #

import std/[strutils, sequtils]

const MAIN_ENTRY_NAME = "main"
const SYSTEM_MODULE = "sysvq"

type
  CIRNodeKind* = enum
    cnkNone, cnkTriggerCLTranspilation, cnkTriggerGLSL33Transpilation
    cnkStmtList, cnkShaderName, cnkFragmentOutput, cnkVertexOutput, cnkVertexVarying, cnkVertexInput, cnkFragmentInput
    cnkSection
    cnkDecl, cnkFuncSig, cnkFuncDef
    cnkCall
    cnkObjConstr, cnkKv
    cnkBracketExpr
    cnkDotExpr
    cnkIfStmt, cnkElifBranch
    cnkForStmt
    cnkWhileStmt
    cnkReturnStmt
    cnkSym, cnkRSym, cnkSymDef, cnkUniform, cnkBuffer, cnkSampler, cnkImage, cnkArray
    cnkHiddenDeref
    cnkPar
    cnkIntLit
    cnkCharLit
    cnkUintLit
    cnkFloatLit
    cnkBoolLit
    cnkInfix
    cnkFma
    cnkRsqrt
    cnkPrefix
    cnkArrAt, cnkArrAsgnAt
    cnkAsgn
    cnkParams
    cnkBreakStmt
    cnkContinueStmt
    cnkCast
    cnkConv
    cnkBracket
    cnkTypeEqv
    cnkConstDef, cnkTypeDef, cnkIdentDef
    cnkCaseStmt, cnkRange
    cnkOfBranch, cnkDefaultBranch
    cnkElse
    cnkHiddenStdConv
    cnkHiddenSubConv
    cnkHiddenCallConv
    cnkStmtListExpr
    cnkEmpty
    cnkDiscardStmt
    cnkWritOnly, cnkReadOnly, cnkSSBO, cnkTexture
    cnkVarTy, cnkGlobalIndex, cnkLocalIndex, cnkLocalSize

  GPUPragma* = enum
    gpUniform
    gpUniformRead
    gpUniformWrite
    gpSSBO
    gpTexture
    gpGlobalIndex
    gpFrag
    gpVert
    gpVertVarying
    gpVertIn
    gpFragIn

  CIRNode* = object
    ## A single node in the Cruise IR tree.
    ##
    ## Every node carries a `src` field populated during transpilation so
    ## that later passes (liveness analysis, register allocation) can
    ## operate directly on the tree without flattening it first.
    src*: LineInfo ## source position assigned during processNode
    case kind*: CIRNodeKind
    of cnkSym:
      na: string
      symId*: SymId
    of cnkRSym:
      n: string
      tid*: int
    of cnkIntLit:
      intVal*: int
    of cnkCharLit:
      charVal*: char
    of cnkUintLit:
      uintVal*: uint
    of cnkFloatLit:
      floatVal*: float
    of cnkBoolLit:
      boolVal*: bool
    of cnkDiscardStmt, cnkEmpty, cnkContinueStmt, cnkWritOnly,
        cnkReadOnly: discard
    else:
      args*: seq[CIRNode]

proc newCIRNode*(info: LineInfo, kind: static CIRNodeKind): CIRNode {.inline.} = CIRNode(src: info, kind: kind)
proc add*(a: var CIRNode, b: CIRNode) {.inline.} = a.args.add(b)
proc newCIRSym*(info: LineInfo, name: string, symId: SymId = SymId(0)): CIRNode {.inline.} =
  addSym(name, symId)
  CIRNode(src: info, kind: cnkSym, na: name)
proc newCIRRSym*(info: LineInfo, name: string, tid: int): CIRNode {.inline.} = 
  setSymType(name, tid)
  CIRNode(src: info, kind: cnkRSym, n: name, tid: tid)
proc newCIRIntLit*(info: LineInfo, i: int): CIRNode {.inline.} = CIRNode(src: info, kind: cnkIntLit, intVal: i)
proc newCIRCharLit*(info: LineInfo, i: char): CIRNode {.inline.} = CIRNode(src: info, kind: cnkCharLit, charVal: i)
proc newCIRUintLit*(info: LineInfo, i: uint): CIRNode {.inline.} = CIRNode(src: info, kind: cnkUintLit, uintVal: i)
proc newCIRBoolLit*(info: LineInfo, i: bool): CIRNode {.inline.} = CIRNode(src: info, kind: cnkBoolLit, boolVal: i)
proc newCIRFloatLit*(info: LineInfo, i: float): CIRNode {.inline.} = CIRNode(src: info, kind: cnkFloatLit, floatVal: i)
proc info*(c: CIRNode): LineInfo {.inline.} = c.src
proc name*(c: CIRNode): string =
  case c.kind:
  of cnkSym:
    result = c.na
  of cnkRSym:
    result = c.n
  else:
    result = ""
proc getArg*(c: CIRNode, i: Natural): var CIRNode =
  assert i < c.args.len, "getArg: index `i` is out of bound"
  {.assume: i < c.args.len.}
  c.args[i] 

proc getArg*(c: CIRNode, i: BackwardsIndex): var CIRNode =
  assert i.int <= c.args.len, "getArg: index `i` is out of bound"
  let idx = c.args.len - i.int
  {.assume: idx >= 0.}

  c.getArg(idx) 
proc isSymbol*(c: CIRNode): bool =
  return c.kind in {cnkSym, cnkRSym}
proc isLit*(c: CIRNode): bool =
  return c.kind in {cnkIntLit, cnkUintLit, cnkBoolLit, cnkCharLit, cnkFloatLit}
proc isLeaf*(c: CIRNode): bool =
  return c.isSymbol or c.isLit or c.kind in {cnkDiscardStmt, cnkEmpty, cnkContinueStmt, cnkWritOnly, cnkReadOnly}
proc `==`*(a, b: CIRNode): bool =
  if a.kind != b.kind: return false
  case a.kind:
  of cnkSym, cnkRSym:
    return a.name == b.name
  of cnkIntLit:
    return a.intVal == b.intVal
  of cnkUintLit:
    return a.uintVal == b.uintVal
  of cnkFloatLit:
    return a.floatVal == b.floatVal
  of cnkCharLit:
    return a.charVal == b.charVal
  of cnkBoolLit:
    return a.boolVal == b.boolVal
  of cnkDiscardStmt, cnkEmpty, cnkContinueStmt, cnkWritOnly,
    cnkReadOnly: return true
  else:
    if a.args.len != b.args.len: return false
    for i in 0..<a.args.len:
      let res = a.args[i] == b.args[i]
      if not res: return res

    return true

proc renderIR*(node: CIRNode, indent: int = 0): string =
  let ind = repeat("  ", indent)
  
  case node.kind
  of cnkNone, cnkEmpty:
    result = ""
  of cnkSym:
    result = node.name
  of cnkIntLit:
    result = $node.intVal
  of cnkUintLit:
    result = $node.uintVal
  of cnkFloatLit:
    result = $node.floatVal
  of cnkCharLit:
    result = escape($node.charVal)
  of cnkBoolLit:
    result = if node.boolVal: "true" else: "false"
  of cnkDiscardStmt:
    result = ind & "discard"
  of cnkContinueStmt:
    result = ind & "continue"
  of cnkBreakStmt:
    result = ind & "break"
  of cnkWritOnly:
    result = "writeonly"
  of cnkReadOnly:
    result = "readonly"
  of cnkSymDef:
    if node.args.len >= 2:
      result = renderIR(node.args[0], 0) & ": " & renderIR(node.args[1], 0)
    elif node.args.len == 1:
      result = renderIR(node.args[0], 0)
    else:
      result = ""
  of cnkVarTy:
    result = ind & "var "
    if node.args.len > 0:
      result.add(renderIR(node.args[0], 0))
    if node.args.len > 1:
      result.add(" = " & renderIR(node.args[1], 0))
  of cnkArrAt:
    {.assume: node.args.len >= 2.}
    result = renderIR(node.args[0]) & "[" & renderIR(node.args[1]) & "]"
  of cnkArrAsgnAt:
    {.assume: node.args.len >= 3.}
    result = ind & renderIR(node.args[0]) & "[" & renderIR(node.args[1]) & "] = " & renderIR(node.args[2])
  of cnkAsgn:
    result = ind
    if node.args.len >= 2:
      result.add(renderIR(node.args[0], 0) & " = " & renderIR(node.args[1], 0))
    elif node.args.len == 1:
      result.add(renderIR(node.args[0], 0))
  of cnkInfix:
    if node.args.len >= 3:
      let op = renderIR(node.args[0], 0)
      let left = renderIR(node.args[1], 0)
      let right = renderIR(node.args[2], 0)
      result = "(" & left & " " & op & " " & right & ")"
    elif node.args.len == 2:
      let op = renderIR(node.args[0], 0)
      let arg = renderIR(node.args[1], 0)
      result = "(" & op & " " & arg & ")"
    else:
      result = ""
  of cnkFma:
    if node.args.len == 3:
      result = "fma(" & renderIR(node.args[0]) & ", " &
               renderIR(node.args[1]) & ", " & renderIR(node.args[2]) & ")"
    else:
      result = "fma(?)"
  of cnkRsqrt:
    if node.args.len == 1:
      result = "rsqrt(" & renderIR(node.args[0]) & ")"
    else:
      result = "rsqrt(?)"
  of cnkPrefix:
    if node.args.len >= 2:
      let op = renderIR(node.args[0], 0)
      let val = renderIR(node.args[1], 0)
      result = op & val
    else:
      result = ""
  of cnkCall:
    if node.args.len > 0:
      let fnName = renderIR(node.args[0], 0)
      var argStrs: seq[string] = @[]
      for i in 1..<node.args.len:
        argStrs.add(renderIR(node.args[i], 0))
      result = ind & fnName & "(" & argStrs.join(", ") & ")"
    else:
      result = ""

  of cnkConv:
    {.assume: node.args.len >= 2.}
    let ty = node.args[0].name
    let v = renderIR(node.args[1])
    result = ty & "(" & v & ")"
  of cnkStmtList, cnkSection:
    var lines: seq[string] = @[]
    for child in node.args:
      let rendered = renderIR(child, indent)
      if rendered.len > 0:
        lines.add(rendered)
    result = lines.join("\n")
  of cnkFuncDef:
    var name = ""
    var params = ""
    var retType = "void"
    var body = ""
    if node.args.len > 0: name = renderIR(node.args[0], 0)
    if node.args.len > 1: params = renderIR(node.args[1], 0)
    if node.args.len > 2: retType = renderIR(node.args[2], 0)
    if node.args.len > 3: body = renderIR(node.args[3], indent + 1)
    
    result = ind & "proc " & name & "(" & params & "): " & retType & " =\n" & body
  of cnkParams:
    var paramStrs: seq[string] = @[]
    for arg in node.args:
      paramStrs.add(renderIR(arg, 0))
    result = paramStrs.join(", ")
  of cnkReturnStmt:
    result = ind & "return"
    if node.args.len > 0:
      result.add(" " & renderIR(node.args[0], 0))
  of cnkIfStmt:
    result = ""
    for i, branch in node.args:
      result.add(renderIR(branch, indent))
      if i < node.args.len - 1:
        result.add("\n")
  of cnkElifBranch:
    if node.args.len >= 2:
      let cond = renderIR(node.args[0], 0)
      let body = renderIR(node.args[1], indent + 1)
      result = ind & "elif " & cond & ":\n" & body
    else:
      result = ""
  of cnkElse:
    if node.args.len >= 1:
      let body = renderIR(node.args[0], indent + 1)
      result = ind & "else:\n" & body
    else:
      result = ""
  of cnkWhileStmt:
    if node.args.len >= 2:
      let cond = renderIR(node.args[0], 0)
      let body = renderIR(node.args[1], indent + 1)
      result = ind & "while " & cond & ":\n" & body
    else:
      result = ""
  of cnkForStmt:
    if node.args.len >= 3:
      let iterVar {.used.} = renderIR(node.args[1], 0)
      let body = renderIR(node.args[^1], indent + 1)
      result = ind & "for ...:\n" & body
    else:
      result = ""
  of cnkDotExpr:
    var parts: seq[string] = @[]
    for arg in node.args:
      parts.add(renderIR(arg, 0))
    result = parts.join(".")
  else:
    var childStrs: seq[string] = @[]
    for arg in node.args:
      childStrs.add(renderIR(arg, indent))
    result = ind & "[" & $node.kind & ": " & childStrs.join(", ") & "]"

proc toInfixOp(c: NifCursor): string =
  result = ""
  assert c.exprKind in {AddX, SubX, MulX, DivX, AndX, OrX, XorX, EqX, NeqX, LtX, LeX, InfixX}, "Can't get infix op of an unknown operation: `" & renderNode(c) & "`." 
  case c.exprKind:
  of AddX: return "+"
  of SubX: return "-"
  of MulX: return "*"
  of DivX: return "/"
  of AndX: return "and"
  of OrX: return "or"
  of XorX: return "xor"
  of EqX: return "=="
  of NeqX: return "!="
  of LeX: return "<="
  of LtX: return "<"
  of InfixX: return firstChild(c).symText
  else: return

proc toPrefixOp(c: NifCursor): string =
  result = ""
  assert c.exprKind in {NegX, NotX, PrefixX}, "Can't get prefix op of an unknown operation: `" & renderNode(c) & "`." 
  case c.exprKind:
  of NegX: return "-"
  of NotX: return "not"
  of PrefixX: return firstChild(c).symText
  else: return

proc makeCallIR(c: NifCursor): CIRNode =
  result = newCIRNode(c.info, cnkCall)
  var it = firstChild(c)
  if it.symText.startsWith("[]="):
    result = newCIRNode(c.info, cnkArrAsgnAt)
  elif it.symText.startsWith("[]"):
    result = newCIRNode(c.info, cnkArrAt)
  elif it.symText.startsWith("setShaderName"):
    result = newCIRNode(c.info, cnkShaderName)
    skip it
    result.add newCIRSym(it.info, it.stringValue)
    return 
  elif it.symText.startsWith("setShaderType"):
    # Directly handled by types.nim
    result = newCIRNode(c.info, cnkEmpty)
    return
  elif it.symText.startsWith("translateToGLSL"):
    result = newCIRNode(c.info, cnkTriggerGLSL33Transpilation)
  elif it.symText.startsWith("translateToOpenCL"):
    result = newCIRNode(c.info, cnkTriggerCLTranspilation)
  else:
    result.add(newCIRSym(it.info, it.symText, it.symId))
  skip it

  while it.hasMore:
    result.add(toIR(it))
    skip it

proc makeBranchIR(c: NifCursor): CIRNode =
  var it = c

  case it.otherKind:
  of ElifU:
    result = newCIRNode(it.info, cnkElifBranch)
    var condCur = firstChild(it)
    var bodyCur = condCur
    skip bodyCur

    result.add(toIR(condCur))
    result.add(toIR(bodyCur))
  of ElseU:
    result = newCIRNode(it.info, cnkElse)
    result.add(toIR(firstChild(it)))
  of OfU:
    result = newCIRNode(it.info, cnkOfBranch)
    var n = firstChild(it)
    var rangesNode = newCIRNode(n.info, cnkStmtList)
    if n.otherKind == RangesU:
      var r = firstChild(n)
      while r.hasMore:
        if r.otherKind == RangeU:
          var rng = newCIRNode(r.info, cnkRange)
          var loCur = firstChild(r)
          var hiCur = loCur
          skip hiCur
          rng.add(toIR(loCur))
          rng.add(toIR(hiCur))
          rangesNode.add(rng)
        else:
          rangesNode.add(toIR(r))
        skip r
      skip n
    result.add(rangesNode)
    if n.hasMore:
      result.add(toIR(n))
  else: assert false, "Unknown op"

proc makeCaseIR(c: NifCursor): CIRNode =
  result = newCIRNode(c.info, cnkCaseStmt)
  var it = firstChild(c)
  result.add(toIR(it))
  skip it
  while it.hasMore:
    result.add(makeBranchIR(it))
    skip it

proc makeForIR(c: NifCursor): CIRNode =
  result = newCIRNode(c.info, cnkForStmt)
  var child = firstChild(c)
  let iterCur = child
  skip child
  var varsCur = child
  skip child
  let bodyCur = child
  var vchild = firstChild(varsCur)
  var sec = newCIRNode(varsCur.info, cnkSection)
  var found = false
  while vchild.hasMore:
    if vchild.stmtKind in {VarS, LetS}:
      if found:
        reportError vchild.info, "Can't use more than one iterator in for statement"
        break
      var v = newCIRNode(vchild.info, cnkVarTy)
      var symNode = firstChild(vchild)
      var sd = newCIRNode(symNode.info, cnkSymDef)
      var typ = symNode
      skip typ
      skip typ
      skip typ
      var name = symNode.symText
      sd.add(newCIRSym(symNode.info, name, symNode.symId))
      sd.add(newCIRSym(typ.info, typ.getTypeName, typ.getTypeSymId))
      v.add(sd)

      sec.add(v)
      found = true
    skip vchild

  result.add(sec)

  assert found, "Can't make for loop statement without loop variable"
  if iterCur.exprKind != InfixX or not iterCur.firstChild.symText.contains(".."):
    reportError iterCur.info, "Only `..` and `..<` can be used as iterators" 
    return
  var it = newCIRNode(iterCur.info, cnkInfix)
  var ic = firstChild(iterCur)
  let opStr = ic.symText

  it.add(newCIRSym(ic.info, opStr))
  skip ic # skip op to start operand
  it.add(toIR(ic))
  skip ic # skip start operand to stop operand
  it.add(toIR(ic))

  result.add(it)

  assert bodyCur.stmtKind == StmtsS, "For loop body should be a statement."
  result.add(toIR(bodyCur))

proc fetchGPUPragma(c: NifCursor): set[GPUPragma] =
  result = {}
  var n = c

  n.loopInto:
    var pragmaName = ""
    if n.kind in {Symbol, SymbolDef}:
      pragmaName = n.symText
    else:
      let fc = firstChild(n)
      if fc.kind in {Symbol, SymbolDef}:
        pragmaName = fc.symText

    if pragmaName.len > 0:
      if pragmaName.startsWith("globalIndex"):
        result.incl(gpGlobalIndex)
      elif pragmaName.startsWith("uniform"):
        result.incl(gpUniform)
      elif pragmaName.startsWith("ssbo"):
        result.incl(gpSSBO)
      elif pragmaName.startsWith("fragmentOutput"):
        result.incl(gpFrag)
      elif pragmaName.startsWith("vertexOutput"):
        result.incl(gpVert)
      elif pragmaName.startsWith("vertexVarying"):
        result.incl(gpVertVarying)
      elif pragmaName.startsWith("vertexInput"):
        result.incl(gpVertIn)
      elif pragmaName.startsWith("fragmentInput"):
        result.incl(gpFragIn)
      elif pragmaName.startsWith("texture"):
        result.incl(gpTexture)

    skip n

proc applyGPUFlag(f: var CIRNode, c, pragmas: NifCursor, flags: set[GPUPragma], 
  hasGlobalIndex, hasFragOut, hasVertOut: var bool, wrappers: set[TypeFlag]) =
  if gpUniform in flags:
    reportError pragmas.info, "Can't mark a parameter as uniform."
  if gpSSBO in flags:
    f = newCIRNode(c.info, cnkSSBO)
  if gpTexture in flags:
    f = newCIRNode(c.info, cnkTexture)
  if gpGlobalIndex in flags:
    if not hasGlobalIndex: 
      f = newCIRNode(c.info, cnkGlobalIndex)
      hasGlobalIndex = true
    else:
      reportError pragmas.info, "Can't have multiple global index"
  if gpFrag in flags:
    if not hasFragOut:
      if OutF notin wrappers and VarF notin wrappers:
        reportError pragmas.info, "Fragment shader output should be a `out` or `var` parameter"
      
      f = newCIRNode(c.info, cnkFragmentOutput)
      hasFragOut = true
    else:
      reportError pragmas.info, "Can't have multiple fragment output"
  elif gpVert in flags:
    if not hasVertOut:
      if OutF notin wrappers:
        reportError pragmas.info, "Vertex shader output should be a `out` or `var` parameter"

      f = newCIRNode(c.info, cnkVertexOutput)
      hasVertOut = true
    else:
      reportError pragmas.info, "Can't have multiple vertex output"
  elif gpVertVarying in flags:
    if OutF notin wrappers and VarF notin wrappers:
      reportError pragmas.info, "Vertex shader varying should be a `out` or `var` parameter"

    f = newCIRNode(c.info, cnkVertexVarying)
  elif gpVertIn in flags:
    f = newCIRNode(c.info, cnkVertexInput)
  elif gpFragIn in flags:
    f = newCIRNode(c.info, cnkFragmentInput)

proc getTypeSymId(ty: NifCursor): SymId =
  var n = stripTypeWrappers(ty)
  if n.kind == DotToken: return SymId(0)
  if n.kind in {Symbol, SymbolDef}: return n.symId
  if n.kind == TagLit:
    inc n
    if n.kind in {Symbol, SymbolDef}: return n.symId
  SymId(0)

proc toIR(n: NifCursor): CIRNode =
  var c = n
  result = newCIRNode(n.info, cnkEmpty)
  
  case c.kind:
  of Symbol, SymbolDef:
    result = newCIRSym(c.info, c.symText, c.symId)
  of DotToken: discard
  of IntLit:
    result = newCIRIntLit(c.info, c.intVal)
  of UIntLit:
    result = newCIRUintLit(c.info, c.uintVal)
  of FloatLit:
    result = newCIRFloatLit(c.info, c.floatVal)
  of CharLit:
    result = newCIRCharLit(c.info, c.charLit)
  of LineInfoLit: return
  of TagLit:
    case c.exprKind:
    of ExprX:
      result = toIR(firstChild(c))
    of DotX, DdotX:
      result = newCIRNode(c.info, cnkDotExpr)
      var it = firstChild(c)
      result.add(toIR(it))
      skip it
      result.add(toIR(it))
    of AtX, ArratX:
      result = newCIRNode(c.info, cnkArrAt)
      var it = firstChild(c)
      result.add(toIR(it))
      skip it
      result.add(toIR(it))
    of AconstrX:
      result = newCIRNode(c.info, cnkBracket)
      var it = firstChild(c)
      result.add(newCIRSym(it.info, it.getTypeName, it.getTypeSymId))
      skip it
      while it.hasMore:
        result.add(toIR(it))
        skip it
    of HderefX:
      var it = firstChild(c)
      return toIR(it)
    of CallX, CmdX:
      result = makeCallIR(c)
    of ConvX, HconvX:
      var it = firstChild(c)
      result = newCIRNode(it.info, cnkConv)
      result.add(newCIRSym(it.info, it.getTypeName, it.getTypeSymId))
      skip it
      result.add(toIR(it))
    of TrueX:
      result = newCIRNode(c.info, cnkBoolLit)
      result.boolVal = true
    of FalseX:
      result = newCIRNode(c.info, cnkBoolLit)
      result.boolVal = false
    of AddX, SubX, MulX, DivX, EqX, NeqX, LtX, LeX, AndX, OrX, XorX:
      result = newCIRNode(c.info, cnkInfix)
      var it = firstChild(c)
      result.add(newCIRSym(it.info, c.toInfixOp))
      if c.exprKind notin {AndX, OrX, XorX}: skip it # Skip type

      result.add(toIR(it))
      skip it
      result.add(toIR(it))
    of NotX, NegX:
      var it = firstChild(c)
      result = newCIRNode(c.info, cnkPrefix)
      result.add(newCIRSym(c.info, toPrefixOp(c)))
      if c.exprKind == NegX: skip(it)
      result.add(toIR(it))
    of InfixX:
      result = newCIRNode(c.info, cnkInfix)
      var it = firstChild(c)
      result.add(newCIRSym(it.info, it.symText))
      skip it # Skip op

      result.add(toIR(it))
      skip it
      result.add(toIR(it))
    of PrefixX:
      var it = firstChild(c)
      result = newCIRNode(c.info, cnkPrefix)
      result.add(newCIRSym(it.info, it.symText))
      skip it # skip op
      result.add(toIR(it))
    of SufX:
      var it = firstChild(c)
      result = newCIRNode(c.info, cnkConv)
      let c = toIR(it)
      skip it

      case it.stringValue:
      of "f64":
        result.add(newCIRSym(it.info, "float64"))
      of "f32":
        result.add(newCIRSym(it.info, "float32"))
      of "i64":
        result.add(newCIRSym(it.info, "int64"))
      of "i32":
        result.add(newCIRSym(it.info, "int32"))
      of "i16":
        result.add(newCIRSym(it.info, "int16"))
      of "i8":
        result.add(newCIRSym(it.info, "int8"))
      of "u64":
        result.add(newCIRSym(it.info, "uint64"))
      of "u32":
        result.add(newCIRSym(it.info, "uint32"))
      of "u16":
        result.add(newCIRSym(it.info, "uint16"))
      of "u8":
        result.add(newCIRSym(it.info, "uint8"))
      else:
        reportError c.info, "Unknow IR suffix `" & it.stringValue & "`"
        result.add(newCIRSym(it.info, "float32"))

      result.add(c)

    of OconstrX:
      var it = c
      result = newCIRNode(it.info, cnkObjConstr)
      it.loopInto:
        result.add(toIR(it))
        skip it
    of KvX:
      var it = firstChild(c)
      result = newCIRNode(c.info, cnkKv)
      result.add(newCIRSym(it.info, it.symText))
      skip it
      result.add(toIR(it))
    of NoExpr:
      case c.stmtKind:
      of VarS, LetS, GvarS, GletS, ResultS, PatternvarS:
        result = newCIRNode(c.info, cnkVarTy)
        let isGlobal = c.stmtKind in {GletS, GvarS}
        let symNode = firstChild(n)
        var sd = newCIRNode(symNode.info, cnkSymDef)
        var typ = symNode
        skip typ
        skip typ
        let pragmas = typ
        skip typ
        var name = symNode.symText

        if pragmas.kind != DotToken:
          let flags = pragmas.fetchGPUPragma()
          if flags.len > 0 and not isGlobal:
            reportError pragmas.info, "Can't use GPU pragmas on a local variable."
          else:
            if gpUniform in flags:
              result = newCIRNode(c.info, cnkUniform)
            elif gpSSBO in flags:
              result = newCIRNode(c.info, cnkSSBO)
            elif gpTexture in flags:
              result = newCIRNode(c.info, cnkTexture)
            elif gpGlobalIndex in flags:
              result = newCIRNode(c.info, cnkGlobalIndex)

        sd.add(newCIRSym(symNode.info, name))
        sd.add(newCIRSym(typ.info, typ.getTypeName, typ.getTypeSymId))
        result.add(sd)
        skip typ

        if typ.kind == DotToken and c.stmtKind != ResultS:
          reportError typ.info, "A variable can't be uninitialized to be translated to bytecode."
        result.add(toIR(typ))
      of AsgnS:
        var it = firstChild(c)
        let lhs = toIR(it)
        skip it
        let rhs = toIR(it)
        if lhs.kind == cnkArrAt and lhs.args.len >= 2:
          result = newCIRNode(c.info, cnkArrAsgnAt)
          result.add(lhs.args[0])
          result.add(lhs.args[1])
          result.add(rhs)
        else:
          result = newCIRNode(c.info, cnkAsgn)
          result.add(lhs)
          result.add(rhs)
      of StmtsS, BlockS, ScopeS:
        result = newCIRNode(c.info, cnkStmtList)
        var it = c
        it.loopInto:
          result.add(toIR(it))
          skip it
      of ForS:
        result = makeForIR(c)
      of CommentS, DiscardS, ImportS, TypeS, NoStmt: return
      of ProcS, FuncS:
        result = newCIRNode(c.info, cnkFuncDef)
        var symNode = firstChild(c) # Definition of the proc
        let name = symNode.symText

        # Shader metadata helpers are compile-time APIs, not bytecode
        # functions. Their instantiated signatures include static `string`
        # parameters which are intentionally outside the GPU type system.
        let shortName = firstDotPart(name)
        if shortName == "setShaderName" or shortName == "setShaderType" or
            shortName == "translateToGLSL" or shortName == "translateToGLSL33" or
            shortName == "translateToOpenCL":
          return newCIRNode(c.info, cnkEmpty)

        let isMainEntry = shortName == MAIN_ENTRY_NAME
        let parts = name.split(".")

        # Empty proc name aren't possible
        {.assume: parts.len > 1.}

        let versionPart = parts[1]
        if isMainEntry and versionPart.len > 0 and versionPart[0] > '0':
          reportError c.info, "Can't have multiple `main` entry point for GPU program."
        result.add(newCIRSym(symNode.info, name))

        # Skip directly to parameters
        skip symNode
        skip symNode
        skip symNode
        if symNode.otherKind == TypevarsU: return newCIRNode(c.info, cnkEmpty)
        if symNode.kind != DotToken:
          # Check to avoid generating IR for system.nim code
          let fc = firstChild(symNode)
          if fc.kind in {Symbol, SymbolDef} and lastDotPart(fc.symText).startsWith(SYSTEM_MODULE): return newCIRNode(c.info, cnkEmpty)
        skip symNode

        let body = symNode
        if body.otherKind == ParamsU:
          var fieldCursor = firstChild(body)
          var p = newCIRNode(body.info, cnkParams)
          var hasGlobalIndex = false
          var hasFragOut = false
          var hasVertOut = false

          while fieldCursor.hasMore:
            if fieldCursor.exprKind != DotX:
              var field = firstChild(fieldCursor)
              var f = newCIRNode(fieldCursor.info, cnkSymDef)
              let fieldName = field
              skip field
              skip field
              let pragmas = field
              skip field # pragmas
              let fieldType = field
              let fieldTyName = fieldType.getTypeName

              if pragmas.kind != DotToken:
                let flags = pragmas.fetchGPUPragma()
                let wrappers = fieldType.getTypeWrapper()
                if flags.len > 0 and not isMainEntry:
                  reportError pragmas.info, "Only the `main` function can have GPU pragmas on it's arguments."
                elif flags.len > 1:
                  reportError pragmas.info, "A parameter can only have one GPU pragma."
                else: 
                  f.applyGPUFlag(c, pragmas, flags, hasGlobalIndex, hasFragOut, hasVertOut, wrappers)
              
              f.add(newCIRSym(fieldName.info, fieldName.symText, fieldName.symId))
              f.add(newCIRSym(fieldType.info, fieldTyName, fieldType.getTypeSymId))
              p.add(f)
            skip fieldCursor

          result.add(p)

        var retNode = symNode
        var returnType = "void"
        var returnSymId = SymId(0)
        skip retNode # Skip ParamsU to reach return type slot
        if retNode.hasMore and retNode.kind != DotToken:
          returnType = retNode.getTypeName
          returnSymId = retNode.getTypeSymId

        result.add(newCIRSym(retNode.info, returnType, returnSymId))
        skip symNode
        skip symNode
        skip symNode
        skip symNode

        # Function's body
        result.add(toIR(symNode))

      of RetS:
        result = newCIRNode(c.info, cnkReturnStmt)
        result.add(toIR(firstChild(c)))

      of CallS:
        result = makeCallIR(c)

      of UnpackdeclS:
        result = newCIRNode(c.info, cnkSection)
        var inner = firstChild(n)
        while inner.hasMore:
          if inner.stmtKind in {VarS, LetS}:
            result.add(toIR(inner))
          skip inner

      of IfS:
        result = newCIRNode(c.info, cnkIfStmt)
        var it = firstChild(c)
        
        while it.hasMore:
          result.add(makeBranchIR(it))
          skip it

      of CaseS:
        result = makeCaseIR(c)
          
      of WhileS:
        result = newCIRNode(c.info, cnkWhileStmt)
        var child   = firstChild(c)
        let condCur = child
        var bodyCur = child
        skip bodyCur

        result.add(toIR(condCur))
        result.add(toIR(bodyCur))

      of AssumeS, AssertS, PragmasS: return
      of ContinueS:
        result = newCIRNode(c.info, cnkContinueStmt)
      of BreakS:
        result = newCIRNode(c.info, cnkBreakStmt)
      of IncS, DecS:
        result = newCIRNode(c.info, cnkInfix)
        let op = if c.stmtKind == IncS: "+=" else: "-="
        var it = firstChild(c)
        let ty = it.getTypeName()
        result.add(newCIRSym(it.info, op))
        skip it
        result.add(toIR(it))
        if it.hasMore:
          skip it
          result.add(toIR(it))
        else:
          if ty.startsWith("int"): result.add(newCIRIntLit(it.info, 1))
          elif ty.startsWith("float"): result.add(newCIRFloatLit(it.info, 1.0))
          else: reportError it.info, "Unsupported type in IncS, DecS stmt, got `" & ty & "`."

      else: assert false, "Unknown node: " & renderNode(c) & ". Kind = " & $c.kind & ", Expr = " & $c.exprKind & ", Stmt = " & $c.stmtKind & ", Other = " & $c.otherKind
    else: assert false, "Unknown node: " & renderNode(c) & ". Kind = " & $c.kind & ", Expr = " & $c.exprKind & ", Stmt = " & $c.stmtKind & ", Other = " & $c.otherKind
  else: assert false, "Unknown node: " & renderNode(c) & ". Kind = " & $c.kind & ", Expr = " & $c.exprKind & ", Stmt = " & $c.stmtKind & ", Other = " & $c.otherKind
