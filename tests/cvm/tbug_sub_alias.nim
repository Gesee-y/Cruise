import vm_runner
import std/[syncio, assertions]
import ../../src/cvm/[bytecode]

# Bug 4: Non-commutative infix with dst == rhs (`a = b - a`) overwrites `a` with `b` before reading `a`, giving 0 instead of 7.
let res = runInt32Shader("shaders/bug_sub_alias.cbc")
echo "[Test: a = b - a aliasing]"
assert res[0] == 7'i32
echo "ok"
