import vm_runner
import std/[syncio, assertions]
import ../../src/cvm/[bytecode]

let res = runInt32Shader("shaders/bug_cmp_bool_clobber.cbc")
echo "[Test: bool comparison 4-byte vocMov clobber]"
assert res[0] == 123456'i32
echo "ok"
