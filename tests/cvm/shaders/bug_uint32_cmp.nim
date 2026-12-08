import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_uint32_cmp")

proc main(res {.ssbo.}: var seq[int32]) =
  var a: uint32 = 0x80000000'u32
  var b: uint32 = 1'u32
  var outVal: int32 = 0'i32
  if a < b:
    outVal = 1'i32
  res[0] = outVal
