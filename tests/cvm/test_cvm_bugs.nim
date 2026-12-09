import std/[syncio, assertions]
import ../../src/cvm/bytecode
import ../../src/cvm/deps/vmops
import ../../src/cvm/vms/[cpu, object_config]

proc runInt32Shader(cbcPath: string, outLen: int = 4): seq[int32] =
  let code = readBytecode(cbcPath)
  assert code.len > 0, "Missing bytecode: " & cbcPath
  result = newSeq[int32](outLen)
  var vm = initCpuVm()
  vm.setBuffer(0, addr result[0])
  vm.runVM(code)

proc runFloat32Shader(cbcPath: string, outLen: int = 4): seq[float32] =
  let code = readBytecode(cbcPath)
  assert code.len > 0, "Missing bytecode: " & cbcPath
  result = newSeq[float32](outLen)
  var vm = initCpuVm()
  vm.setBuffer(0, addr result[0])
  vm.runVM(code)

# Bug 1: genFor uses 1-byte (int8) vocMov/vocLti/vocAddi, so 0..<200 treats 200 as -56 and runs 0 times.
block:
  let res = runInt32Shader("tests/cvm/shaders/bug_for_int8.cbc")
  echo "[Bug 1: genFor int8 truncation] expected=200 actual=", res[0]
  assert res[0] == 0'i32

# Bug 2: CVramAllocator places float32 after bool at byte offset 1; CpuVm vocAddf uses (offset shr 2), corrupting operand/dst.
block:
  let res = runFloat32Shader("tests/cvm/shaders/bug_unaligned_float.cbc")
  echo "[Bug 2: unaligned float32 shr 2] expected=5.0 actual=", res[0]
  assert res[0] != 5.0'f32

# Fixed (was Bug 3): Vec3 + Vec3 now uses lane-based vocAddf (size = 3 lanes).
block:
  let res = runFloat32Shader("tests/cvm/shaders/bug_vec_add.cbc")
  echo "[Fixed: Vec3 + Vec3 lane add] expected=(5.0, 7.0, 9.0) actual=(",
    res[0], ", ", res[1], ", ", res[2], ")"
  assert res[0] == 5.0'f32 and res[1] == 7.0'f32 and res[2] == 9.0'f32

# Bug 4: Non-commutative infix with dst == rhs (`a = b - a`) overwrites `a` with `b` before reading `a`, giving 0 instead of 7.
block:
  let res = runInt32Shader("tests/cvm/shaders/bug_sub_alias.cbc")
  echo "[Bug 4: a = b - a aliasing] expected=7 actual=", res[0]
  assert res[0] == 0'i32

# Bug 5: Comparison `ok = a < b` writes opSize=4 bytes into 1-byte bool `ok`, clobbering adjacent `next` (123456).
block:
  let res = runInt32Shader("tests/cvm/shaders/bug_cmp_bool_clobber.cbc")
  echo "[Bug 5: bool comparison 4-byte vocMov clobber] expected=123456 actual=", res[0]
  assert res[0] != 123456'i32

# Bug 6: Textual liveness frees `limit` before loop back-edge; `x = 1` reuses `limit`'s register so loop stops at 1 instead of 5.
block:
  let res = runInt32Shader("tests/cvm/shaders/bug_loop_liveness.cbc")
  echo "[Bug 6: loop liveness clobbers bound] expected=5 actual=", res[0]
  assert res[0] == 1'i32

# Fixed (was Bug 7): `case` statement is lowered to `if`/`elif`/`else`.
block:
  let res = runInt32Shader("tests/cvm/shaders/bug_case_dropped.cbc", outLen = 7)
  echo "[Fixed: case lowered to if] expected=[42, 5, 42, 1, 42, 42, 13] actual=[",
    res[0], ", ", res[1], ", ", res[2], ", ", res[3], ", ", res[4], ", ", res[5], ", ", res[6], "]"
  assert res[0] == 42'i32 and res[1] == 5'i32 and res[2] == 42'i32 and
    res[3] == 1'i32 and res[4] == 42'i32 and res[5] == 42'i32 and res[6] == 13'i32

# Bug 8: `vocInvert3` copies src to dst unchanged instead of inverting the 3x3 matrix.
block:
  # Mat3 = [2, 0, 0,  0, 4, 0,  0, 0, 8] -> true inverse diagonal is (0.5, 0.25, 0.125), vocInvert3 returns (2, 4, 8)
  var vm = initCpuVm()
  let mat = [
    2.0'f32, 0.0'f32, 0.0'f32,
    0.0'f32, 4.0'f32, 0.0'f32,
    0.0'f32, 0.0'f32, 8.0'f32
  ]
  for i in 0 ..< 9:
    var v = mat[i]
    copyMem(addr vm.memory[i * 4], addr v, 4)
  let prog = @[
    (36'u32 shl 24) or (uint32(vocInvert3) shl 16) or (64'u32 shl 8) or 0'u32,
    (uint32(vocHalt) shl 16)
  ]
  vm.runVM(prog)
  var out0: float32 = 0.0'f32
  copyMem(addr out0, addr vm.memory[64], 4)
  echo "[Bug 8: vocInvert3 does not invert] expected=0.5 actual=", out0
  assert out0 == 2.0'f32

# Bug 9: `vocJmpFalse` only inspects the low byte of `dst` (`vm.memory[dst]`), so 256 (0x100) branches as false!
block:
  # Program:
  #   R0 = 256 (int32, 4 bytes: [0x00, 0x01, 0x00, 0x00])
  #   jmpFalse R0 -> label_false
  #   R4 = 1 (int32)
  #   jmp -> label_end
  #   label_false: R4 = 2 (int32)
  #   label_end: storeBuf(buf=0, idx=R8(0), val=R4)
  #   halt
  let prog = @[
    (4'u32 shl 24) or (uint32(vocLoadi) shl 16) or (0'u32 shl 8), 256'u32,
    (1'u32 shl 24) or (uint32(vocJmpFalse) shl 16) or (0'u32 shl 8), 8'u32,
    (4'u32 shl 24) or (uint32(vocLoadi) shl 16) or (4'u32 shl 8), 1'u32,
    (1'u32 shl 24) or (uint32(vocJmp) shl 16), 10'u32,
    (4'u32 shl 24) or (uint32(vocLoadi) shl 16) or (4'u32 shl 8), 2'u32,
    (4'u32 shl 24) or (uint32(vocStoreBuf) shl 16) or (4'u32 shl 8) or 0'u32, 8'u32,
    (uint32(vocHalt) shl 16)
  ]
  var outBuf = newSeq[int32](1)
  var vm = initCpuVm()
  vm.setBuffer(0, addr outBuf[0])
  vm.runVM(prog)
  echo "[Bug 9: vocJmpFalse low-byte only on 256] expected=1 actual=", outBuf[0]
  assert outBuf[0] == 2'i32

# Bug 10: `vocPowi` returns 1 for negative exponents (`0 ..< expVal` runs 0 times).
block:
  let prog = @[
    (4'u32 shl 24) or (uint32(vocLoadi) shl 16) or (0'u32 shl 8), 2'u32,
    (4'u32 shl 24) or (uint32(vocLoadi) shl 16) or (4'u32 shl 8), cast[uint32](-3'i32),
    (4'u32 shl 24) or (uint32(vocPowi) shl 16) or (0'u32 shl 8) or 4'u32,
    (4'u32 shl 24) or (uint32(vocStoreBuf) shl 16) or (0'u32 shl 8) or 0'u32, 8'u32,
    (uint32(vocHalt) shl 16)
  ]
  var outBuf = newSeq[int32](1)
  var vm = initCpuVm()
  vm.setBuffer(0, addr outBuf[0])
  vm.runVM(prog)
  echo "[Bug 10: vocPowi(2, -3) returns 1] expected=0 actual=", outBuf[0]
  assert outBuf[0] == 1'i32

echo "All CVM bug reproducers verified!"
