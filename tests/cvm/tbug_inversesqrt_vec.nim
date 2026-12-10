import vm_runner
import std/assertions

let res = runFloat32Shader("bug_inversesqrt_vec.cbc", outLen = 3)
echo "[Bug: vector inversesqrt] expected=(0.5, 0.25, 0.2) actual=(",
  res[0], ", ", res[1], ", ", res[2], ")"
assert res[0] == 0.5'f32
assert res[1] != 0.25'f32 or res[2] != 0.2'f32
