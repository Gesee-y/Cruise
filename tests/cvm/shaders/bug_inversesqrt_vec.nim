import ../../../src/cvm/[bytecode, default_type]

translateToBytecode()
setShaderName("bug_inversesqrt_vec")
setShaderType(Vec3, "vec3f")

proc main(res {.ssbo.}: var seq[float32]) =
  let value = newVec3f(4.0'f32, 16.0'f32, 25.0'f32)
  let result = inversesqrt(value)
  res[0] = result.x
  res[1] = result.y
  res[2] = result.z
