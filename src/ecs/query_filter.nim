## Standalone bitset-backed query filter used by fragments and query APIs.

import ./hibitset

type
  QueryFilter* = ref object
    dLayer*: HiBitSetType
    sLayer*: HiBitSetType

proc newQueryFilter*(size = 4096): QueryFilter =
  new(result)
  when HiBitSetType is HiBitSet:
    result.dLayer = newHiBitSet(size)
    result.sLayer = newHiBitSet(size)
  else:
    result.dLayer = newSparseHiBitSet(size)
    result.sLayer = newSparseHiBitSet(size)

proc `and`*(a, b: var QueryFilter): QueryFilter =
  result = newQueryFilter()
  result.dLayer = a.dLayer and b.dLayer
  result.sLayer = a.sLayer and b.sLayer

proc `or`*(a, b: var QueryFilter): QueryFilter =
  result = newQueryFilter()
  result.dLayer = a.dLayer or b.dLayer
  result.sLayer = a.sLayer or b.sLayer

proc `xor`*(a, b: var QueryFilter): QueryFilter =
  result = newQueryFilter()
  result.dLayer = a.dLayer xor b.dLayer
  result.sLayer = a.sLayer xor b.sLayer

proc `not`*(a: var QueryFilter): QueryFilter =
  result = newQueryFilter()
  result.dLayer = not a.dLayer
  result.sLayer = not a.sLayer

proc dGet*(qf: QueryFilter, id: uint|int): bool = qf.dLayer.get(id.int)
proc dSet*(qf: var QueryFilter, id: uint|int) = qf.dLayer.set(id.int)
proc dUnset*(qf: var QueryFilter, id: uint|int) = qf.dLayer.unset(id.int)
proc sGet*(qf: QueryFilter, id: int|uint): bool = qf.sLayer.get(id.int)
proc sSet*(qf: var QueryFilter, id: int|uint) = qf.sLayer.set(id.int)
proc sUnset*(qf: var QueryFilter, id: int|uint) = qf.sLayer.unset(id.int)
