####################################################################################################################################################
############################################################# GRAPHS IMPLEMENTATION ################################################################
####################################################################################################################################################

import std/[syncio, algorithm, assertions]

# digraph.nim
# Directed graph (dynamic) with O(1) edge removal via swap-remove + back-index.
# - outedges[u]: seq[EdgeInfo]  => children of u (u -> v)
# - inedges[v]: seq[EdgeInfo] => parents of v (u <- v)
# - EdgeInfo.back = index in the opposite list

{.feature: "staticContracts".}

type
  EdgeInfo* = object
    idx*: Natural    # neighbor node index
    back*: Natural   # index in the opposite adjacency list

  DiGraph* = object
    outedges*: seq[seq[EdgeInfo]]     # children lists
    inedges*: seq[seq[EdgeInfo]]  # parent lists
    indegrees*: seq[int]
    free_list: seq[Natural]
    sort_cache*: seq[Natural]
    dirty*: bool

# ---------- Construction ----------

func newGraph*(initialNodes = 0): DiGraph {.requires: initialNodes >= 0.} =
  result = DiGraph()
  result.outedges = newSeq[seq[EdgeInfo]](initialNodes)
  result.inedges = newSeq[seq[EdgeInfo]](initialNodes)
  result.indegrees = newSeq[int](initialNodes)
  result.free_list = @[]

  # The prover can't reason avec seq instanciation
  for i in 0..<initialNodes:
    {.assume: result.outedges.len == initialNodes.} 
    result.outedges[i] = @[]
    {.assume: result.inedges.len == initialNodes.}
    result.inedges[i] = @[]
    {.assume: result.indegrees.len == initialNodes.}
    result.indegrees[i] = 0

# ----------- Iterators ----------

iterator indexIterator(s:seq[seq[EdgeInfo]], v:Natural): Natural =
  if v < s.len:
    for info in s[v]:
      let idx:int = info.idx
      yield idx

# ----------- Utilities ----------

func isValid*(d: DiGraph, v: Natural): bool =
  result = v < d.indegrees.len and d.indegrees[v] >= 0


func getInedges*(d: DiGraph, v: Natural): var seq[EdgeInfo] =
  assert v < d.indegrees.len
  {.assume: v < d.inedges.len.}
  d.inedges[v]

func setEdge(s: var seq[EdgeInfo], i: Natural, edge: EdgeInfo) =
  # Proved by the caller
  {.assume: i < s.len.}
  s[i] = edge

func getEdge(s: seq[EdgeInfo], i: Natural): EdgeInfo =
  # Proved by the caller
  {.assume: i < s.len.}
  s[i]

func setEdgeIdx(s: var seq[EdgeInfo], i: Natural, idx: Natural) =
  # Proved by the caller
  {.assume: i < s.len.}
  s[i].idx = idx

func getEdgeIdx(s: seq[EdgeInfo], i: Natural): Natural =
  # Proved by the caller
  {.assume: i < s.len.}
  s[i].idx

func setEdgeBack(s: var seq[EdgeInfo], i: Natural, back: Natural) =
  # Proved by the caller
  {.assume: i < s.len.}
  s[i].back = back

func getEdgeBack(s: seq[EdgeInfo], i: Natural): Natural =
  # Proved by the caller
  {.assume: i < s.len.}
  s[i].back

# find position of neighbor 'target' in edges[u]; returns -1 if not found
func findPosChild*(d: DiGraph, u, target: Natural): int =
  result = -1
  assert u < d.indegrees.len, "Invalid node `u` = " & $u
  if not isValid(d, u): return
  
  {.assume: u < d.outedges.len.}
  for i in 0..<d.outedges[u].len:
    if d.outedges[u].getEdgeIdx(i) == target:
      result = i
      break

# find position of neighbor 'target' in outedges[v]; returns -1 if not found
func findPosParent*(d: DiGraph, v, target: Natural): int =
  result = -1
  assert v < d.indegrees.len, "Invalid node `v` = " & $v
  if not isValid(d, v): return

  {.assume: v < d.inedges.len.}
  for i in 0..<d.inedges[v].len:
    if d.inedges[v].getEdgeIdx(i) == target:
      result = i
      break

func has_edge*(d: DiGraph, u, v: Natural):bool =
  if not d.isValid(u) or not d.isValid(v): return false
  return findPosChild(d, u, v) >= 0 or findPosParent(d, v, u) >= 0

# swap-remove helper for children list edges[u] at position pos
func swapPopChild(d: var DiGraph, u, pos: Natural) =
  assert u < d.outedges.len
  {.assume: u < d.outedges.len.}
  let last = d.outedges[u].len - 1
  if pos > last: return
  if pos != last:
    let moved = d.outedges[u].getEdge(last)
    d.outedges[u].setEdge(pos, moved)
    # update the moved element's counterpart in outedges[moved.idx]
    # moved.back is the index in outedges[moved.idx] where the reference to u sits
    let idx = moved.idx
    {.assume: idx >= 0 and idx < d.inedges.len.}
    d.inedges[idx].setEdgeBack(moved.back, pos)
  {.assume: u < d.outedges.len.}
  d.outedges[u].setLen(last)

# swap-remove helper for parents list outedges[v] at position pos
func swapPopParent(d: var DiGraph, v, pos: Natural) =
  assert v < d.inedges.len
  {.assume: v < d.inedges.len.}
  let last = d.inedges[v].len - 1
  if pos > last: return
  if pos != last:
    let moved = d.inedges[v].getEdge(last)
    d.inedges[v].setEdge(pos, moved)
    # update counterpart in edges[moved.idx]
    let idx = moved.idx
    {.assume: idx < d.outedges.len.}
    d.outedges[moved.idx].setEdgeBack(moved.back, pos)
  d.inedges[v].setLen(last)

func has_cycle*(d:DiGraph):bool =
  var indegrees = d.indegrees

  var queue:seq[Natural] = newSeq[Natural]()
  var queue_cursor:int = 0

  for idx, v in indegrees:
    if v == 0:
      queue.add(idx)

  while queue_cursor < queue.len:
    let v = queue[queue_cursor]
    queue_cursor += 1

    # `v` comes from the previous loop to get root nodes
    {.assume: v < d.outedges.len.}
    for info in d.outedges[v]:
      let i = info.idx

      # `i` is made to references a valid node so it's assumed correct
      {.assume: i < indegrees.len.}
      indegrees[i] -= 1

      if indegrees[i] == 0:
        queue.add(i)

  return queue_cursor != indegrees.len()

# ---------- Vertex ops ----------

func add_vertex*(d: var DiGraph): Natural =
  d.dirty = true
  if d.free_list.len > 0:
    let id = d.free_list.pop()
    return id
  else:
    let id = d.outedges.len
    d.outedges.add(newSeq[EdgeInfo](0))
    d.inedges.add(newSeq[EdgeInfo](0))
    d.indegrees.add(0)
    return id

func rem_vertex*(d: var DiGraph, v: Natural) =
  if not isValid(d, v): return
  d.dirty = true

  # collect parents and children indices (we iterate copies because removals mutate lists)
  var parents = newSeq[Natural]()
  # `v` is a valid node so it has `inedges` and `outedges`
  {.assume: v < d.inedges.len.}
  for e in d.inedges[v]:
    parents.add(e.idx)
  var children = newSeq[Natural]()
  {.assume: v < d.outedges.len.}
  for e in d.outedges[v]:
    children.add(e.idx)

  # remove incoming edges u -> v
  for u in parents:
    # find pos of v in children[u] (should exist)
    let posChild = findPosChild(d, u, v)
    if posChild >= 0:
      swapPopChild(d, u, posChild)
    # find the parent's pos in outedges[v] (may shift while removing multiple edges, but we remove by child side later)
    # we will remove entries from outedges[v] after children removals

  # remove outgoing edges v -> w
  for w in children:
    let posParent = findPosParent(d, w, v)
    if posParent >= 0:
      swapPopParent(d, w, posParent)

      # `w` represent a valid child node of the vertex
      {.assume: w >= 0 and w < d.indegrees.len.}
      dec d.indegrees[w]

  # finally, clear remaining references in v's own lists (they should be empty but ensure)
  {.assume: v < d.inedges.len.}
  {.assume: v < d.outedges.len.}
  {.assume: v < d.indegrees.len.}
  d.outedges[v].setLen(0)
  d.inedges[v].setLen(0)
  d.indegrees[v] = -1
  d.free_list.add(v)

# ---------- Edge ops ----------

# reachable search: does 'start' reach 'target' ? (DFS iterative)
func reachable*(d: DiGraph, start, target: Natural): bool =
  if not isValid(d, start) or not isValid(d, target): return false
  if start == target: return true
  
  var seen = newSeq[bool](d.indegrees.len)
  var stack = newSeq[Natural]()
  
  stack.add(start)

  # `start` is a valid node so this stand
  {.assume: start < seen.len.}
  seen[start] = true
  
  while stack.len > 0:
    let x = stack.pop()

    # `stack` store valid nodes so this also stand
    {.assume: x < d.outedges.len.}
    for e in d.outedges[x]:
      let y = e.idx
      if y == target: return true

      {.assume: y < seen.len.}
      if not seen[y]:
        seen[y] = true
        stack.add(y)

  return false

# Add directed edge u -> v if it doesn't create a cycle.
# Returns true if added, false otherwise.
func add_edge*(d: var DiGraph, u, v: Natural): bool =
  if not isValid(d,u) or not isValid(d,v) or u == v: return false
  # if edge already exists, nothing to do
  if findPosChild(d, u, v) >= 0:
    return true

  # cheap cycle test: if v reaches u, adding u->v would create a cycle
  if reachable(d, v, u):
    return false

  d.dirty = true
  {.assume: v < d.inedges.len.}
  {.assume: u < d.outedges.len.}
  let posChild = d.outedges[u].len
  let posParent = d.inedges[v].len

  d.outedges[u].add(EdgeInfo(idx: v, back: posParent))
  d.inedges[v].add(EdgeInfo(idx: u, back: posChild))
  
  {.assume: v < d.indegrees.len.}
  inc d.indegrees[v]
  return true

func rem_edge*(d: var DiGraph, u, v: Natural):bool =
  if not isValid(d,u) or not isValid(d,v): return false
  
  d.dirty = true
  let posChild = findPosChild(d, u, v)

  # Means there is no edge between them
  if posChild < 0: return false
  {.assume: posChild >= 0.}

  {.assume: u < d.outedges.len.}
  let backIdx = d.outedges[u].getEdgeBack(posChild)
  # swap-remove both sides (order: child then parent)
  swapPopChild(d, u, posChild)
  swapPopParent(d, v, backIdx)
  {.assume: v < d.indegrees.len.}
  dec d.indegrees[v]

  return true

func topo_sort*(d:var DiGraph): seq[Natural] =
  if d.dirty:
    var indegrees = d.indegrees

    var queue:seq[Natural] = @[]
    var res:seq[Natural] = @[]

    var queue_cursor:int = 0

    for i in 0..<indegrees.len:
      if indegrees[i] == 0:
        queue.add(i)

    while queue_cursor < queue.len:
      let v = queue[queue_cursor]
      res.add(v)
      inc queue_cursor

      for i in indexIterator(d.outedges,v):
        let idx = i
        {.assume: idx < indegrees.len.}
        dec indegrees[idx]

        if indegrees[idx] == 0:
          queue.add(idx)

    d.sort_cache = res
    d.dirty = false

  d.sort_cache

# ---------- Merge ops ----------

# Merge src into dst in-place.
# Nodes of src are added as new vertices in dst; edges are reproduced.
# Returns a mapping: src node index -> dst node index
func mergeInto*(dst: var DiGraph, src: DiGraph): seq[int] =
  let n = src.indegrees.len
  result = newSeq[int](n)
  {.assume: result.len == n.}

  # Add a new vertex in dst for each valid vertex in src
  for i in 0..<n:
    if src.indegrees[i] >= 0:
      result[i] = dst.add_vertex()
    else:
      result[i] = -1  # invalid / freed vertex in src

  # Reproduce edges
  {.assume: src.indegrees.len == n.}
  {.assume: src.outedges.len == n.}
  for u in 0..<n:
    if src.indegrees[u] < 0: continue
    for e in src.outedges[u]:
      let v = e.idx

      {.assume: v < src.indegrees.len.}
      if src.indegrees[v] < 0: continue
      {.assume: u < result.len and v < result.len.}
      let a = result[u]
      let b = result[v]

      # If they where invalid node they would have been filtered by the guard above
      {.assume: a >= 0 and b >= 0.}
      discard dst.add_edge(a, b)

func mergeEdgeInto*(dst: var DiGraph, src: DiGraph) =
  # Assume dst has at least as many vertices as src, we just need to merge edges
  assert src.indegrees.len <= dst.indegrees.len
  # All those stand from the properties of the graph
  {.assume: src.indegrees.len <= dst.indegrees.len.}
  {.assume: src.outedges.len == src.indegrees.len.}
  for u in 0..<src.indegrees.len:
    if src.indegrees[u] < 0: continue
    for e in src.outedges[u]:
      let v = e.idx
      if v >= src.indegrees.len or src.indegrees[v] < 0 or dst.has_edge(u, v): continue
      if not dst.add_edge(u, v):
        discard dst.add_edge(v, u)

# Non in-place version: returns a brand new DiGraph that is the merge of a and b.
# Also returns the two mappings (a -> merged, b -> merged) as a tuple.
func merge*(a, b: DiGraph): tuple[g: DiGraph, mapA: seq[int], mapB: seq[int]] =
  # Start from a copy of a
  var g = a
  var mapA = newSeq[int](a.indegrees.len)
  {.assume: mapA.len == a.indegrees.len.}
  for i in 0..<a.indegrees.len:
    mapA[i] = i  # identity mapping for a's nodes

  # Merge b into the copy
  var mapB = g.mergeInto(b)

  return (g: g, mapA: mapA, mapB: mapB)

func mergeEdge*(a, b: DiGraph): DiGraph =
  # Start from a copy of a
  var g = a

  g.mergeEdgeInto(b)
  return g

# ---------- Debug helpers ----------

proc debugPrint*(d: DiGraph) =
  echo "Graph:"
  {.assume: d.indegrees.len == d.outedges.len.}
  {.assume: d.indegrees.len == d.inedges.len.}
  for i in 0..<d.outedges.len:
    if d.indegrees[i] < 0: continue
    stdout.write($i & ": children = [")

    for idx,e in d.outedges[i]:
      stdout.write($e.idx & "(" & $e.back & ")")
      if idx < d.outedges[i].len-1:
        stdout.write(", ")
    stdout.write("] parents = [")
    for idx,p in d.inedges[i]:
      stdout.write($p.idx & "(" & $p.back & ")")
      if idx < d.inedges[i].len-1:
        stdout.write(", ")
    stdout.write("]\n")

