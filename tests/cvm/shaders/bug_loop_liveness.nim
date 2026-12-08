import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_loop_liveness")

proc main(res {.ssbo.}: var seq[int32]) =
  var limit: int32 = 5'i32
  var sum: int32 = 0'i32
  for i in 0'i32 ..< limit:
    var x: int32 = 1'i32
    sum += x
  res[0] = sum
