import ../../../src/cvm/[bytecode, default_type]

translateToBytecode()
setShaderName("bug_vec_div_scalar")
setShaderType(Vec3, "vec3f")

proc main(res {.ssbo.}: var seq[float32]) =
  let value = newVec3f(4.0'f32, 8.0'f32, 12.0'f32)
  let result = value / 2.0'f32
  res[0] = result.x
  res[1] = result.y
  res[2] = result.z
