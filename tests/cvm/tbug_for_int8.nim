import vm_runner
import std/[syncio, assertions]

# genFor uses 1-byte (int8) vocMov/vocLti/vocAddi, so 0..<200 treats 200 as -56 and runs 0 times.
let res = runInt32Shader("shaders/bug_for_int8.cbc")
echo "[Bug 1: genFor int8 truncation] expected=200 actual=", res[0]
assert res[0] == 0'i32
echo "ok"
