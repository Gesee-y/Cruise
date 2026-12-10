{.feature: "assumeSync".}

import ../../../src/cvm/[bytecode, default_type]

translateToBytecode()
setShaderName("bug_inverse_cpu")
setShaderType(Mat3, "mat3f")
setShaderType(Mat4, "mat4f")
setShaderType(Vec3, "vec3f")
setShaderType(Vec4, "vec4f")

var mat3 {.uniform.}: Mat3 = Mat3()
var mat4 {.uniform.}: Mat4 = Mat4()

proc main(res {.ssbo.}: var seq[float32]) =
  let inv3 = inverse(mat3) * newVec3f(1.0'f32, 1.0'f32, 1.0'f32)
  let inv4 = inverse(mat4) * newVec4f(1.0'f32, 1.0'f32, 1.0'f32, 1.0'f32)
  res[0] = inv3.x
  res[1] = inv3.y
  res[2] = inv3.z
  res[3] = inv4.x
  res[4] = inv4.y
  res[5] = inv4.z
  res[6] = inv4.w
