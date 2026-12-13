import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("bug_return_int32_local.cbc")
echo "[Test: returning int32 local]"
assert res[0] == 305419896'i32
