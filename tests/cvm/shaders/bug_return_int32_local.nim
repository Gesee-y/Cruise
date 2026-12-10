import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_return_int32_local")

proc getValue(): int32 =
  var guard: int32 = 287454020'i32
  var value: int32 = 305419896'i32
  if guard == -1'i32:
    value = guard
  return value

proc main(res {.ssbo.}: var seq[int32]) =
  res[0] = getValue()
