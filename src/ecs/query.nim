# ################################################################################################################################################## #
# ################################################################ QUERIES ######################################################################### #
# ################################################################################################################################################## #

import ./query_filter

type
  QueryOp = enum
    qInclude
    qExclude
    qModified
    qNotModified

  QueryComponent = object
    ## Represents a single component constraint within a query.
    ## It binds a Component ID to an operation (Include, Exclude, Modified, etc.).
    id: int
    op: QueryOp

  QueryExprKind* = enum
    qeLeaf, qeModified, qeNot, qeAnd, qeOr, qeXor

  QueryExpr* = ref object
    case kind*: QueryExprKind
    of qeLeaf, qeModified:
      compId*: ComponentId
    of qeNot:
      child*: QueryExpr
    of qeAnd, qeOr, qeXor:
      left*, right*: QueryExpr

  QuerySignature*[T: tuple] = object
    ## The compiled representation of a query.
    ## It translates a list of component constraints into efficient bitmasks
    ## that can be rapidly compared against archetype masks.
    ## It's agnostic to the iteration strategy
    components: seq[QueryComponent]
    includeMask: ArchetypeMask
    excludeMask: ArchetypeMask
    modified: seq[int]
    notModified: seq[int]
    filters:seq[QueryFilter]
    expr*: nil QueryExpr

  DenseQueryResult* = object
    ## A cached result object for Dense queries.
    ## Stores the partitions (memory blocks) that matched the query signature,
    ## allowing for efficient re-iteration without re-checking archetype masks.
    part*: seq[TablePartition]

  DenseIterator* = object
    ## Iterator for dense queries.
    r*:HSlice[int, int]
    case masked: bool
    of true: m:seq[BitBlock]
    else: discard

  sparseQueryResult* = object
    ## A cached result object for Sparse queries.
    ## Stores the calculated bitmasks representing the matching entities.
    rmask*: seq[uint]
    chunks*: seq[uint]

  SparseIterator* = object
    ## Iterator obtained from sparse queries.
    m:uint

# ################################################################################################################################################## #
# ################################################################## MASK ITERATOR ################################################################# #
# ################################################################################################################################################## #

iterator maskIter(it: uint): int =
  ## Low-level iterator to traverse set bits in an unsigned integer bitmask.
  ##
  ## This uses the "Brian Kernighan's algorithm" approach (`m & (m-1)`), which efficiently
  ## jumps to the next set bit.
  ##
  ## param: it: The bitmask (uint) to iterate over.
  ## return: The index (int) of each set bit found.

  var m = it
  while m != 0:
    yield trailingZeroBits(m)
    m = m and (m-1)

iterator maskIter(it: (HSlice[int,int],seq[uint])): int =
  var current = 0
  var i = 0
  let S = sizeof(uint)*8

  while i < it[1].len and current <= it[0].b:
    var m = it[1][i]

    while m != 0:
      current = i*S + trailingZeroBits(m)
      m = m and (m-1)
      if current > it[0].b: break
      yield current

    i += 1

proc count*(it: DenseIterator):int =
  var res = 0
  for i in it:
    res += 1

  return res

proc count*(it: SparseIterator):int =
  var res = 0
  for i in it:
    res += 1

  return res


iterator items*(it: DenseIterator): int =
  ## Iterate a `DenseIterator` obtained from a query
  ##
  ## It return the index of the matching entity in a given block.

  if it.masked:
    for i in (it.r, it.m).maskIter:
      yield i
  else:
    # Block slice end is within DEFAULT_BLK_SIZE (< high(int))
    {.assume: it.r.b < high(int).}
    for i in it.r.a..it.r.b:
      yield i

iterator items*(it: SparseIterator): int =
  ## Iterate a `SparseIterator` obtained from a sparse query.
  ##
  ## It return the index of the matching entities in a given block.

  for i in it.m.maskIter:
    yield i

# ################################################################################################################################################## #
# ################################################################## QUERY BUILDER ################################################################# #
# ################################################################################################################################################## #

func buildQuerySignature[T: tuple](world: ECSWorld, components: seq[QueryComponent]): QuerySignature[T] =
  ## Constructs a `QuerySignature` from a list of component constraints.
  ##
  ## This function calculates the aggregate `includeMask` and `excludeMask` from the
  ## individual `QueryComponent` objects.
  ## Note: Processing logic for qModified/qNotModified is not implemented here per request,
  ## only the ID is cached in the components sequence.
  ##
  ## param: world: The `ECSWorld` (used for context or future expansion).
  ## param: components: A sequence of `QueryComponent` objects defining the filter.
  ## return: A fully constructed `QuerySignature`.

  result = default(QuerySignature[T])
  result.components = components

  for comp in components:
    # Calculate which layer (word) in the mask array and which bit within that word.
    let layer = comp.id div (sizeof(uint) * 8)
    let bitPos = comp.id mod (sizeof(uint) * 8)

    if layer >= 0 and layer < MAX_COMPONENT_LAYER:
      case comp.op
      of qInclude:
        # Set the bit in the include mask.
        result.includeMask[layer] = result.includeMask[layer] or (1.uint shl bitPos)
      of qExclude:
        # Set the bit in the exclude mask.
        result.excludeMask[layer] = result.excludeMask[layer] or (1.uint shl bitPos)
      of qModified, qNotModified:
        if comp.op == qModified:
          result.modified.add(comp.id)
        else:
          result.notModified.add(comp.id)
        # For archetype matching, a Modified component implies the component must exist (Include).
        # However, we only cache the info here as requested.
        # If you need the entity to exist to be checked for modification:
        result.includeMask[layer] = result.includeMask[layer] or (1.uint shl bitPos)

template addFilter*[T: tuple](qs: var QuerySignature[T], qf:QueryFilter) =
  ## Adds a new filter to the query
  qs.filters.add(qf)

template clear*(qf: QueryFilter) =
  qf.dLayer.clear()
  qf.sLayer.clear()

func evalArchetype(e: QueryExpr, arch: ArchetypeMask): bool =
  case e.kind
  of qeLeaf, qeModified:
    let cid = e.compId
    # QueryExpr compId is a registered ComponentId (0..255)
    {.assume: cid >= 0 and cid <= 255.}
    arch.hasComponent(cid)
  of qeNot:
    if e.child.kind == qeModified:
      let cid = e.child.compId
      # QueryExpr compId is a registered ComponentId (0..255)
      {.assume: cid >= 0 and cid <= 255.}
      arch.hasComponent(cid)
    else:
      not evalArchetype(e.child, arch)
  of qeAnd:
    evalArchetype(e.left, arch) and evalArchetype(e.right, arch)
  of qeOr:
    evalArchetype(e.left, arch) or evalArchetype(e.right, arch)
  of qeXor:
    evalArchetype(e.left, arch) != evalArchetype(e.right, arch)

func matchesArchetype[T: tuple](sig: QuerySignature[T], arch: ArchetypeMask): bool {.inline.} =
  let expr = sig.expr
  if expr == nil:
    arch.matches(sig.includeMask, sig.excludeMask)
  else:
    evalArchetype(expr, arch)

# ################################################################################################################################################## #
# ################################################################## DENSE QUERIES ################################################################# #
# ################################################################################################################################################## #

iterator denseQuery*[T: tuple](world: ECSWorld, sig: QuerySignature[T]): (int, DenseIterator) =
  ## Iterate through all partitions that match the query signature
  ## Returns block index and range for each matching zone

  {.cast(noSideEffect).}:
    let mlen = sig.modified.len
    let nmlen = sig.notModified.len
    let maskCount = ((DEFAULT_BLK_SIZE-1) shr L0_SHIFT) + 1
    var res = newSeq[BitBlock](maskCount)

    var matchedArchs: seq[ArchetypeId] = @[]
    if sig.expr == nil:
      let key: QueryKey = (sig.includeMask, sig.excludeMask)
      if not world.queryCache.hasKey(key):
        world.queryCache[key] = QueryCacheEntry(version: 0)

      try:
        var cacheEntry = addr world.queryCache[key]

        if cacheEntry.version < world.archGraph.version:
          for archNode in world.archGraph.archetypes:
            let i = archNode.id
            if matchesArchetype(sig, archNode.mask) and not (i in cacheEntry.archs):
              cacheEntry.archs.add(i)
          cacheEntry.version = world.archGraph.version

        matchedArchs = cacheEntry.archs
      except: discard
    else:
      for archNode in world.archGraph.archetypes:
        if matchesArchetype(sig, archNode.mask):
          matchedArchs.add(archNode.id)

    let nodes = world.archGraph.nodes
    let entries = world.registry.entries
    for archId in matchedArchs:
      # matchedArchs only collects IDs from world.archGraph.archetypes
      let archIdx = archId.int
      {.assume: archIdx >= 0 and archIdx < nodes.len.}
      let part = nodes[archIdx].partition
      if part != nil:
        let zones = part.zones
        for zi in 0 ..< zones.len:
          let zone = zones[zi]
          let blkIdx = zone.block_idx
          # Allocated block_idx is always non-negative
          {.assume: blkIdx >= 0.}
          block inner:
            var masked = false

            # Reset mask to all-1s for each zone
            for k in 0..<maskCount:
              # res was allocated with newSeq[BitBlock](maskCount)
              {.assume: k >= 0 and k < res.len.}
              res[k] = 0'u - 1

            let modIds = sig.modified
            let notModIds = sig.notModified
            for i in 0..<max(mlen, nmlen):
              masked = true
              if i < mlen:
                # i < mlen == modIds.len and modIds only stores registered component IDs
                {.assume: i >= 0 and i < modIds.len.}
                let cid = modIds[i]
                {.assume: cid >= 0 and cid < entries.len.}
                let entry = entries[cid]
                let incl = entry.raw.getChangeMask().dLayer
                if incl.getL1(blkIdx) == 0: break inner
                for j in 0..<maskCount:
                  # res was allocated with newSeq[BitBlock](maskCount) and blkIdx >= 0
                  {.assume: j >= 0 and j < res.len.}
                  let l0Idx = blkIdx*sizeof(uint)*8 + j
                  {.assume: l0Idx >= 0.}
                  res[j] = res[j] and incl.getL0(l0Idx)

              if i < nmlen:
                # i < nmlen == notModIds.len and notModIds only stores registered component IDs
                {.assume: i >= 0 and i < notModIds.len.}
                let cid = notModIds[i]
                {.assume: cid >= 0 and cid < entries.len.}
                let entry = entries[cid]
                let excl = entry.raw.getChangeMask().dLayer
                if not excl.getL1(blkIdx) == 0: break inner
                for j in 0..<maskCount:
                  # res was allocated with newSeq[BitBlock](maskCount) and blkIdx >= 0
                  {.assume: j >= 0 and j < res.len.}
                  let l0Idx = blkIdx*sizeof(uint)*8 + j
                  {.assume: l0Idx >= 0.}
                  res[j] = res[j] and not excl.getL0(l0Idx)

            for qf in sig.filters:
              masked = true
              if qf.dLayer.getL1(blkIdx) == 0: break inner
              for i in 0..<maskCount:
                # res was allocated with newSeq[BitBlock](maskCount) and blkIdx >= 0
                {.assume: i >= 0 and i < res.len.}
                let l0Idx = blkIdx*sizeof(uint)*8 + i
                {.assume: l0Idx >= 0.}
                res[i] = res[i] and qf.dLayer.getL0(l0Idx)

            if masked:
              yield (blkIdx, DenseIterator(masked:true, r:zone.r.s..<zone.r.e, m: res))
            else:
              yield (blkIdx, DenseIterator(masked:false, r:zone.r.s..<zone.r.e))


proc denseQueryCache*[T: tuple](world: ECSWorld, sig: QuerySignature[T]): DenseQueryResult =
  ## Computes and caches the result of a Dense query.
  ##
  ## Useful if you need to iterate over the results multiple times, as it avoids
  ## re-scanning the archetype graph on subsequent iterations.
  ##
  ## param: world: The `ECSWorld` to query.
  ## param: sig: The `QuerySignature` defining the filter.
  ## return: A `DenseQueryResult` containing the matching partitions.

  let key: QueryKey = (sig.includeMask, sig.excludeMask)
  if not world.queryCache.hasKey(key):
    world.queryCache[key] = QueryCacheEntry(version: 0)

  template cacheEntry: untyped = world.queryCache[key]

  if cacheEntry.version < world.archGraph.version:
    for archNode in world.archGraph.archetypes:
      let i = archNode.id
      if matchesArchetype(sig, archNode.mask) and not (i in cacheEntry.archs):
        cacheEntry.archs.add(i)
    cacheEntry.version = world.archGraph.nodes.len

  for id in cacheEntry.archs:
    if world.archGraph.nodes[id.int].partition != nil:
      result.part.add(world.archGraph.nodes[id.int].partition)

iterator items*(qr:DenseQueryResult):(int, HSlice[int, int]) =
  ## Iterator for the cached `DenseQueryResult`.
  ##
  ## param: qr: The `DenseQueryResult` to iterate over.
  ## yield: A tuple containing:
  ##         - `int`: The Block Index.
  ##         - `HSlice[int, int]`: The range of entity indices.

  for pi in 0 ..< qr.part.len:
    let partition = qr.part[pi]
    let zones = partition.zones
    for zi in 0 ..< zones.len:
      let zone = zones[zi]
      yield (zone.block_idx, zone.r.s..<zone.r.e)

proc denseQueryCount*[T: tuple](world: ECSWorld, sig: QuerySignature[T]): int =
  ## Count total entities matching the dense query
  result = 0

  for bid, r in world.denseQuery(sig):
    result += r.count

template fastExecute*[T: tuple](world: ECSWorld, sig: QuerySignature[T], bid, startIdx, endIdx, body: untyped) =
  ## Template for raw, SIMD-friendly SoA iteration.
  ## Exposes `bid` (block index), `startIdx`, and `endIdx`.
  ## Use this to iterate directly over native arrays like:
  ## `let pos = world.get(Position); pos.blocks[bid].data.x[i] = ...`
  for bid, dIt in world.denseQuery(sig):
    if not dIt.masked:
      let startIdx = dIt.r.a
      let endIdx = dIt.r.b + 1
      body
    else:
      # Slow path for masked queries
      for i in dIt:
        let startIdx = i
        let endIdx = i + 1
        body

# ################################################################################################################################################## #
# ################################################################## SPARSE QUERIES ################################################################ #
# ################################################################################################################################################## #

proc evalSparseMask(world: ECSWorld, e: QueryExpr): HiBitSet =
  let entries = world.registry.entries
  case e.kind
  of qeLeaf:
    let cid = e.compId
    if cid >= 0 and cid < entries.len:
      result = entries[cid].raw.getSparseMask()[]
    else:
      result = newHiBitSet()
  of qeModified:
    let cid = e.compId
    if cid >= 0 and cid < entries.len:
      let raw = entries[cid].raw
      result = raw.getSparseMask()[]
      var sLayer = raw.getChangeMask().sLayer
      result.andi sLayer
    else:
      result = newHiBitSet()
  of qeAnd:
    let left = e.left
    let right = e.right
    if right.kind == qeNot:
      let child = right.child
      result = evalSparseMask(world, left)
      var r = evalSparseMask(world, child)
      result.andNoti(r)
    elif left.kind == qeNot:
      let child = left.child
      result = evalSparseMask(world, right)
      var l = evalSparseMask(world, child)
      result.andNoti(l)
    else:
      result = evalSparseMask(world, left)
      var r = evalSparseMask(world, right)
      result.andi(r)
  of qeOr:
    let right = e.right
    result = evalSparseMask(world, e.left)
    var r = evalSparseMask(world, right)
    result.ori(r)
  of qeXor:
    let right = e.right
    var l = evalSparseMask(world, e.left)
    var r = evalSparseMask(world, right)
    result = l xor r
  of qeNot:
    if e.child.kind == qeModified:
      let cid = e.child.compId
      if cid >= 0 and cid < entries.len:
        let raw = entries[cid].raw
        result = raw.getSparseMask()[]
        var sLayer = raw.getChangeMask().sLayer
        result.andNoti(sLayer)
      else:
        result = newHiBitSet()
    else:
      result = newHiBitSet()

iterator sparseQuery*[T: tuple](world: ECSWorld, sig: QuerySignature[T]): (int, SparseIterator) =
  ## Iterate through sparse entities matching the query
  ## Returns chunk index and mask iterator for each matching chunk
  {.cast(noSideEffect).}:
    let expr = sig.expr
    if expr != nil:
      var res = evalSparseMask(world, expr)
      for qf in sig.filters:
        var qfLayer = qf.sLayer
        res.andi qfLayer
      for chunkIdx in res.blkIter:
        yield (chunkIdx, SparseIterator(m: res.getL0(chunkIdx)))
    else:
      var includeIds: seq[int] = @[]
      var excludeIds: seq[int] = @[]

      for comp in sig.components:
        case comp.op
        of qInclude, qModified, qNotModified: includeIds.add(comp.id)
        of qExclude: excludeIds.add(comp.id)

      if includeIds.len > 0:
        # Iterate through chunks with entities; includeIds/excludeIds/modified/notModified hold registered IDs
        let entries = world.registry.entries
        let firstId = includeIds[0]
        {.assume: firstId >= 0 and firstId < entries.len.}
        let entry = entries[firstId]
        var res = entry.raw.getSparseMask()[]

        for idx in 1 ..< includeIds.len:
          let compId = includeIds[idx]
          {.assume: compId >= 0 and compId < entries.len.}
          let entry = entries[compId]
          res.andi entry.raw.getSparseMask()[]

        for compId in excludeIds:
          {.assume: compId >= 0 and compId < entries.len.}
          let entry = entries[compId]
          res.andNoti(entry.raw.getSparseMask()[])

        for compId in sig.modified:
          {.assume: compId >= 0 and compId < entries.len.}
          let entry = entries[compId]
          var sLayer = entry.raw.getChangeMask().sLayer
          res.andi sLayer

        for compId in sig.notModified:
          {.assume: compId >= 0 and compId < entries.len.}
          let entry = entries[compId]
          var sLayer = entry.raw.getChangeMask().sLayer
          res.andNoti(sLayer)

        for qf in sig.filters:
          var qfLayer = qf.sLayer
          res.andi qfLayer

        for chunkIdx in res.blkIter:
          yield (chunkIdx, SparseIterator(m:res.getL0(chunkIdx)))

iterator items*(sr:sparseQueryResult):(int, uint) =
  ## Iterator for the cached `sparseQueryResult`.
  ##
  ## param: sr: The `sparseQueryResult` to iterate over.
  ## yield: A tuple containing:
  ##         - `int`: The Chunk Index.
  ##         - `uint`: The bitmask of valid entities within the chunk.

  var c = 0
  let S = sizeof(uint)*8
  for i in 0..<sr.rmask.len:
    var m = sr.rmask[i]

    while m != 0:
      let chunkIdx = i*S + trailingZeroBits(m)
      # `sr.chunks` has one entry per set bit in `sr.rmask`
      {.assume: c >= 0 and c < sr.chunks.len.}
      var chunkMask = sr.chunks[c]
      m = m and (m-1)

      yield (chunkIdx, chunkMask)
      c += 1

proc sparseQueryCount*[T: tuple](world: ECSWorld, sig: QuerySignature[T]): int =
  ## Count total entities matching the sparse query
  result = 0

  for _,mask in sparseQuery(world, sig):
    for _ in mask:
      result += 1

# ################################################################################################################################################## #
# ################################################################## QUERY SYNTAX ################################################################## #
# ################################################################################################################################################## #

# Helper procs for building queries

proc includeComp*(componentId: int): QueryComponent =
  ## Creates a `QueryComponent` that requires a specific component.
  QueryComponent(id: componentId, op: qInclude)

proc excludeComp*(componentId: int): QueryComponent =
  ## Creates a `QueryComponent` that forbids a specific component.
  QueryComponent(id: componentId, op: qExclude)

proc modifiedComp*(componentId: int): QueryComponent =
  ## Creates a `QueryComponent` that requires a component to be modified.
  QueryComponent(id: componentId, op: qModified)

proc notModifiedComp*(componentId: int): QueryComponent =
  ## Creates a `QueryComponent` that requires a component to be not modified.
  QueryComponent(id: componentId, op: qNotModified)

func hasBranchingOp(e: QueryExpr): bool =
  case e.kind
  of qeOr, qeXor: true
  of qeNot: hasBranchingOp(e.child)
  of qeAnd: hasBranchingOp(e.left) or hasBranchingOp(e.right)
  of qeLeaf, qeModified: false

func flattenSimpleExpr(e: QueryExpr, comps: var seq[QueryComponent]) =
  {.cast(noSideEffect).}:
    case e.kind
    of qeLeaf:
      comps.add(includeComp(e.compId))
    of qeModified:
      comps.add(modifiedComp(e.compId))
    of qeNot:
      if e.child.kind == qeLeaf:
        comps.add(excludeComp(e.child.compId))
      elif e.child.kind == qeModified:
        comps.add(notModifiedComp(e.child.compId))
    of qeAnd:
      flattenSimpleExpr(e.left, comps)
      flattenSimpleExpr(e.right, comps)
    of qeOr, qeXor:
      discard

func buildQuerySignature*(world: ECSWorld, expr: QueryExpr): QuerySignature[tuple[]] =
  result = default(QuerySignature[tuple[]])
  if not hasBranchingOp(expr):
    var comps: seq[QueryComponent] = @[]
    flattenSimpleExpr(expr, comps)
    result = buildQuerySignature[tuple[]](world, comps)
  else:
    result.expr = expr

proc queryExpr*(id: int): QueryExpr =
  QueryExpr(kind: qeLeaf, compId: id)

proc query*(world: ECSWorld, expr: QueryExpr): QuerySignature[tuple[]] =
  buildQuerySignature(world, expr)

proc query*(world: ECSWorld, compId: int): QuerySignature[tuple[]] =
  buildQuerySignature(world, queryExpr(compId))

# ################################################################################################################################### #
# ###################################################### Query and Entity ########################################################### #
# ################################################################################################################################### #

proc get*(qf: QueryFilter, d: DenseHandle): bool =
  ## Dense handle membership check
  qf.dGet(d.obj.id.toDenseIdx.int)

proc get*(qf: QueryFilter, s: SparseHandle): bool =
  ## Sparse handle membership check
  qf.sGet(s.id.toSparseIdx.int)

proc set*(qf: var QueryFilter, d: DenseHandle) =
  ## Insert dense handle into query filter
  qf.dSet(d.obj.id.toDenseIdx.int)

proc set*(qf: var QueryFilter, s: SparseHandle) =
  ## Insert sparse handle into query filter
  qf.sSet(s.id.toSparseIdx.int)

proc unset*(qf: var QueryFilter, d: DenseHandle) =
  ## Remove dense handle from query filter
  qf.dUnset(d.obj.id.toDenseIdx.int)

proc unset*(qf: var QueryFilter, s: SparseHandle) =
  ## Remove sparse handle into query filter
  qf.sUnset(s.id.toSparseIdx.int)

# ################################################################################################################################### #
# ###################################################### Typed QueryExpr API ######################################################## #
# ################################################################################################################################### #

proc modified*(id: ComponentId): QueryExpr =
  QueryExpr(kind: qeModified, compId: id)

proc `not`*(a: QueryExpr): QueryExpr =
  QueryExpr(kind: qeNot, child: a)

proc `and`*(a, b: QueryExpr): QueryExpr =
  QueryExpr(kind: qeAnd, left: a, right: b)

proc `and`*(a: QueryExpr, b: ComponentId): QueryExpr =
  a and queryExpr(b)

proc `and`*(a: ComponentId, b: QueryExpr): QueryExpr =
  queryExpr(a) and b

proc `or`*(a, b: QueryExpr): QueryExpr =
  QueryExpr(kind: qeOr, left: a, right: b)

proc `or`*(a: QueryExpr, b: ComponentId): QueryExpr =
  a or queryExpr(b)

proc `or`*(a: ComponentId, b: QueryExpr): QueryExpr =
  queryExpr(a) or b

proc `xor`*(a, b: QueryExpr): QueryExpr =
  QueryExpr(kind: qeXor, left: a, right: b)

proc `xor`*(a: QueryExpr, b: ComponentId): QueryExpr =
  a xor queryExpr(b)

proc `xor`*(a: ComponentId, b: QueryExpr): QueryExpr =
  queryExpr(a) xor b

iterator denseQuery*(world: ECSWorld, expr: QueryExpr): (int, DenseIterator) =
  let sig = world.buildQuerySignature(expr)
  for bid, it in world.denseQuery(sig):
    yield (bid, it)

iterator sparseQuery*(world: ECSWorld, expr: QueryExpr): (int, SparseIterator) =
  let sig = world.buildQuerySignature(expr)
  for cid, it in world.sparseQuery(sig):
    yield (cid, it)

proc denseQueryCount*(world: ECSWorld, expr: QueryExpr): int =
  world.denseQueryCount(world.buildQuerySignature(expr))

proc sparseQueryCount*(world: ECSWorld, expr: QueryExpr): int =
  world.sparseQueryCount(world.buildQuerySignature(expr))
