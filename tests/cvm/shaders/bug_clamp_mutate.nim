import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_clamp_mutate")

proc main(res {.ssbo.}: var seq[float32]) =
  var x: float32 = 5.0'f32
  let y = clamp(x, 0.0'f32, 1.0'f32)
  res[0] = x
  res[1] = y
