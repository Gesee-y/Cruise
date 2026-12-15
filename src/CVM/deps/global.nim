  # ################################################################################################################################## #
 # ###################################################### GLOBAL SYMBOL TABLE ####################################################### #
# ################################################################################################################################## #

type
  SymbolTable = object
    symToTypeId: Table[string, int]
    symTextToSymId: Table[string, SymId]
    symLiveness: Table[string, string]
    symToDecl: Table[string, NifCursor]

var symTable = SymbolTable()

proc addSym(name: string, id: SymId) =
  symTable.symTextToSymId[name] = id

proc setSymType(name: string, id: int) =
  symTable.symToTypeId[name] = id

proc addDecl(name: string, decl: NifCursor) =
  symTable.symToDecl[name] = decl

proc setLiveness(name: string, l: Liveness) =
  symTable.symLiveness[name] = l

proc setSymDeath(name: string, d: LineInfo) =
  assert name in symTable.symLiveness, "setSymDeath: `" & name & "` is unknown."
  try: 
    symTable.symLiveness[name].dead = d
  except: discard


