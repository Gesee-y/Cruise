import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("bug_short_circuit.cbc")
echo "[Test: short-circuit and/or]"
assert res[0] == 2'i32 and res[1] == 0'i32 and res[2] == 3'i32 and res[3] == 0'i32
echo "ok"
