import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_if_expr")

proc main(res {.ssbo.}: var seq[int32]) =
  var a: int32 = 7'i32
  var b: int32 = if a < 10'i32: 100'i32 else: 200'i32
  res[0] = b
