import vm_runner
import std/[syncio, assertions]

let res = runFloat32Shader("shaders/bug_vec_add.cbc")
echo "[Test: Vec3 + Vec3 lane add]"
assert res[0] == 5.0'f32 and res[1] == 7.0'f32 and res[2] == 9.0'f32
echo "ok"