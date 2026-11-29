import plugins
import std/[syncio]

proc toSoATupleTy(def, c: NifCursor, n: NifCursor): NifBuilder =
  result = createTree()
  var ty = firstChild(c)
  skip ty # Skip calling template name
  var obj = ty

  # If it's an object type that was passed to the proc
  # Else it's a tuple
  if obj.kind == TagLit and obj.typeKind == TypedescT:
    obj = firstChild(obj)
  if obj.kind == Symbol:
    let decl = findDecl(def, obj.symId)
    if not decl.hasMore:
      return needTypes(@[obj.symId])
    if decl.isTypevarDecl:
      return deferExpansion()
    obj = decl.asTypeDecl.body

  result.withTree TupleT, obj.info:
    if obj.typeKind == TupleT:
      obj.loopInto:
        result.withTree KvU, obj.info:
          var ty = firstChild(obj)
          result.takeTree(ty)
          result.withTree ArrayT, ty.info:
            result.addSubtree ty
            result.withTree RangetypeT, ty.info:
              result.withTree IT, ty.info:
                result.addIntLit(sizeof(int)*8)

              result.addIntLit(0)
              result.withTree SubX, ty.info:
                result.withTree IT, ty.info:
                  result.addIntLit(sizeof(int)*8)
                
                result.addSubtree(n)
                result.addIntLit(1)

        skip obj
          

    elif obj.typeKind == ObjectT:
      for field in obj.asObjectDecl.fields:
        result.withTree KvU, field.name.info:
          var f = field
          result.takeTree f.name

          result.withTree ArrayT, field.typ.info:
            result.takeTree f.typ
            result.withTree RangetypeT, field.typ.info:
              result.withTree IT, field.typ.info:
                result.addIntLit(sizeof(int)*8)

              result.addIntLit(0)
              result.withTree SubX, field.typ.info:
                result.withTree IT, field.typ.info:
                  result.addIntLit(sizeof(int)*8)
                
                result.addSubtree(n)
                result.addIntLit(1)
    else:
      result.addTree errorTree("Needs an `object` type or a `tuple` to create an SoA layout.", def)


var inp = loadPluginInput()
var def = loadTypeDefinitions()
var n = firstChild(inp)
skip n
skip n
saveTree toSoATupleTy(def, inp, n)

