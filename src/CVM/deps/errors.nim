import plugins

{.feature: "assumeSync".}
{.feature: "staticContracts".}

# ###################################################################################################### #
# ############################################# ERRORS HANDLING ######################################## #
# ###################################################################################################### #

type
  CError = object
    info: LineInfo
    msg: string

# Quick and simple error handling
# At the end of each pass we check for errors before going further
var errors: seq[CError] = @[]

proc reportError*(info: LineInfo, msg: string) =
  errors.add(CError(info: info, msg: msg))

proc hasErrors*(): bool =
  errors.len > 0

proc flushErrors*(n: var NifBuilder) =
  for e in errors:
    n.addTree errorTree(e.msg, e.info)

  errors.setLen(0)
