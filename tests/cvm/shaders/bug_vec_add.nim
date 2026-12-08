import ../../../src/cvm/[bytecode, default_type]

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_vec_add")
setShaderType(Vec3, "vec3f")

proc main(res {.ssbo.}: var seq[float32]) =
  let a = newVec3f(1.0'f32, 2.0'f32, 3.0'f32)
  let b = newVec3f(4.0'f32, 5.0'f32, 6.0'f32)
  let c = a + b
  res[0] = c.x
  res[1] = c.y
  res[2] = c.z
