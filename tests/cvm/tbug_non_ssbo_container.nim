import std/[os, syncio, assertions]

echo "[Test: non-SSBO container rejected]"
let rc = execShellCmd("nimony c tests/cvm/shaders/err_non_ssbo_container.nim")
assert rc != 0
echo "ok"
