import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_case_dropped")

proc main(res {.ssbo.}: var seq[int32]) =
  var x: int32 = 1'i32
  var r: int32 = 99'i32
  case x
  of 1'i32:
    r = 42'i32
  else:
    r = 77'i32
  res[0] = r
