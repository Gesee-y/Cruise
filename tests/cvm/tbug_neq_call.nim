import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("tests/cvm/shaders/bug_neq_plugin_crash.cbc")
echo "[Test: != with call]"
assert res[0] == 1'i32
echo "ok"
