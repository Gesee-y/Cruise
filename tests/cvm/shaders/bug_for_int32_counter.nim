import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_for_int32_counter")

proc main(res {.ssbo.}: var seq[int32]) =
  var count: int32 = 0'i32
  var last: int32 = -1'i32
  for i in 0'i32 ..< 300'i32:
    count += 1'i32
    last = i
    if count == 257'i32:
      break
  res[0] = count
  res[1] = last
