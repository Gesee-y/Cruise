import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_short_circuit")

proc sideEffect(hit: var int32): bool =
  hit = 999'i32
  return true

proc main(res {.ssbo.}: var seq[int32]) =
  var hit: int32 = 0'i32
  var cond: bool = false
  if cond and sideEffect(hit):
    res[0] = 1'i32
  else:
    res[0] = 2'i32
  res[1] = hit

  var hit2: int32 = 0'i32
  var cond2: bool = true
  if cond2 or sideEffect(hit2):
    res[2] = 3'i32
  else:
    res[2] = 4'i32
  res[3] = hit2
