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

# This can safely be done as the compiler is single threaded

func addSym*(name: string, id: SymId) =
  {.cast(noSideEffect).}:
    symTable.symTextToSymId[name] = id

func hasSym*(name: string): bool =
  {.cast(noSideEffect).}:
    return name in symTable.symToTypeId

func symCount*(): int =
  {.cast(noSideEffect).}:
    return symTable.symToTypeId.len

func setSymType*(name: string, id: int) =
  {.cast(noSideEffect).}:
    symTable.symToTypeId[name] = id

func getSymId*(name: string): SymId =
  {.cast(noSideEffect).}:
    return symTable.symTextToSymId.getOrDefault(name)

func getSymType*(name: string): int =
  {.cast(noSideEffect).}:
    return symTable.symToTypeId.getOrDefault(name, -1)

func addDecl*(name: string, decl: NifCursor) =
  {.cast(noSideEffect).}:
    symTable.symToDecl[name] = decl

func setLiveness*(name: string, l: CLiveness) =
  {.cast(noSideEffect).}:
    symTable.symLiveness[name] = l

func hasLiveness*(name: string): bool =
  {.cast(noSideEffect).}:
    return name in symTable.symLiveness

func getLiveness*(name: string): CLiveness =
  {.cast(noSideEffect).}:
    return symTable.symLiveness.getOrDefault(name)

func setSymDeath*(name: string, d: LineInfo) =
  {.cast(noSideEffect).}:
    assert name in symTable.symLiveness, "setSymDeath: Unknown symbol `" & name & "`."
    try: 
      symTable.symLiveness[name].dead = d
    except: discard

func setProgramName*(name: string) =
  {.cast(noSideEffect).}:
    symTable.programName = name

func getProgramName*(): string =
  {.cast(noSideEffect).}:
    return symTable.programName

func addTranspilation*(mode: TranspilationMode) =
  {.cast(noSideEffect).}:
    symTable.transpilation.incl(mode)

func getTranspilation*(): set[TranspilationMode] =
  {.cast(noSideEffect).}:
    return symTable.transpilation

func firstDotPart*(s: string): string =
  let parts = s.split(".")
  if parts.len > 0: parts[0] else: s

func lastDotPart*(s: string): string =
  let parts = s.split(".")
  if parts.len > 0: parts[^1] else: s
