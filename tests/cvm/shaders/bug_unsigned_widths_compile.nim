import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("bug_unsigned_widths_compile")

proc main(res {.ssbo.}: var seq[int32]) =
  var a: uint8 = 1'u8
  var b: uint16 = 2'u16
  var c: int8 = 1'i8
  var d: int16 = 2'i16
  if a < 2'u8: res[0] = 1
  if b < 3'u16: res[1] = 1
  if c < 2'i8: res[2] = 1
  if d < 3'i16: res[3] = 1
