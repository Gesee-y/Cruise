import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("bug_int64_literal")

proc main(res {.ssbo.}: var seq[int64]) =
  let value: int64 = 4294967297'i64
  res[0] = value
