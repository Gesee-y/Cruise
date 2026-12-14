import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_user_array")

proc main(res {.ssbo.}: var seq[int32]) =
  var arr: array[4, int32] = [10'i32, 20'i32, 30'i32, 40'i32]
  arr[1] = arr[0] + arr[2]
  res[0] = arr[1]
