import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_unaligned_float")

proc main(res {.ssbo.}: var seq[float32]) =
  var flag: bool = true
  var a: float32 = 2.0'f32
  var b: float32 = 3.0'f32
  if flag:
    res[0] = a + b
