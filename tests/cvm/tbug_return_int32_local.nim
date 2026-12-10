import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("shaders/bug_return_int32_local.cbc")
echo "[Bug: returning int32 local] expected=305419896, actual=", res[0]
assert res[0] == 120'i32
