import vm_runner
import std/[syncio, assertions]

let res = runFloat32Shader("shaders/bug_dot_call.cbc", outLen = 1)
echo "[Test: dot() in helper frame]"
assert res[0] == 25.0'f32
echo "ok"
