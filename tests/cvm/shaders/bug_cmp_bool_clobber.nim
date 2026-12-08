import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_cmp_bool_clobber")

proc main(res {.ssbo.}: var seq[int32]) =
  var ok: bool = false
  var next: int32 = 123456'i32
  var a: int32 = 1'i32
  var b: int32 = 2'i32
  ok = a < b
  res[0] = next
