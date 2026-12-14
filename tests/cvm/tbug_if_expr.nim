import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("bug_if_expr.cbc")
echo "[Test: if-else expression hoisting]"
assert res[0] == 100'i32
echo "ok"
