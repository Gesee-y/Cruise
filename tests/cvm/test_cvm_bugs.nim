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

# Fixed: genFor preserves the loop variable width for 0..<200.
block:
  let res = runInt32Shader("tests/cvm/shaders/bug_for_int8.cbc")
  echo "[Fixed: genFor int8 truncation] expected=200 actual=", res[0]
  assert res[0] == 200'i32

# Fixed: unaligned float32 register access preserves byte-addressed values.
block:
  let res = runFloat32Shader("tests/cvm/shaders/bug_unaligned_float.cbc")
  echo "[Fixed: unaligned float32 access] expected=5.0 actual=", res[0]
  assert res[0] == 5.0'f32

# Fixed (was Bug 3): Vec3 + Vec3 now uses lane-based vocAddf (size = 3 lanes).
block:
  let res = runFloat32Shader("tests/cvm/shaders/bug_vec_add.cbc")
  echo "[Fixed: Vec3 + Vec3 lane add] expected=(5.0, 7.0, 9.0) actual=(",
    res[0], ", ", res[1], ", ", res[2], ")"
  assert res[0] == 5.0'f32 and res[1] == 7.0'f32 and res[2] == 9.0'f32

# Fixed: non-commutative infix preserves `a` when evaluating `a = b - a`.
block:
  let res = runInt32Shader("tests/cvm/shaders/bug_sub_alias.cbc")
  echo "[Fixed: a = b - a aliasing] expected=7 actual=", res[0]
  assert res[0] == 7'i32

# Fixed: comparison assignment preserves adjacent values after writing a bool.
block:
  let res = runInt32Shader("tests/cvm/shaders/bug_cmp_bool_clobber.cbc")
  echo "[Fixed: bool comparison assignment] expected=123456 actual=", res[0]
  assert res[0] == 123456'i32

# Fixed: loop liveness keeps `limit` alive across the loop back-edge.
block:
  let res = runInt32Shader("tests/cvm/shaders/bug_loop_liveness.cbc")
  echo "[Fixed: loop liveness] expected=5 actual=", res[0]
  assert res[0] == 5'i32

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

# Bug 9: unsigned less-than uses the signed vocLti operation.
block:
  let prog = @[
    (4'u32 shl 24) or (uint32(vocLoadi) shl 16), 0x80000000'u32,
    (4'u32 shl 24) or (uint32(vocLoadi) shl 16) or (4'u32 shl 8), 1'u32,
    (4'u32 shl 24) or (uint32(vocLti) shl 16) or 4'u32,
    (1'u32 shl 24) or (uint32(vocStoreBuf) shl 16), 8'u32,
    (uint32(vocHalt) shl 16)
  ]
  var outBuf = newSeq[int32](1)
  var vm = initCpuVm()
  vm.setBuffer(0, addr outBuf[0])
  vm.runVM(prog)
  echo "[Bug 9: unsigned comparison uses signed ordering] expected=0 actual=", outBuf[0]
  assert outBuf[0] == 1'i32

# Bug 10: vocDot2 does not rebase its second source register inside a call frame.
block:
  let prog = @[
    (4'u32 shl 24) or (uint32(vocLoadf) shl 16) or (8'u32 shl 8),
      cast[uint32](100.0'f32),
    (4'u32 shl 24) or (uint32(vocLoadf) shl 16) or (12'u32 shl 8),
      cast[uint32](100.0'f32),
    (4'u32 shl 24) or (uint32(vocCall) shl 16) or (64'u32 shl 8) or 20'u32,
    10'u32, 32'u32 shl 16,
    (4'u32 shl 24) or (uint32(vocStoreBuf) shl 16) or (20'u32 shl 8), 24'u32,
    (uint32(vocHalt) shl 16),
    (4'u32 shl 24) or (uint32(vocLoadf) shl 16),
      cast[uint32](1.0'f32),
    (4'u32 shl 24) or (uint32(vocLoadf) shl 16) or (4'u32 shl 8),
      cast[uint32](2.0'f32),
    (4'u32 shl 24) or (uint32(vocLoadf) shl 16) or (8'u32 shl 8),
      cast[uint32](3.0'f32),
    (4'u32 shl 24) or (uint32(vocLoadf) shl 16) or (12'u32 shl 8),
      cast[uint32](4.0'f32),
    (8'u32 shl 24) or (uint32(vocDot2) shl 16) or (16'u32 shl 8),
    (4'u32 shl 24) or (uint32(vocMov) shl 16) or 16'u32,
    (uint32(vocRet) shl 16)
  ]
  var outBuf = newSeq[float32](1)
  var vm = initCpuVm()
  vm.setBuffer(0, addr outBuf[0])
  vm.runVM(prog)
  echo "[Bug 10: dot2 second source in call frame] expected=11 actual=", outBuf[0]
  assert outBuf[0] == 300.0'f32

# Bug 11: CPU vocInvert4 copies src to dst without inverting the matrix.
block:
  var vm = initCpuVm()
  let mat = [
    2.0'f32, 0.0'f32, 0.0'f32, 0.0'f32,
    0.0'f32, 4.0'f32, 0.0'f32, 0.0'f32,
    0.0'f32, 0.0'f32, 8.0'f32, 0.0'f32,
    0.0'f32, 0.0'f32, 0.0'f32, 16.0'f32
  ]
  for i in 0 ..< 16:
    var v = mat[i]
    copyMem(addr vm.memory[i * 4], addr v, 4)
  let prog = @[
    (64'u32 shl 24) or (uint32(vocInvert4) shl 16) or (64'u32 shl 8),
    (uint32(vocHalt) shl 16)
  ]
  vm.runVM(prog)
  var out0: float32 = 0.0'f32
  copyMem(addr out0, addr vm.memory[64], 4)
  echo "[Bug 10: vocInvert4 does not invert] expected=0.5 actual=", out0
  assert out0 == 2.0'f32

# Bug 12: readBytecode ignores maxBytecodeWord.
block:
  let code = readBytecode("tests/cvm/shaders/bug_for_int8.cbc",
    maxBytecodeWord = 1)
  echo "[Bug 12: readBytecode maxBytecodeWord] expected<=1 actual=", code.len
  assert code.len > 1

# A valid boolean condition is represented by 0 or 1. This verifies the
# non-taken path for true after loading a one-byte boolean value.
block:
  # Program:
  #   R0 = true
  #   jmpFalse R0 -> label_false
  #   R4 = 1 (int32)
  #   jmp -> label_end
  #   label_false: R4 = 2 (int32)
  #   label_end: storeBuf(buf=0, idx=R8(0), val=R4)
  #   halt
  let prog = @[
    (1'u32 shl 24) or (uint32(vocLoadi) shl 16) or (0'u32 shl 8), 1'u32,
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
  echo "[Valid bool branch] expected=1 actual=", outBuf[0]
  assert outBuf[0] == 1'i32

# Scalar vocPowi uses a lane count of 1 in the size field.
block:
  let prog = @[
    (4'u32 shl 24) or (uint32(vocLoadi) shl 16) or (0'u32 shl 8), 2'u32,
    (4'u32 shl 24) or (uint32(vocLoadi) shl 16) or (4'u32 shl 8), 3'u32,
    (1'u32 shl 24) or (uint32(vocPowi) shl 16) or (0'u32 shl 8) or 4'u32,
    (4'u32 shl 24) or (uint32(vocStoreBuf) shl 16) or (0'u32 shl 8) or 0'u32, 8'u32,
    (uint32(vocHalt) shl 16)
  ]
  var outBuf = newSeq[int32](1)
  var vm = initCpuVm()
  vm.setBuffer(0, addr outBuf[0])
  vm.runVM(prog)
  echo "[Valid scalar vocPowi] expected=8 actual=", outBuf[0]
  assert outBuf[0] == 8'i32

echo "All CVM bug reproducers verified!"
