import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("bug_user_array.cbc")
echo "[Test: user array]"
assert res[0] == 40'i32
echo "ok"
