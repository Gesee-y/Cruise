{.feature: "assumeSync".}

# ################################################################################################################### #
# ############################################## BYTECODE TRANSLATOR ################################################ #
# ################################################################################################################### #

import plugins
import std/[syncio, tables, strutils, sets]

type
  TranspilationMode = enum
    tmGLSL33
    tmOpenCL

include "errors.nim"
include "types.nim"
include "allocator.nim"
include "vmops.nim"
include "ir.nim"
include "sem.nim"
include "rewriter.nim"
include "generator.nim"
include "backends/common.nim"
include "backends/glsl33.nim"
include "backends/opencl.nim"

proc writeBackendSource(path, source: string) =
  var f = open(path, fmWrite)
  f.write(source)
  close(f)

proc getShaderName(n: NifCursor): string =
  result = "generated"

proc collectTypeExprSyms(ty: NifCursor; knownNames: HashSet[string];
    seen: var HashSet[SymId]; missing: var seq[SymId]) =
  var c = ty
  if not c.hasMore or c.kind == DotToken:
    return
  if c.kind == Symbol:
    let s = c.symId
    let name = symText(s)
    if name notin knownNames and not seen.containsOrIncl(s):
      missing.add s
  elif c.kind == TagLit:
    c.into:
      while c.hasMore:
        collectTypeExprSyms(c, knownNames, seen, missing)
        skip c

proc collectMissingTypeSyms(root: NifCursor; knownNames: HashSet[string];
    seen: var HashSet[SymId]; missing: var seq[SymId]) =
  var c = root
  if not c.hasMore or c.kind != TagLit:
    return
  case c.stmtKind
  of TypeS:
    let td = asTypeDecl(c)
    collectTypeExprSyms(td.typevars, knownNames, seen, missing)
    collectTypeExprSyms(td.body, knownNames, seen, missing)
  of ProcS, FuncS, MethodS, IteratorS, ConverterS, TemplateS, MacroS:
    let r = asRoutine(c)
    var p = r.params
    if p.kind == TagLit:
      p.into:
        while p.hasMore:
          collectMissingTypeSyms(p, knownNames, seen, missing)
          skip p
    collectTypeExprSyms(r.retType, knownNames, seen, missing)
    collectMissingTypeSyms(r.body, knownNames, seen, missing)
  of LetS, VarS, ConstS, GvarS, TvarS, ResultS, CursorS:
    let l = asLocal(c)
    collectTypeExprSyms(l.typ, knownNames, seen, missing)
    collectTypeExprSyms(l.val, knownNames, seen, missing)
  else:
    if c.otherKind in {ParamU, FldU, EfldU, GfldU}:
      let l = asLocal(c)
      collectTypeExprSyms(l.typ, knownNames, seen, missing)
      collectTypeExprSyms(l.val, knownNames, seen, missing)
    else:
      c.into:
        while c.hasMore:
          collectMissingTypeSyms(c, knownNames, seen, missing)
          skip c

proc collectDeclaredTypeNames(root: NifCursor; knownNames: var HashSet[string]) =
  var c = root
  if not c.hasMore or c.kind != TagLit:
    return
  if c.stmtKind == TypeS:
    let td = asTypeDecl(c)
    if td.name.kind == SymbolDef:
      knownNames.incl(td.name.symText)
  c.into:
    while c.hasMore:
      collectDeclaredTypeNames(c, knownNames)
      skip c

proc generateBytecode(n: var NifCursor): NifBuilder =
  var cache = newTypeCache()
  result = createTree()
  var source = n
  let defs = loadTypeDefinitions()

  cache.collectTypeDecls(source)
  cache.collectTypeDecls(defs)

  var knownNames = initHashSet[string]()
  for k in cache.nameToId.keys:
    knownNames.incl(k)
  collectDeclaredTypeNames(source, knownNames)
  collectDeclaredTypeNames(defs, knownNames)

  var seen = initHashSet[SymId]()
  var missing: seq[SymId] = @[]
  collectMissingTypeSyms(source, knownNames, seen, missing)
  collectMissingTypeSyms(defs, knownNames, seen, missing)
  if missing.len > 0:
    return needTypes(missing)

  cache.propagateRefs()
  cache.computeLayouts()

  var irCode = toIR(source)
  var success = irGenErrors.len == 0
  if not success:
    result.withTree StmtsS, n.info:
      flushIRErrors(result)
    return

  cache.semPass(irCode)
  success = semErrors.len == 0
  if not success:
    result.withTree StmtsS, n.info:
      flushSemErrors(result)
    return

  var re = newRewriterEngine()
  re.rewritePass(irCode, cache)

  # Both text backends consume the same semantically checked, rewritten CIR
  # tree as the bytecode generator.
  var glslSource = ""
  var openclSource = ""
  if tmGLSL33 in cache.transpilation:
    glslSource = emitGLSL33(irCode, cache)
  if tmOpenCL in cache.transpilation:
    openclSource = emitOpenCL(irCode, cache)
  if irGenErrors.len > 0:
    result.withTree StmtsS, n.info:
      flushIRErrors(result)
    return
  if tmGLSL33 in cache.transpilation:
    writeBackendSource(cache.programName & ".glsl", glslSource)
  if tmOpenCL in cache.transpilation:
    writeBackendSource(cache.programName & ".cl", openclSource)

  var ctx = CodeGenCtx(
    cache: cache,
    code: CBytecode(
      allocator: newVramAllocator(),
      procTable: initTable[string, int](),
      callToPatch: initTable[string, seq[CallPatch]](),
      frameSizes: initTable[string, int](),
      data: @[]
    )
  )

  ctx.predeclareFunctions(irCode)
  ctx.emitInst(vocJmp, 0, 0)
  ctx.emitWord(cast[uint32](-1i32))
  ctx.genStmt(irCode)
  if ctx.entryPoint > 0: 
    ctx.code.data[1] = uint32(ctx.entryPoint) 
  # The plugin API currently returns a NIF tree. Keep the source unchanged
  # while the generated program is consumed by the forthcoming backend API.
  result.takeTree n
  
  var f = open(cache.programName & ".cbc", fmWrite)
  if ctx.code.data.len > 0:
    discard writeBuffer(f, addr ctx.code.data[0], ctx.code.data.len * sizeof(uint32))
  close(f)

proc noTransform(n: var NifCursor): NifBuilder =
  result = createTree()
  result.takeTree(n)

var inp = loadPluginInput()
var c = inp
saveTree generateBytecode(c)
