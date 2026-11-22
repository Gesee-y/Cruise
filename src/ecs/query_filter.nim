## Standalone bitset-backed query filter used by fragments and query APIs.

import ./hibitset

type
  QueryFilter* = object
    dLayer*: HiBitSetType
    sLayer*: HiBitSetType

proc newQueryFilter*(size = 4096): QueryFilter =
  result = QueryFilter()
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

proc dGet*(qf: QueryFilter, id: int): bool = qf.dLayer.get(id)
proc dGet*(qf: QueryFilter, id: uint): bool = qf.dGet(id.int)
proc dSet*(qf: var QueryFilter, id: int) = qf.dLayer.set(id)
proc dSet*(qf: var QueryFilter, id: uint) = qf.dSet(id.int)
proc dUnset*(qf: var QueryFilter, id: int) = qf.dLayer.unset(id)
proc dUnset*(qf: var QueryFilter, id: uint) = qf.dUnset(id.int)
proc sGet*(qf: QueryFilter, id: int): bool = qf.sLayer.get(id)
proc sGet*(qf: QueryFilter, id: uint): bool = qf.sGet(id.int)
proc sSet*(qf: var QueryFilter, id: int) = qf.sLayer.set(id)
proc sSet*(qf: var QueryFilter, id: uint) = qf.sSet(id.int)
proc sUnset*(qf: var QueryFilter, id: int) = qf.sLayer.unset(id)
proc sUnset*(qf: var QueryFilter, id: uint) = qf.sUnset(id.int)
