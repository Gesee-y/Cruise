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

# Only test with a program is authorized, no manula bytecode hardcoding

echo "All CVM bug reproducers verified!"
