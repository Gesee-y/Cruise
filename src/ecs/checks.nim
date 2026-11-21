## Build-mode-aware checks shared by Cruise ECS modules.

import ./constants

template checkIsNil*(h: pointer, action: untyped) =
  when not IS_NIM3:
    if h == nil:
      action

when IS_NIM3:
  template checkWarn*(code: bool, msg: string) = discard
  template check*(code: bool, msg: string) = discard
  template checkCritical*(code: bool, msg: string) = discard
  template onDanger*(code: untyped) = code
else:
  template checkWarn*(code: bool, msg: string) =
    ## Emit a warning only in debug builds.
    when not defined(release) and not defined(danger):
      if not (code):
        debugEcho "[ECS WARN] " & msg

  template check*(code: bool, msg: string) =
    ## Check in debug/release builds; disabled by -d:danger.
    when not defined(danger):
      doAssert code, "[ECS ERROR] " & msg

  template checkCritical*(code: bool, msg: string) =
    ## Always-on guard for invariants whose failure is never recoverable.
    if unlikely(not (code)):
      raise newException(Defect, "[ECS CRITICAL] " & msg)

  template onDanger*(code: untyped) =
    ## Run code unless the build explicitly disables these checks.
    when not defined(danger):
      code
