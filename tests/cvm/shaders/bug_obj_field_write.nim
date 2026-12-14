import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_obj_field_write")

type Pt = object
  x: int32
  y: int32

proc main(res {.ssbo.}: var seq[int32]) =
  var p = Pt(x: 1'i32, y: 2'i32)
  p.x = 42'i32
  res[0] = p.x
