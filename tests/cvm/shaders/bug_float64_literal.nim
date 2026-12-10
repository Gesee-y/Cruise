import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("bug_float64_literal")

proc main(res {.ssbo.}: var seq[float64]) =
  let value: float64 = 1.5'f64
  res[0] = value
