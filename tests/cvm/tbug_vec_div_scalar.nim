import vm_runner
import std/[syncio, assertions]

let res = runFloat32Shader("bug_vec_div_scalar.cbc", outLen = 3)
echo "[Bug: Vec3 / scalar] expected=(2, 4, 6) actual=(",
  res[0], ", ", res[1], ", ", res[2], ")"
assert res[0] != 2.0'f32 or res[1] != 4.0'f32 or res[2] != 6.0'f32
