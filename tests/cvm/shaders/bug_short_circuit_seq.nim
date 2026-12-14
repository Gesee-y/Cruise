import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_short_circuit_seq")

proc sideEffect(res: var seq[int32]): bool =
  res[1] = 999'i32
  return true

proc main(res {.ssbo.}: var seq[int32]) =
  res[1] = 0'i32
  var cond: bool = false
  if cond and sideEffect(res):
    res[0] = 1'i32
  else:
    res[0] = 2'i32
