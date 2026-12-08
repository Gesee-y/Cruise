import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_sub_alias")

proc main(res {.ssbo.}: var seq[int32]) =
  var a: int32 = 3'i32
  var b: int32 = 10'i32
  a = b - a
  res[0] = a
