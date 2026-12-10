import std/math
import ../../../src/cvm/[bytecode, default_type]

translateToBytecode()
setShaderName("bug_vector_builtin_compile")
setShaderType(Vec3, "vec3f")

proc main(res {.ssbo.}: var seq[float32]) =
  let value = newVec3f(1.0'f32, 4.0'f32, 9.0'f32)
  discard sqrt(value)
  discard sin(value)
  discard cos(value)
