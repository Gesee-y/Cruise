import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_neq_expr")

proc main(res {.ssbo.}: var seq[int32]) =
  var a: int32 = 2'i32
  var b: int32 = -6'i32
  if (a * (-(b))) != -2'i32:
    b = a
  res[0] = b
