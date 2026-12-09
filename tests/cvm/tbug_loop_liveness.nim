import vm_runner
import std/[syncio, assertions]
import ../../src/cvm/[bytecode, disassembler]

let res = runInt32Shader("shaders/bug_loop_liveness.cbc")
echo "[Test: loop liveness clobbers bound]"
assert res[0] == 5'i32
echo "ok"
