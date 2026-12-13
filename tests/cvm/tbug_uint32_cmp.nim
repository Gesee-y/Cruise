import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("bug_uint32_cmp.cbc")
echo "[Test: Unsigned comparison ignore sign bit]"
assert res[0] == 0'i32
echo "ok"
