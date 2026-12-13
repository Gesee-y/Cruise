# tests/runner.nim
import std/[os, strutils, algorithm]

let rootDir = getCurrentDir()

var testFiles: seq[string] = @[]
for path in walkDirRec(rootDir):
  let (_, name, ext) = splitFile(path)
  # Match .nim files starting with "t" (e.g., t_ecs.nim, tbasic.nim)
  if ext == ".nim" and (name.startsWith("t") or name.startsWith("bug")):
    testFiles.add(path)

# Deterministic execution order across all OSes
testFiles.sort()
var failed: seq[string] = @[]

for file in testFiles:
  let cmd = "nimony c -r " & quoteShell(file)
  echo "\n==> ", cmd
  if execShellCmd(cmd) != 0:
    failed.add(file)

echo "\n========================================"
echo "Total: ", testFiles.len, " | Passed: ", testFiles.len - failed.len, " | Failed: ", failed.len

if failed.len > 0:
  echo "Failed tests:"
  for f in failed:
    echo "  - ", f
  quit(1)