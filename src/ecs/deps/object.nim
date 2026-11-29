## Nimony plugin for translating between an AoS object and SoA columns.

import plugins
import std/[syncio]

proc unwrapType(n: NifCursor): NifCursor =
  result = n
  if result.kind == TagLit and result.typeKind == TypedescT:
    result = firstChild(result)

proc hasArguments(input: NifCursor; expected: int): bool =
  var cursor = callArgs(input)
  for i in 0 ..< expected:
    if not cursor.hasMore:
      return false
    cursor.skip()
  result = not cursor.hasMore

proc addFieldRead(outTree: var NifBuilder; columns, index, field: NifCursor) =
  outTree.withTree AtX, index.info:
    outTree.withTree DotX, columns.info:
      outTree.addSubtree columns
      outTree.addSymUse(field.symId, field.info)
      # The plugin takes fields from the checked nominal object declaration.
      outTree.addStrLit("*")
    outTree.addSubtree index

proc addObjectRead(outTree: var NifBuilder; ty, columns, index: NifCursor;
                   fields: ObjectDecl) =
  outTree.withTree OconstrX, ty.info:
    outTree.addSubtree ty
    for field in fields.fields:
      outTree.withTree KvU, field.name.info:
        outTree.addSymUse(field.name.symId, field.name.info)
        outTree.addFieldRead(columns, index, field.name)

proc addObjectWrite(outTree: var NifBuilder; columns, index, value: NifCursor;
                    fields: ObjectDecl) =
  outTree.withTree StmtsS, value.info:
    for field in fields.fields:
      outTree.withTree AsgnS, field.name.info:
        outTree.addFieldRead(columns, index, field.name)
        outTree.withTree DotX, value.info:
          outTree.addSubtree value
          outTree.addSymUse(field.name.symId, field.name.info)
          outTree.addStrLit("*")

proc transform(input: NifCursor; defs: NifCursor): NifBuilder =
  let argCount = if pluginName(input) == "toObjectMod": 4 else: 3
  if not hasArguments(input, argCount):
    return errorTree("object plugin received an invalid argument list", input)

  var args = callArgs(input)
  let tyArg = args
  args.skip()
  let columns = args
  args.skip()
  let index = args
  args.skip()

  let ty = unwrapType(tyArg)
  let decl = findDecl(defs, ty.symId)
  
  if not decl.hasMore:
    return needTypes(@[ty.symId])
  if decl.isTypevarDecl:
    return deferExpansion()
  let body = asTypeDecl(decl).body
  
  if not body.hasMore or body.typeKind != ObjectT:
    return errorTree("object conversion requires a nominal object type", tyArg)

  let fields = asObjectDecl(body)
  if pluginName(input) == "toObjectMod":
    result = createTree()
    result.addObjectWrite(columns, index, args, fields)
  else:
    result = createTree()
    result.addObjectRead(ty, columns, index, fields)

var input = loadPluginInput()
let defs = loadTypeDefinitions()
saveTree transform(input, defs)
