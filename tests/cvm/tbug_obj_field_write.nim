import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("bug_obj_field_write.cbc")
echo "[Test: object field write]"
assert res[0] == 42'i32
echo "ok"
