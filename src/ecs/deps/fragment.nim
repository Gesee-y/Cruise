import plugins
import std/[syncio]

proc toSoATupleTy(def, c: NifCursor, n: NifCursor): NifBuilder =
  result = createTree()
  var ty = firstChild(c)
  skip ty # Skip calling template name
  var obj: NifCursor = ty

  # If it's an object type that was passed to the proc
  # Else it's a tuple
  if obj.kind == Symbol:
    var decl = findDecl(def, ty.symId)
    if not decl.hasMore:
      return needTypes(@[ty.symId])

    obj = firstChild(def).firstChild
    skip obj
    skip obj
    skip obj
    skip obj
  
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

