import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("bug_neq_plugin_crash")

proc helper(a: int32, b: int32): int32 =
  return a + b

proc main(res {.ssbo.}: var seq[int32]) =
  var a: int32 = -3'i32
  var c: int32 = 7'i32
  if 4'i32 != helper((a * -3'i32), (-(7'i32))):
    c = 1'i32
  res[0] = c
