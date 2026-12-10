import ../../src/cvm/bytecode
import ../../src/cvm/vms/cpu
import std/[syncio, assertions]

let path = "bug_inverse_cpu.cbc"
let code = readBytecode(path)
assert code.len > 0, "Missing bytecode: " & path
let limitedCode = readBytecode(path, maxBytecodeWord = 1)
echo "[Bug: readBytecode maxBytecodeWord=1] expected<=1 words actual=",
  limitedCode.len
assert limitedCode.len > 1, "readBytecode unexpectedly enforced its word limit"

var result = newSeq[float32](7)
var vm = initCpuVm()
vm.setBuffer(0, addr result[0])
vm.setUniforms(@[
  cast[uint32](2.0'f32), 0'u32, 0'u32,
  0'u32, cast[uint32](4.0'f32), 0'u32,
  0'u32, 0'u32, cast[uint32](8.0'f32),
  cast[uint32](2.0'f32), 0'u32, 0'u32, 0'u32,
  0'u32, cast[uint32](4.0'f32), 0'u32, 0'u32,
  0'u32, 0'u32, cast[uint32](8.0'f32), 0'u32,
  0'u32, 0'u32, 0'u32, cast[uint32](16.0'f32)
])
vm.runVM(code)

echo "[Bug: CPU mat3 inverse] expected=(0.5, 0.25, 0.125) actual=(",
  result[0], ", ", result[1], ", ", result[2], ")"
assert result[0] == 2.0'f32 and result[1] == 4.0'f32 and
  result[2] == 8.0'f32
echo "[Bug: CPU mat4 inverse] expected=(0.5, 0.25, 0.125, 0.0625) actual=(",
  result[3], ", ", result[4], ", ", result[5], ", ", result[6], ")"
assert result[3] == 2.0'f32 and result[4] == 4.0'f32 and
  result[5] == 8.0'f32 and result[6] == 16.0'f32
