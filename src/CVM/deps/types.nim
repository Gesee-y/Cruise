  # ###################################################################################################### #
 # ############################################ TYPE INFORMATIONS ####################################### #
# ###################################################################################################### #

#
# Here we implement a cache for type declared in the current module scope.
# Types declared outside are marked as `UnknownType` and may ends up rejected during generation
# Whether a type is accepted or not by a backend is at the discretion fo the backend generation
# 
# Typically in a GPU kernel, Ref types and string types will get rejected
#

import std/tables, std/strutils, std/assertions

type
  # Describe which kind of type we are dealing with
  TypeKind* = enum
    UnknownType # Not yet supported
    RefType # Not yet supported
    ObjectType
    PrimitiveType
    EnumType
    ProcType
    GenericContainerType
    ContainerType
    
  # Annotation currently seen on the type
  TypeFlag* = enum
    NilF # Not allowed in GPU kernels
    NotNilF
    VarF
    LentF
    SinkF
    OutF

  # Describe field of a type
  TypeField* = object
    name*: string
    ty*: string
    offset*: int
    raw*: NifCursor
    subinfo*: set[TypeFlag]

  # An instance of a type.
  # It's obtained from a type declaration
  TypeInst* = object
    name*: string
    associated*: seq[string] # Store generics informations
    kind*: TypeKind
    raw*: NifCursor
    nameToId*: Table[string, int]
    fields*: seq[TypeField]
    returnType*: string
    ## Size in virtual-memory words. Primitive shader values occupy one word.
    size*: int
    scopeId: int
    alias: bool

  ProcOverloadNode* = object
    id: int = -1
    tid: int
    children: Table[string, int]
  
  ProcOverload* = object
    name: string
    nodes: seq[ProcOverloadNode]

  CLiveness* = object
    birth*: LineInfo
    dead*: LineInfo

  ShaderUniform* = object
    tid: int

  ShaderTexture* = object
    tid: int

  ShaderSSBO* = object
    tid: int

  ShaderBlockItem* = object
    name*: string
    typeName*: string
    offset*: int
    size*: int

  ShaderParameters* = object
    uniforms*: seq[ShaderUniform]
    ssbos*: seq[ShaderSSBO]
    textures*: seq[ShaderTexture]
    uniformToId*: Table[string, int]
    ssboToId*: Table[string, int]
    textureToId*: Table[string, int]
    globalIndex*: tuple[name: string, tid: int]
    vertInputs*, vertVaryings*, fragInputs*: seq[ShaderBlockItem]
    vertOut*, fragOut*: string

  # Type cache, a global structure bookeeping informations about types
  TypeCache* = object
    def: NifCursor
    programName: string
    nameToId*: Table[string, int]
    instances*: seq[TypeInst]
    variables*: Table[string, int]
    enumValues*: Table[string, int64]
    functions*: Table[string, ProcOverload]
    liveness*: Table[string, CLiveness]
    equivalences*: Table[string, string]
    shaderParams*: ShaderParameters
    transpilation*: set[TranspilationMode]
    missingTypes*: seq[SymId]
    requestedTypes*: HashSet[SymId]

proc addMissingType*(cache: var TypeCache, symId: SymId) =
  if symId != SymId(0) and symId notin cache.requestedTypes:
    cache.requestedTypes.incl(symId)
    cache.missingTypes.add(symId)

# ######################################################################################################### #
# ############################################# CONSTRUCTORS ############################################## #
# ######################################################################################################### #

proc newProcOverloadNode(id: int, tid = -1): ProcOverloadNode =
  result = ProcOverloadNode(id: id, tid: tid, children: initTable[string, int]())
proc newProcOverload(name: string): ProcOverload =
  result = ProcOverload(name: name, nodes: @[newProcOverloadNode(0, -1)])
proc addOverloadNode(p: var ProcOverload, n: int, t: TypeInst, fid, tid: int) =
  if fid >= t.fields.len:
    p.nodes[n].tid = tid
    return

  let ftype = t.fields[fid].ty
  var cid = p.nodes[n].children.getOrDefault(ftype, -1)
  if cid < 0:
    cid = p.nodes.len
    p.nodes.add(newProcOverloadNode(cid))
    p.nodes[n].children[ftype] = cid

  p.addOverloadNode(cid, t, fid + 1, tid)

proc addOverload(p: var ProcOverload, t: TypeInst, tid: int) =
  addOverloadNode(p, 0, t, 0, tid)

# ######################################################################################################### #
# ################################################# UTILS ################################################# #
# ######################################################################################################### #

proc isFloatName(name: string): bool {.inline.} =
  name.startsWith("float")
proc isFloatType(ty: TypeInst): bool {.inline.} =
  ty.name.isFloatName()
proc isUintName(name: string): bool {.inline.} =
  name.startsWith("uint")
proc isUintType(ty: TypeInst): bool {.inline.} =
  ty.name.isUintName()
proc isIntName(name: string): bool {.inline.} =
  name.startsWith("int")
proc isIntType(ty: TypeInst): bool {.inline.} =
  ty.name.isIntName()
proc isTexture(cache: TypeCache, name: string): bool = cache.shaderParams.textureToId.getOrDefault(name, -1) >= 0

# Pass through all wrappers around a function parameter
proc stripTypeWrappers*(t: NifCursor): NifCursor =
  result = t
  while result.typeKind in {SinkT, MutT, LentT, OutT}:
    inc result

# Record type wrappers in a set
# Used to construct types `subinfo`
proc recordTypeWrappers*(t: NifCursor, flags: var set[TypeFlag]) =
  var n = t
  while n.typeKind in {SinkT, MutT, LentT, OutT}:
    case n.typeKind:
    of SinkT:
      flags.incl SinkF
    of MutT:
      flags.incl VarF
    of LentT:
      flags.incl LentF
    of OutT:
      flags.incl OutF
    else: discard
    inc n

proc getTypeWrapper*(t: NifCursor): set[TypeFlag] = 
  result = {}
  recordTypeWrappers(t, result)

# Translate a Nif `TypeKind` directly to CVM `TypeKind`
proc getRawTypeKind*(t: NifCursor): TypeKind =
  var n = stripTypeWrappers(t)

  case n.typeKind:
  of RefT:
   result = RefType
  of EnumT, AnumT:
   result = EnumType
  of ProcT, TemplateT, MethodT, IteratorT:
    result = ProcType
  of IT, FT, CT, UT, BoolT:
    result = PrimitiveType
  of UntypedT, TypedT, AutoT:
    result = UnknownType
  of NoType:
    assert false, "Unable to get raw type."
    return UnknownType
  else:
    result = ObjectType

# Fetch the name of type from a NifCursor designing that type
proc getTypeName(ty: NifCursor): string =
  result = ""
  var n = stripTypeWrappers(ty)
  if n.kind == DotToken: return ""

  let k = n.typeKind
  case k
  of IT:
    if n.firstChild.kind == IntLit:
      result = "int" & $(n.firstChild.intValue)
    else:
      result = "int"
  of FT:
    if n.firstChild.kind == IntLit:
      result = "float" & $(n.firstChild.intValue)
    else:
      result = "float"
  of UT:
    if n.firstChild.kind == IntLit:
      result = "uint" & $(n.firstChild.intValue)
    else:
      result = "uint"
  of BoolT:
    result = "bool"
  of ArrayT:
    var elemCur = firstChild(n)
    var rangeCur = elemCur
    skip rangeCur
    let elemName = elemCur.getTypeName
    var count = 0
    if rangeCur.kind == TagLit and rangeCur.typeKind == RangetypeT:
      var r = firstChild(rangeCur)
      skip r # base int type
      if r.kind == IntLit:
        let lo = r.intValue
        skip r
        if r.kind == IntLit:
          count = int(r.intValue - lo + 1)
    result = "array[" & $count & "," & elemName & "]"
  of RefT:
    inc n
    if n.kind in {Symbol, SymbolDef}:
      var txt = n.symText.split(".")
      result = txt[0]
      for i in 2..txt.high:
        result = result & "." & txt[i]
  of NoType:
    if n.kind in {Symbol, SymbolDef}:
      return n.symText
    return ""
  else:
    if n.kind == TagLit: inc n
    if n.kind in {Symbol, SymbolDef}:
      result = n.symText
    else:
      result = ""

proc getTypeName(c: TypeCache, ty: NifCursor): string =
  result = ty.getTypeName
  result = c.equivalences.getOrDefault(result, result)

# Quickly check if the current cursor point to a Ref Type
proc isRefType*(n: NifCursor): bool =
  n.getRawTypeKind == RefType

# Fetch sub type information
proc getSubTypeInfo*(n: NifCursor): set[TypeFlag] =
  # Assume modifiers have already been stripped away
  result = {}
  if n.kind == TagLit:
    var marker = firstChild(n)
    skip marker

    if marker.hasMore and marker.otherKind in {NotnilU, NilU}:
      case marker.otherKind:
      of NotnilU:
        result.incl NotNilF
      of NilU:
        result.incl NilF
      else: discard
  else:
    assert false, "Unable to get sub type information."
    return {}

proc addInstance(c: var TypeCache, instance: TypeInst) =
  let id = c.instances.len
  c.nameToId[instance.name] = id
  c.instances.add(instance)

  if instance.kind == ProcType:
    try:
      addOverload(c.functions[instance.name], instance, id)
    except:
      var ov = newProcOverload(instance.name)
      addOverload(ov, instance, id)
      c.functions[instance.name] = ov

proc addUniform(c: var TypeCache, name: string, tid: int) =
  # Uniform bytecode operands address the packed uint32 uniform table, so each
  # declaration starts after the preceding declarations' full word-aligned size.
  var wordOffset = 0
  for uniform in c.shaderParams.uniforms:
    let byteSize = max(1, c.instances[uniform.tid].size)
    wordOffset += (byteSize + sizeof(uint32) - 1) div sizeof(uint32)
  c.shaderParams.uniformToId[name] = wordOffset
  c.shaderParams.uniforms.add(ShaderUniform(tid: tid))

proc addSSBO(c: var TypeCache, name: string, tid: int) =
  let id = c.shaderParams.ssbos.len
  c.shaderParams.ssboToId[name] = id
  c.shaderParams.ssbos.add(ShaderSSBO(tid: tid))

proc addTexture(c: var TypeCache, name: string, tid: int) =
  let id = c.shaderParams.textures.len
  c.shaderParams.textureToId[name] = id
  c.shaderParams.textures.add(ShaderTexture(tid: tid))

proc addGlobalIndex(c: var TypeCache, name: string, tid: int) =
  c.shaderParams.globalIndex = (name, tid)

# And a field instance to a type
proc addField(t: var TypeInst, field: TypeField) =
  let id = t.fields.len
  t.nameToId[field.name] = id
  t.fields.add(field)

# Fetch the body of a type declaration
proc declaredTypeBody(n: NifCursor): NifCursor =
  result = n
  skip result # export marker
  skip result # pragmas
  skip result # typevars/body prefix
  skip result

proc genContainerType(cache: TypeCache, tyDef: NifCursor): TypeInst =
  result = TypeInst()
  let symNode = firstChild(tyDef) # Definition of the type
  if symNode.kind == SymbolDef:
    let name = symNode.symText # Text is preferred to symID as it allows more control
    var node = symNode
    skip node
    skip node
    if node.kind != DotToken:
      var c = firstChild(node)
      var ty = c
      skip ty
      result = TypeInst(kind: ContainerType, name: name, returnType: cache.getTypeName(ty), size: 1, 
        alias: cache.getType(name.split(".")[0]).alias)

proc parseObjectField(c: TypeCache, fieldCursor: NifCursor): TypeField =
  var field = firstChild(fieldCursor)
  let fieldName = field.symText.split(".")[0]
  skip field # export marker
  skip field # pragmas
  skip field
  let fieldType = field
  result = TypeField(
    ty: c.getTypeName(fieldType),
    raw: fieldType,
    name: fieldName
  )

proc collectObjectFields(c: var TypeCache, inst: var TypeInst, cursor: NifCursor, sumtypeCounter: var int) =
  var fieldCursor = cursor
  while fieldCursor.hasMore:
    if fieldCursor.kind == TagLit:
      case fieldCursor.otherKind
      of FldU, GfldU:
        inst.addField c.parseObjectField(fieldCursor)
      of CaseU:
        var caseCur = firstChild(fieldCursor)
        if caseCur.hasMore and caseCur.kind == TagLit and caseCur.otherKind in {FldU, GfldU}:
          let discField = c.parseObjectField(caseCur)
          inst.addField discField
          if discField.ty.len > 0 and discField.ty notin c.nameToId and discField.ty notin c.equivalences:
            c.equivalences[discField.ty] = "uint8"
          let resolvedDiscTy = c.equivalences.getOrDefault(discField.ty, discField.ty)
          let discTypeId = c.nameToId.getOrDefault(resolvedDiscTy, -1)
          skip caseCur
          while caseCur.hasMore:
            if caseCur.kind == TagLit and caseCur.otherKind == OfU:
              var ofCur = firstChild(caseCur)
              if ofCur.hasMore and ofCur.kind == TagLit and ofCur.otherKind == RangesU:
                var rCur = firstChild(ofCur)
                while rCur.hasMore:
                  if rCur.kind in {Symbol, SymbolDef}:
                    let symName = rCur.symText
                    if symName notin c.enumValues:
                      c.enumValues[symName] = int64(sumtypeCounter)
                      if discTypeId >= 0:
                        c.variables[symName] = discTypeId
                      inc sumtypeCounter
                  skip rCur
                skip ofCur
              if ofCur.hasMore:
                c.collectObjectFields(inst, firstChild(ofCur), sumtypeCounter)
            elif caseCur.kind == TagLit and caseCur.otherKind == ElseU:
              let elseCur = firstChild(caseCur)
              if elseCur.hasMore:
                c.collectObjectFields(inst, firstChild(elseCur), sumtypeCounter)
            skip caseCur
      else:
        discard
    skip fieldCursor

# Create a new type instance from a type definition
proc addTypeInstance*(c: var TypeCache, tyDef: NifCursor): TypeInst =
  result = TypeInst()

  let symNode = firstChild(tyDef) # Definition of the type
  if symNode.kind == SymbolDef:
    let name = symNode.symText # Text is preferred to symID as it allows more control
    var node = symNode
    skip node
    skip node
    if node.otherKind == TypevarsU: return
    if node.kind != DotToken:
      # Check to avoid generating IR for system.nim code
      if firstChild(node).symText.split(".")[^1].startsWith(SYSTEM_MODULE): return
        
    result.raw = tyDef
    skip node
    skip node

    let body = declaredTypeBody(symNode)
    let tyKind = getRawTypeKind(body) # We get the raw body kind from the type

    result.name = name
    result.kind = tyKind

    case tyKind
    of ObjectType:
      var fieldCursor = firstChild(body)
      skip fieldCursor # parent type / inheritance slot, skip for now
      var sumtypeCounter = 0
      c.collectObjectFields(result, fieldCursor, sumtypeCounter)
    of EnumType:
      var baseCur = firstChild(body)
      let baseTyName = c.getTypeName(baseCur)
      let mappedTy = if baseTyName.len > 0: baseTyName else: "int32"
      let baseId = c.nameToId.getOrDefault(mappedTy, -1)
      c.equivalences[name] = mappedTy
      result.kind = UnknownType
      var ordIdx = 0'i64
      skip baseCur
      while baseCur.hasMore:
        if baseCur.kind == TagLit and baseCur.otherKind == EfldU:
          var fCur = firstChild(baseCur)
          let fieldSym = fCur.symText
          skip fCur # sym
          skip fCur # export marker
          skip fCur # pragmas
          skip fCur # enum type
          var val = ordIdx
          if fCur.kind == TagLit and fCur.exprKind == TupX:
            let lit = firstChild(fCur)
            if lit.kind == IntLit:
              val = lit.intValue
          c.enumValues[fieldSym] = val
          c.variables[fieldSym] = baseId
          inc ordIdx
        skip baseCur
    of RefType:
      let associated = c.getTypeName(body.firstChild)
      result.associated = @[associated]
    else: discard

proc isBacktickedOpName(shortName: string): bool =
  if shortName.len == 0:
    return false
  if shortName in ["and", "or", "xor", "not", "mod", "div", "shl", "shr"]:
    return true
  for ch in shortName:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', '_'}:
      return true
  false

# Directly get informations about procs
proc addProcTypeInstance*(c: var TypeCache, pDef: NifCursor): TypeInst =
  result = TypeInst()

  var symNode = firstChild(pDef) # Definition of the proc
  if symNode.kind == SymbolDef:
    let name = symNode.symText
    let shortName = name.split(".")[0]
    let modTag = name.split(".")[^1]
    if not modTag.startsWith(SYSTEM_MODULE) and isBacktickedOpName(shortName):
      reportIRError symNode.info, "Operator or backticked proc definition `" & shortName & "` is unsupported in GPU shaders."
    result.name = name

    # Skip directly to parameters
    skip symNode
    skip symNode
    skip symNode
    if symNode.otherKind == TypevarsU: return
    if symNode.kind != DotToken:
      # Check to avoid generating IR for system.nim code
      let fc = firstChild(symNode)
      if fc.kind in {Symbol, SymbolDef} and 
        (fc.symText.split(".")[^1].startsWith(SYSTEM_MODULE) or fc.symText.split(".")[0] == "setShaderType"): return
    result.raw = pDef
    result.kind = ProcType

    skip symNode

    let body = symNode
    if body.otherKind == ParamsU:
      var fieldCursor = firstChild(body)

      while fieldCursor.hasMore:
        if fieldCursor.exprKind != DotX:
          var f = TypeField()
          var field = firstChild(fieldCursor)
          let fieldName = field.symText
          skip field
          skip field # export marker
          skip field # pragmas
          let fieldType = field
          let fieldTyName = c.getTypeName(fieldType)
          
          recordTypeWrappers(fieldType, f.subinfo)

          f.ty = fieldTyName
          f.raw = fieldType
          f.name = fieldName
          result.addField f
        skip fieldCursor

    var retNode = symNode
    skip retNode # Skip ParamsU to reach return type slot
    if retNode.hasMore and retNode.kind != DotToken:
      result.returnType = c.getTypeName(retNode)

# Collect type declaration and fill the type cache
proc collectTypeDecls*(c: var TypeCache, root: NifCursor) =
  var n = root
  if n.kind != TagLit:
    return

  n.loopInto:
    case n.stmtKind
    of TypeS:
      let tyDef = n
      let name = firstChild(tyDef).symText
      let instance = if c.isGenericContainerType(name): c.genContainerType(tyDef) else: c.addTypeInstance(tyDef)
      if instance.kind != UnknownType: c.addInstance(instance)
    of ProcS, FuncS:
      let pDef = n
      let instance = c.addProcTypeInstance(pDef)
      if instance.kind != UnknownType: c.addInstance(instance)
    of CallS:
      var it = firstChild(n)
      if it.symText.startsWith("setShaderType"):
        skip it
        let ty = it.getTypeName
        skip it
        let eq = it.stringValue
        c.equivalences[ty] = eq
    else:
      discard
    collectTypeDecls(c, n)
    n.skip()

# Recursively goes through the type cache to mark types with `ref` fields as `ref` types
proc updateRef(t: var TypeCache, ty: string, visited: var Table[string, bool]): bool =
  var id = t.nameToId.getOrDefault(ty, -1)
  if id < 0: return false

  # If we have already seen the type, just return it
  if ty in visited:
    return visited.getOrDefault(ty, false)

  # Primitive types and procs are always not refs
  if t.instances[id].kind in {PrimitiveType, ProcType}:
    visited[ty] = false
    return false

  # Copy field types so we don't borrow t while recursing
  var fieldTypes: seq[string] = @[]
  for field in t.instances[id].fields:
    fieldTypes.add(field.ty)

  for fieldTy in fieldTypes:
    if updateRef(t, fieldTy, visited):
      var id2 = t.nameToId.getOrDefault(ty, -1)
      if id2 >= 0:
        t.instances[id2].kind = RefType
      visited[ty] = true
      return true

  visited[ty] = false
  return false

proc propagateRefs(t: var TypeCache) =
  var visited = initTable[string, bool]()
  var allKeys: seq[string] = @[]
  for inst in t.nameToId.keys:
    allKeys.add(inst)
  for inst in allKeys:
    if inst notin visited:
      discard updateRef(t, inst, visited)

proc computeInstanceLayout*(t: var TypeCache, index: int) =
  if t.instances[index].kind != ObjectType:
    return
  
  var offset = 0
  for fieldIndex in 0..<t.instances[index].fields.len:
    t.instances[index].fields[fieldIndex].offset = offset
    let fieldType = t.nameToId.getOrDefault(t.instances[index].fields[fieldIndex].ty, -1)
    if fieldType >= 0:
      offset += max(1, t.instances[fieldType].size)
    else:
      inc offset
  t.instances[index].size = max(1, offset)

proc computeLayouts*(t: var TypeCache) =
  ## Assign field offsets after every declaration is known. Unknown fields keep
  ## one word so a backend can still report them without corrupting neighbours.
  for index in 0..<t.instances.len:
    t.computeInstanceLayout(index)

# ########################################################################################################################################## #
# ################################################################### Query API ############################################################ #
# ########################################################################################################################################## #

proc isGenericContainerType*(cache: TypeCache, name: string): bool =
  let n = name.split(".")[0]
  let tid = cache.nameToId.getOrDefault(n, -1)
  if tid < 0: return false
  return cache.instances[tid].kind == GenericContainerType
  
proc getType*(c: TypeCache, root: TypeInst, additional: seq[string]): TypeInst =
  # Fetch the concrete type following a given path
  var inst = root

  for f in additional:
    if inst.associated.len > 0:
      let id = c.nameToId.getOrDefault(inst.associated[0], -1)
      if id < 0: return TypeInst(kind: UnknownType)
      inst = c.instances[id]
    let fid = inst.nameToId.getOrDefault(f, -1)
    if fid == -1: return TypeInst(kind: UnknownType)
    let field = inst.fields[fid]

    let fTy = c.equivalences.getOrDefault(field.ty, field.ty)
    var ty = c.nameToId.getOrDefault(fTy, -1)
    if ty == -1: return TypeInst(kind: UnknownType)
    inst = c.instances[ty]

  return inst

proc getType*(c: TypeCache, root: TypeInst, idx: int): TypeInst =
  # Fetch the concrete type following a given position
  # Useful for function the `idx`-th parameter
  var inst = root
  if inst.associated.len > 0:
    let id = c.nameToId.getOrDefault(inst.associated[0], -1)
    if id < 0: return TypeInst(kind: UnknownType)
    inst = c.instances[id]
  if idx < inst.fields.len:
    let field = inst.fields[idx]

    let fTy = c.equivalences.getOrDefault(field.ty, field.ty)
    var ty = c.nameToId.getOrDefault(fTy, -1)
    if ty == -1: return TypeInst(kind: UnknownType)
    inst = c.instances[ty]

  return inst

proc getType*(c: TypeCache, root: string): TypeInst =
  # Fetch the concrete type following a given path
  var eq = c.equivalences.getOrDefault(root, root)
  var ty = c.nameToId.getOrDefault(eq, -1)
  if ty == -1: return TypeInst(kind: UnknownType)

  return c.instances[ty]

proc getType*(c: TypeCache, ty: int): TypeInst =
  # Fetch the concrete type following a given path
  if ty == -1: return TypeInst(kind: UnknownType)
  return c.instances[ty]

proc getType*(c: TypeCache, root: string, additional: seq[string]): TypeInst =
  # Fetch the concrete type following a given path
  var inst = c.getType(root)
  return c.getType(inst, additional)

proc getType*(c: TypeCache, root: string, idx: int): TypeInst =
  # Fetch the concrete type following a given position
  # Useful for function the `idx`-th parameter
  var eq = c.equivalences.getOrDefault(root, root)
  var ty = c.nameToId.getOrDefault(eq, -1)
  if ty == -1: return TypeInst(kind: UnknownType)

  var inst = c.instances[ty]
  return c.getType(inst, idx)

  ########################################################################################################
 ############################################# TYPE CACHE INIT ##########################################
########################################################################################################

include "builtins.nim"

proc newVectorType2(cache: var TypeCache, name, ty: string, size: int) =
  cache.nameToId[name] = cache.instances.len
  var nameToId = initTable[string, int]()
  nameToId["x"] = 0
  nameToId["y"] = 1
  var fields = @[TypeField(name: "x", ty: ty, offset: 0), TypeField(name: "y", ty: ty, offset: size)]
  cache.instances.add TypeInst(kind: ObjectType, name: name, size: size*2, nameToId: nameToId, fields: fields)

proc newVectorType3(cache: var TypeCache, name, ty: string, size: int) =
  cache.nameToId[name] = cache.instances.len
  var nameToId = initTable[string, int]()
  nameToId["x"] = 0
  nameToId["y"] = 1
  nameToId["z"] = 2
  var fields = @[TypeField(name: "x", ty: ty, offset: 0), TypeField(name: "y", ty: ty, offset: size), 
    TypeField(name: "z", ty: ty, offset: size*2)]
  cache.instances.add TypeInst(kind: ObjectType, name: name, size: size*3, nameToId: nameToId, fields: fields)

proc newVectorType4(cache: var TypeCache, name, ty: string, size: int) =
  cache.nameToId[name] = cache.instances.len
  var nameToId = initTable[string, int]()
  nameToId["x"] = 0
  nameToId["y"] = 1
  nameToId["z"] = 2
  nameToId["w"] = 3
  var fields = @[TypeField(name: "x", ty: ty, offset: 0), TypeField(name: "y", ty: ty, offset: size), 
    TypeField(name: "z", ty: ty, offset: size*2), TypeField(name: "w", ty: ty, offset: size*3)]
  cache.instances.add TypeInst(kind: ObjectType, name: name, size: size*4, nameToId: nameToId, fields: fields)

# Instantiate a new `TypeCache` with primitive types already registered
proc newTypeCache(): TypeCache =
  result = TypeCache(programName: "generated", requestedTypes: initHashSet[SymId](), missingTypes: @[])
  result.nameToId["auto"] = result.instances.len
  result.instances.add TypeInst(kind: UnknownType, name: "auto", size: 0)
  result.nameToId["int"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "int", size: 4)
  result.nameToId["int8"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "int8", size: 1)
  result.nameToId["int16"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "int16", size: 2)
  result.nameToId["int32"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "int32", size: 4)
  result.nameToId["int64"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "int64", size: 8)

  result.nameToId["uint"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "uint", size: 1)
  result.nameToId["uint8"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "uint8", size: 1)
  result.nameToId["uint16"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "uint16", size: 2)
  result.nameToId["uint32"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "uint32", size: 4)
  result.nameToId["uint64"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "uint64", size: 8)

  result.nameToId["float"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "float", size: 4)
  result.nameToId["float32"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "float32", size: 4)
  result.nameToId["float64"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "float64", size: 8)

  result.nameToId["bool"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "bool", size: 1)

  # Not allowed in GPU kernel
  # But here as a placeholder for an hypothetic time with a JIT support
  result.nameToId["char"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "char", size: 1)

  result.nameToId["string"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "string", size: 16)

  # Container types that returns a particular element type
  result.nameToId["seq"] = result.instances.len
  result.instances.add TypeInst(kind: GenericContainerType, name: "seq", size:1, alias: true)

  # Builtin vector type
  result.newVectorType2("vec2i", "int32", 4)
  result.newVectorType2("vec2f", "float32", 4)
  result.newVectorType3("vec3i", "int32", 4)
  result.newVectorType3("vec3f", "float32", 4)
  result.newVectorType4("vec4i", "int32", 4)
  result.newVectorType4("vec4f", "float32", 4)

  # Builtin matrix type
  result.nameToId["mat2f"] = result.instances.len
  result.instances.add TypeInst(kind: ContainerType, name: "mat2f", returnType: "float32", size:16)
  result.nameToId["mat2i"] = result.instances.len
  result.instances.add TypeInst(kind: ContainerType, name: "mat2i", returnType: "int32", size:16)
  result.nameToId["mat3f"] = result.instances.len
  result.instances.add TypeInst(kind: ContainerType, name: "mat3f", returnType: "float32", size:36)
  result.nameToId["mat3i"] = result.instances.len
  result.instances.add TypeInst(kind: ContainerType, name: "mat3i", returnType: "int32", size:36)
  result.nameToId["mat4f"] = result.instances.len
  result.instances.add TypeInst(kind: ContainerType, name: "mat4f", returnType: "float32", size:64)
  result.nameToId["mat4i"] = result.instances.len
  result.instances.add TypeInst(kind: ContainerType, name: "mat4i", returnType: "int32", size:64)

  result.nameToId["sampler2D"] = result.instances.len
  result.instances.add TypeInst(kind: PrimitiveType, name: "sampler2D", size: 1)

  result.registerBuiltins()
