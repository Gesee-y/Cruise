import vm_runner
import std/[syncio, assertions]
import ../../src/cvm/bytecode

const bytecodePath = "shaders/bug_conversion_widths.cbc"
let code = readBytecode(bytecodePath)
let profile = analyzeBytecode(code)
assert bfFloat64 in profile.features

let res = runInt32Shader(bytecodePath, 16)
echo "[Test: CVM scalar conversion widths]"
assert res[0] == -7'i32
assert res[1] == 255'i32
assert res[2] == -7'i32
assert res[3] == -12'i32
assert res[4] == -1'i32
assert res[5] == -42'i32
assert res[6] == 1'i32
assert res[7] == -1234'i32
assert res[8] == -1'i32
assert res[9] == 1'i32
assert res[10] == -1'i32
assert res[11] == 1'i32
assert res[12] == 1'i32
assert res[13] == 1'i32
assert res[14] == 1'i32
assert res[15] == 1'i32
echo "ok"
