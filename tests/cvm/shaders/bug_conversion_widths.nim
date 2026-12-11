import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("shaders/bug_conversion_widths")

proc main(res {.ssbo.}: var seq[int32]) =
  let signedNarrow: int8 = -7'i8
  let signedWide: int64 = int64(signedNarrow)
  res[0] = int32(signedWide)

  let unsignedNarrow: uint8 = 255'u8
  let unsignedWide: uint64 = uint64(unsignedNarrow)
  res[1] = int32(unsignedWide)

  let signedAsUnsigned: uint32 = uint32(signedNarrow)
  res[2] = int32(signedAsUnsigned)

  let signedFromFloat: int16 = int16(-12.75'f32)
  res[3] = int32(signedFromFloat)

  let unsignedFromFloat: uint32 = uint32(float64(4294967295'u32))
  res[4] = int32(unsignedFromFloat)

  let signedFromFloat64: int64 = int64(-42.875'f64)
  res[5] = int32(signedFromFloat64)

  let float32To64: float64 = float64(1.25'f32)
  let float64To32: float32 = float32(float32To64)
  res[6] = int32(float64To32)

  let signedForFloat: int64 = -1234'i64
  let floatFromSigned: float64 = float64(signedForFloat)
  res[7] = int32(int64(floatFromSigned))

  let unsignedForFloat: uint64 = 4294967295'u64
  res[10] = int32(unsignedForFloat)
  let floatFromUnsigned: float64 = float64(unsignedForFloat)
  res[8] = int32(uint64(floatFromUnsigned))

  let narrowedSigned: int8 = int8(257'i64)
  res[9] = int32(narrowedSigned)

  let boolSource: bool = true
  res[11] = int32(int64(boolSource))
  res[12] = int32(float64(boolSource))
  res[13] = int32(bool(-0.5'f32))
  res[14] = int32(bool(unsignedForFloat))
  res[15] = int32(bool(-0.5'f64))
