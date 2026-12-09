import vm_runner
import std/[syncio, assertions]
import ../../src/cvm/[bytecode]

# CVramAllocator places float32 after bool at byte offset 1; 
# CpuVm vocAddf uses (offset shr 2), corrupting operand/dst.
let res = runFloat32Shader("shaders/bug_unaligned_float.cbc")
echo "[Test: unaligned float32 shr 2]"
assert res[0] == 5.0'f32
echo "ok"
