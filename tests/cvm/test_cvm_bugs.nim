import std/[syncio, assertions]
import ../../src/cvm/bytecode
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

# Bug 3: Vec3 + Vec3 lowers to scalar vocAddf (only lane 0 added), leaving y and z wrong.
block:
  let res = runFloat32Shader("tests/cvm/shaders/bug_vec_add.cbc")
  echo "[Bug 3: Vec3 + Vec3 scalar lowering] expected=(5.0, 7.0, 9.0) actual=(",
    res[0], ", ", res[1], ", ", res[2], ")"
  assert res[1] != 7.0'f32 or res[2] != 9.0'f32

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

# Bug 7: vocDot2 inside a called proc ignores registerBase for regB (and decodeWord corrupts regB == 0).
when false:
  block:
    let res = runFloat32Shader("tests/cvm/shaders/bug_dot_call.cbc")
    echo "[Bug 7: dot(Vec2, Vec2) inside proc call] expected=25.0 actual=", res[0]
    assert res[0] != 25.0'f32

echo "All CVM bug reproducers verified!"
