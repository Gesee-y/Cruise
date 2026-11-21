import plugins

proc isTypevar(defs: NifCursor; s: SymId): bool =
  ## The compiler answers a request for a type variable with its `(typevar …)`
  ## declaration, so this is a positive test. Inferring "typevar" from a symbol's
  ## absence would instead report every not-yet-requested type as one.
  isTypevarDecl(findDecl(defs, s))

proc collectUnknown(defs: NifCursor; n: NifCursor; missing: var seq[SymId];
                    instanceArgs: bool) =
  ## Every symbol in `n` that has not been provided yet. Collected across the
  ## whole argument, so one request covers a level instead of one round each.
  var n = n
  if n.kind == Symbol:
    let decl = findDecl(defs, n.symId)
    if not decl.hasMore:
      missing.add n.symId
    elif instanceArgs and decl.stmtKind == TypeS and asTypeDecl(decl).typevars.typeKind == AtT:
      # A generic instance: `$` renders its arguments, so they are needed too.
      collectUnknown(defs, asTypeDecl(decl).typevars, missing, instanceArgs)
  elif n.kind == TagLit:
    n.into:
      while n.hasMore:
        collectUnknown(defs, n, missing, instanceArgs)
        skip n

proc unwrap(n: NifCursor): NifCursor =
  ## `typeof(x)` reaches a plugin as `(typedesc X)` while a written-out type
  ## expression does not, so normalize before looking at the type itself.
  result = n
  if result.typeKind == TypedescT:
    result = firstChild(result)

proc toSoATupleTy(res: var NifBuilder, def: NifCursor, n: int) =
  res.withTree TupleT, def.info:
    for field in def.fields:
      res.withTree KvU, field.name.info:
        var f = field
        res.takeTree f.name

        res.withTree ArrayT, field.typ.info:
          res.takeTree f.typ
          res.withTree, RangeTypeT, field.typ.info:
            res.withTree, IT, field.typ.info:
              res.addIntLit(sizeof(int)*8)

            res.addIntLit(0)
            res.addIntLit(n-1)

proc toSoAFragmentTy(res: var NifBuilder, def: NifCursor, n: int, p: bool) =
