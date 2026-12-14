import std/[os, syncio, assertions]

echo "[Test: backticked proc definition rejected]"
let rc = execShellCmd("nimony c tests/cvm/shaders/err_backtick_proc.nim")
assert rc != 0
echo "ok"
