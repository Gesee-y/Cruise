import vm_runner
import std/[syncio, assertions]

let res = runFloat32Shader("shaders/bug_add_zero_signed_zero.cbc")
echo "[Bug: x + 0 rewrites signed zero] expected positive infinity, actual=",
  res[0]
assert res[0] < 0.0'f32
