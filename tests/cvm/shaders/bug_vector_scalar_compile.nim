import ../../../src/cvm/[bytecode, default_type]

translateToBytecode()
setShaderName("bug_vector_scalar_compile")
setShaderType(Vec2, "vec2f")
setShaderType(Vec3, "vec3f")
setShaderType(Vec4, "vec4f")

proc main(res {.ssbo.}: var seq[float32]) =
  let v2 = newVec2f(1.0'f32, 2.0'f32)
  let v3 = newVec3f(1.0'f32, 2.0'f32, 3.0'f32)
  let v4 = newVec4f(1.0'f32, 2.0'f32, 3.0'f32, 4.0'f32)
  let plus2 = v2 + 1.0'f32
  let minus2 = v2 - 1.0'f32
  let plus4 = v4 + 1.0'f32
  let minus4 = v4 - 1.0'f32
  let scalarPlusVec3 = 1.0'f32 + v3
  let scalarMinusVec3 = 1.0'f32 - v3
  res[0] = plus2.x + minus2.y + plus4.x + minus4.y +
    scalarPlusVec3.x + scalarMinusVec3.y
