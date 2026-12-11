import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("shaders/bug_for_int32_counter.cbc")
echo "[Test: int32 for-loop counter]"
assert res[0] == 257'i32 and res[1] == 256'i32
echo "ok"
