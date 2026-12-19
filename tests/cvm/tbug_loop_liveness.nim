import vm_runner
import ../../src/CVM/[bytecode, disassembler]
import std/[syncio, assertions]

let res = runInt32Shader("shaders/bug_loop_liveness.cbc")
disassemble(readBytecode("shaders/bug_loop_liveness.cbc"))
echo "[Test: loop liveness clobbers bound]"
assert res[0] == 5'i32
echo "ok"
