{.feature: "assumeSync".}
{.feature: "staticContracts".}
# ################################################################################################################### #
# ############################################## BYTECODE TRANSLATOR ################################################ #
# ################################################################################################################### #

import plugins
import std/[syncio, tables, strutils, sets]

type
  TranspilationMode = enum
    tmGLSL33
    tmOpenCL

import errors
import allocator
import vmops
include "global.nim"
include "types.nim"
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


proc markDeclaredTypeSyms(root: NifCursor; requested: var HashSet[SymId]) =
  var c = root
  if not c.hasMore or c.kind != TagLit:
    return
  if c.stmtKind == TypeS:
    let td = asTypeDecl(c)
    requested.incl(td.name.symId)
  c.into:
    while c.hasMore:
      markDeclaredTypeSyms(c, requested)
      skip c

proc generateBytecode(n: var NifCursor): NifBuilder =
  var cache = newTypeCache()
  var source = n
  let defs = loadTypeDefinitions()
  result = createTree()
  
  cache.collectTypeDecls(source)
  cache.collectTypeDecls(defs)
  markDeclaredTypeSyms(source, cache.requestedTypes)
  markDeclaredTypeSyms(defs, cache.requestedTypes)

  cache.propagateRefs()
  cache.computeLayouts()

  var irCode = toIR(source)
  echo irCode.renderIR
  if hasErrors():
    result.withTree StmtsS, n.info:
      flushErrors(result)
    return
  
  cache.semPass(irCode)
  echo cache.missingTypes.len
  if cache.missingTypes.len > 0:
    return needTypes(cache.missingTypes)

  if hasErrors():
    result.withTree StmtsS, n.info:
      flushErrors(result)
    return

  var re = newRewriterEngine()
  re.rewritePass(irCode, cache)
  
  # Both text backends consume the same semantically checked, rewritten CIR
  # tree as the bytecode generator.
  var glslSource = ""
  var openclSource = ""
  if tmGLSL33 in getTranspilation():
    glslSource = emitGLSL33(irCode, cache)
  if tmOpenCL in getTranspilation():
    openclSource = emitOpenCL(irCode, cache)
  if hasErrors():
    result.withTree StmtsS, n.info:
      flushErrors(result)
    return
  if tmGLSL33 in getTranspilation():
    writeBackendSource(getProgramName() & ".glsl", glslSource)
  if tmOpenCL in getTranspilation():
    writeBackendSource(getProgramName() & ".cl", openclSource)
  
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
  ctx.emitInst(vocJmp, 0, 0, 0)
  ctx.emitWord(cast[uint32](-1i32))
  ctx.genStmt(irCode)

  if ctx.entryPoint > 0 and ctx.code.data.len > 1:
    ctx.code.data[1] = uint32(ctx.entryPoint)
  # The plugin API currently returns a NIF tree. Keep the source unchanged
  # while the generated program is consumed by the forthcoming backend API.
  result.takeTree n
  
  var f = open(getProgramName() & ".cbc", fmWrite)
  if ctx.code.data.len > 0:
    discard writeBuffer(f, addr ctx.code.data[0], ctx.code.data.len * sizeof(uint32))
  close(f)

proc noTransform(n: var NifCursor): NifBuilder =
  result = createTree()
  result.takeTree(n)

var inp = loadPluginInput()
var c = inp
saveTree generateBytecode(c)
