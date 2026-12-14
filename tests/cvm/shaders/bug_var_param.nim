import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_var_param")

proc bump(x: var int32, delta: int32) =
  x = x + delta

proc main(res {.ssbo.}: var seq[int32]) =
  var a: int32 = 10'i32
  bump(a, 5'i32)
  res[0] = a
