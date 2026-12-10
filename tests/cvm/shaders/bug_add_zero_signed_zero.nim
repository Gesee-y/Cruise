import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_add_zero_signed_zero")

proc main(res {.ssbo.}: var seq[float32]) =
  let negativeZero = -0.0'f32
  let sum = negativeZero + 0.0'f32
  res[0] = 1.0'f32 / sum
