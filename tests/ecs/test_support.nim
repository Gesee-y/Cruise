when defined(nimony):
  import std/[assertions, syncio]

  template suite*(name: string, body: untyped) =
    block:
      echo "[Suite] ", name
      body

  template test*(name: string, body: untyped) =
    block:
      echo "  [Test] ", name
      body

  template check*(condition: bool) =
    assert condition, "check failed"

  template expect*(exceptionType: typedesc, body: untyped) =
    var caught = false
    try:
      body
    except:
      caught = true
    assert caught, "expected exception"
else:
  import std/unittest
  export unittest
