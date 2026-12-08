import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_clamp_mutate")

proc main(res {.ssbo.}: var seq[float32]) =
  var x: float32 = float32(5.0)
  let y = clamp(x, float32(0.0), float32(1.0))
  res[0] = x
  res[1] = y
