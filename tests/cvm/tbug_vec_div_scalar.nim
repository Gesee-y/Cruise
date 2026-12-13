import vm_runner
import std/[syncio, assertions]

let res = runFloat32Shader("bug_vec_div_scalar.cbc", outLen = 3)
echo "[Test: Vec3 / scalar]"
assert res[0] == 2.0'f32 or res[1] == 4.0'f32 or res[2] == 6.0'f32
