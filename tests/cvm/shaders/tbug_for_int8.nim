import ../../../src/CVM/bytecode

translateToBytecode()
setShaderName("tbug_for_int8")

proc main(res {.ssbo.}: var seq[int32]) =
  var count: int32 = 0'i32
  for i in 0'i32 ..< 200'i32:
    count += 1'i32
  res[0] = count
