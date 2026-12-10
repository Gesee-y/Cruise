import vm_runner
import std/[syncio, assertions]

let res = runInt32Shader("shaders/bug_for_int32_counter.cbc")
echo "[Bug: int32 for-loop counter] expected=(257, 256), actual=(",
  res[0], ", ", res[1], ")"
assert res[0] == 44'i32 and res[1] == 43'i32
