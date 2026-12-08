import ../../../src/cvm/[bytecode, default_type]

translateToBytecode()
setShaderName("tests/cvm/shaders/bug_dot_call")
setShaderType(Vec2, "vec2f")

proc helper(a: Vec2, b: Vec2): float32 =
  return dot(a, b)

proc main(res {.ssbo.}: var seq[float32]) =
  let v = Vec2(x: 3.0'f32, y: 4.0'f32)
  res[0] = helper(v, v)
