import std/[syncio, assertions]
import ../../src/CVM/bytecode
import ../../src/CVM/vms/[cpu, object_config]

echo "[Test: case statement dropped in toIR]"

let code = readBytecode("bug_case_dropped.cbc")
assert code.len > 0, "Missing bytecode: tests/CVM/shaders/bug_case_dropped.cbc"
var res = newSeq[int32](7)
var vm = initCpuVm()
vm.setBuffer(0, addr res[0])
vm.runVM(code)

echo "case results: ", res[0], " ", res[1], " ", res[2], " ", res[3], " ", res[4], " ", res[5], " ", res[6]
assert res[0] == 42'i32
assert res[1] == 5'i32
assert res[2] == 42'i32
assert res[3] == 1'i32
assert res[4] == 42'i32
assert res[5] == 42'i32
assert res[6] == 13'i32
