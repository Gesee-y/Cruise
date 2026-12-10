import ../../../src/cvm/[bytecode, default_type]

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_scalar_left_vec_mul")
setShaderType(Vec3, "vec3f")

proc main(res {.ssbo.}: var seq[float32]) =
  let value = newVec3f(2.0'f32, 3.0'f32, 4.0'f32)
  let result = 2.0'f32 * value
  res[0] = result.x
  res[1] = result.y
  res[2] = result.z
