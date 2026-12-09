import vm_runner
import std/[syncio, assertions]
import ../../src/cvm/[bytecode]

# genFor uses 1-byte (int8) vocMov/vocLti/vocAddi, so 0..<200 treats 200 as -56 and runs 0 times.
let res = runInt32Shader("shaders/bug_for_int8.cbc")
echo "[Test: genFor int8 truncation]"
assert res[0] == 200'i32
echo "ok"
