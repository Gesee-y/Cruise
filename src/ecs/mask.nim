# ################################################################################################################################################## #
# ############################################################### ARCHETYPES MASK ################################################################## #
# ################################################################################################################################################## #

import std/[bitops, hashes]
import ./constants

{.feature: "staticContracts".}

type ArchetypeMask* = array[MAX_COMPONENT_LAYER, uint]

func `and`*(a,b:ArchetypeMask): ArchetypeMask =
  var res: ArchetypeMask = default(ArchetypeMask)

  for i in 0..<MAX_COMPONENT_LAYER:
    res[i] = (a[i] and b[i])

  res

func `or`*(a,b:ArchetypeMask): ArchetypeMask =
  var res: ArchetypeMask = default(ArchetypeMask)

  for i in 0..<MAX_COMPONENT_LAYER:
    res[i] = (a[i] or b[i])

  res

func `xor`*(a,b:ArchetypeMask): ArchetypeMask =
  var res: ArchetypeMask = default(ArchetypeMask)

  for i in 0..<MAX_COMPONENT_LAYER:
    res[i] = (a[i] xor b[i])

  res

func `not`*(a: ArchetypeMask): ArchetypeMask =
  var res: ArchetypeMask = default(ArchetypeMask)

  for i in 0..<MAX_COMPONENT_LAYER:
    res[i] = not a[i]

  res

func setBit*(a:var ArchetypeMask, i,j:int) {.requires: i >= 0 and i < MAX_COMPONENT_LAYER and j >= 0 and j < UINT_BITS.} =
  a[i] = a[i] or 1.uint shl j

func setBit*(a:var ArchetypeMask, i:int) {.requires: i >= 0 and i < MAX_COMPONENTS.} =
  let r = i shr BIT_DIVIDER
  let c = i and BIT_REMAINDER

  a.setBit(r, c)

func unSetBit*(a:var ArchetypeMask, i,j:int) {.requires: i >= 0 and i < MAX_COMPONENT_LAYER and j >= 0 and j < UINT_BITS.} =
  a[i] = a[i] and not (1.uint shl j)

func unSetBit*(a:var ArchetypeMask, i:int) {.requires: i >= 0 and i < MAX_COMPONENTS.} =
  let r = i shr BIT_DIVIDER
  let c = i and BIT_REMAINDER

  a.unSetBit(r, c)

template getBit*(a:var ArchetypeMask, i,j:int):uint {.requires: i >= 0 and i < MAX_COMPONENT_LAYER and j >= 0 and j < UINT_BITS.} =
  (a[i] shr j).uint and 1.uint

template getBit*(a:var ArchetypeMask, i:int):uint {.requires: i >= 0 and i < MAX_COMPONENTS.} =
  let r = i shr BIT_DIVIDER
  let c = i and BIT_REMAINDER

  a.getBit(r, c)

{.push inline.}

func maskOf*(ids: varargs[range[0..MAX_COMPONENTS-1]]): ArchetypeMask =
  var m: ArchetypeMask = default(ArchetypeMask)
  for id in ids:
    let layer = id shr BIT_DIVIDER
    let bit = id and BIT_REMAINDER
    m[layer] = m[layer] or (1.uint shl bit)
  return m

func isEmpty*(mask: ArchetypeMask): bool =
  for layer in mask:
    if layer != 0:
      return false
  return true

func `==`*(a, b: ArchetypeMask): bool =
  for i in 0..<MAX_COMPONENT_LAYER:
    if a[i] != b[i]:
      return false
  return true

func withComponentInPlace*(mask: var ArchetypeMask, comp: int) {.requires: comp >= 0 and comp < MAX_COMPONENTS.} =
  let layer = comp shr BIT_DIVIDER
  let bit = comp and BIT_REMAINDER
  mask[layer] = mask[layer] or (1'u shl bit)

func withComponent*(mask: ArchetypeMask, comp: int): ArchetypeMask {.requires: comp >= 0 and comp < MAX_COMPONENTS.} =
  result = mask
  let layer = comp shr BIT_DIVIDER
  let bit = comp and BIT_REMAINDER
  result[layer] = result[layer] or (1'u shl bit)

func withoutComponentInPlace*(mask: var ArchetypeMask, comp: int) {.requires: comp >= 0 and comp < MAX_COMPONENTS.} =
  let layer = comp shr BIT_DIVIDER
  let bit = comp and BIT_REMAINDER
  mask[layer] = mask[layer] and not (1'u shl bit)

func withoutComponent*(mask: ArchetypeMask, comp: int): ArchetypeMask {.requires: comp >= 0 and comp < MAX_COMPONENTS.} =
  result = mask
  let layer = comp shr BIT_DIVIDER
  let bit = comp and BIT_REMAINDER
  result[layer] = result[layer] and not (1'u shl bit)

func hasComponent*(mask: ArchetypeMask, comp: int): bool {.requires: comp >= 0 and comp < MAX_COMPONENTS.} =
  let layer = comp shr BIT_DIVIDER
  let bit = comp and BIT_REMAINDER
  return (mask[layer] and (1'u shl bit)) != 0

func componentCount*(mask: ArchetypeMask): int {.ensures: result >= 0 and result <= MAX_COMPONENTS.} =
  result = 0
  for layer in mask:
    result += popcount(layer.uint)

{.pop.}

func hash*(mask: ArchetypeMask): Hash =
  result = !$(hash(mask[0]))
  for i in 1..<mask.len:
    result = result !& hash(mask[i])

func getComponents*(mask: ArchetypeMask): seq[int] =
  let count = mask.componentCount()
  result = newSeqOfCap[int](count)

  for layer in 0..<MAX_COMPONENT_LAYER:
    var bits = mask[layer]
    if bits == 0: continue

    let baseId = layer shl 6  # * 64

    while bits != 0:
      let tz = trailingZeroBits(bits)
      result.add(baseId + tz)
      bits = bits and (bits - 1)

func matches*(arch, incl, excl: ArchetypeMask): bool {.inline.} =
  ## Aggressive, single-pass archetype matching.
  ## Checks if (arch and incl) == incl AND (arch and excl) == 0.
  for i in 0..<MAX_COMPONENT_LAYER:
    let a = arch[i]
    let in_m = incl[i]
    let ex_m = excl[i]
    if (a and in_m) != in_m: return false
    if (a and ex_m) != 0: return false
  return true
