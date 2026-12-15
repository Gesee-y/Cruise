import vm_runner
import std/[syncio, assertions]
import ../../src/CVM/[bytecode, disassembler]

let res = runInt32Shader("bug_var_param.cbc")
echo "[Test: var param copy-back]"
assert res[0] == 15'i32, "Expected 15, got: " & $res[0]
echo "ok"
