  # ################################################################################################################################## #
 # ###################################################### GLOBAL SYMBOL TABLE ####################################################### #
# ################################################################################################################################## #

{.feature: "staticContracts".}

type
  CLiveness* = object
    birth*: LineInfo
    dead*: LineInfo

  SymbolTable = object
    symToTypeId: Table[string, int]
    symTextToSymId: Table[string, SymId]
    symLiveness: Table[string, CLiveness]
    symToDecl: Table[string, NifCursor]
    programName: string
    transpilation: set[TranspilationMode]

var symTable = SymbolTable(programName: "generated")

proc addSym*(name: string, id: SymId) =
  symTable.symTextToSymId[name] = id

proc hasSym*(name: string): bool =
  name in symTable.symToTypeId

proc symCount*(): int =
  symTable.symToTypeId.len

proc setSymType*(name: string, id: int) =
  symTable.symToTypeId[name] = id

proc getSymType*(name: string): int =
  symTable.symToTypeId.getOrDefault(name, -1)

proc addDecl*(name: string, decl: NifCursor) =
  symTable.symToDecl[name] = decl

proc setLiveness*(name: string, l: CLiveness) =
  symTable.symLiveness[name] = l

proc hasLiveness*(name: string): bool =
  name in symTable.symLiveness

proc getLiveness*(name: string): CLiveness =
  symTable.symLiveness.getOrDefault(name)

proc setSymDeath*(name: string, d: LineInfo) =
  if name in symTable.symLiveness:
    symTable.symLiveness[name].dead = d

proc setProgramName*(name: string) =
  symTable.programName = name

proc getProgramName*(): string =
  symTable.programName

proc addTranspilation*(mode: TranspilationMode) =
  symTable.transpilation.incl(mode)

proc getTranspilation*(): set[TranspilationMode] =
  symTable.transpilation

func firstDotPart*(s: string): string =
  let parts = s.split(".")
  if parts.len > 0: parts[0] else: s

func lastDotPart*(s: string): string =
  let parts = s.split(".")
  if parts.len > 0: parts[^1] else: s
