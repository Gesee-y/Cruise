import ../../src/cvm/bytecode
import ../../src/cvm/vms/[cpu, object_config]
import std/[assertions]

proc runInt32Shader*(cbcPath: string, outLen: int = 4): seq[int32] =
  let code = readBytecode(cbcPath)
  assert code.len > 0, "Missing bytecode: " & cbcPath
  result = newSeq[int32](outLen)
  var vm = initCpuVm()
  vm.setBuffer(0, addr result[0])
  vm.runVM(code)

proc runFloat32Shader*(cbcPath: string, outLen: int = 4): seq[float32] =
  let code = readBytecode(cbcPath)
  assert code.len > 0, "Missing bytecode: " & cbcPath
  result = newSeq[float32](outLen)
  var vm = initCpuVm()
  vm.setBuffer(0, addr result[0])
  vm.runVM(code)
