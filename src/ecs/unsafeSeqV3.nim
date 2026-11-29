## unsafeSeq - Type-erased unsafe access to Nim's built-in seq internals.
##
## Nim's seq[T] (NimSeqV2[T]) layout in memory:
##
##   seq variable  (on stack / in struct):
##     [0]              len : int
##     [sizeof(int)]    p   : pointer  →  heap payload
##
##   heap payload  (NimSeqPayload[T]):
##     [0]              cap  : int
##     [sizeof(int)]    data : UncheckedArray[T]   (assumes elemAlign <= sizeof(int))
##
## All procs below operate on a `pointer` to the seq variable itself,
## enabling archetype / ECS code to manipulate seqs without knowing T.
##
## Assumes element alignment <= sizeof(int) (true for all ECS component types).

# -----------------------------------------------------------------------------
# Internal layout accessors (not exported)
# -----------------------------------------------------------------------------

import std/[assertions]

type
  VSeqPayload[T] = object
    cap: int
    data*: UncheckedArray[T]

  VSeq*[T] = object
    len: int
    payload*: ptr VSeqPayload[T]
    ownsPayload: bool

const CHECKS_ENABLED = not defined(danger)

proc seqLenPtr*(seqVar: pointer): ptr int {.inline.} =
  cast[ptr int](seqVar)

proc seqPayloadPtr(seqVar: pointer): ptr pointer {.inline.} =
  cast[ptr pointer](cast[int](seqVar) + sizeof(int))

proc payloadCapPtr(payload: pointer): ptr int {.inline.} =
  cast[ptr int](payload)

proc payloadDataPtr(payload: pointer): pointer {.inline.} =
  cast[pointer](cast[int](payload) + sizeof(int))

# -----------------------------------------------------------------------------
# Public unsafe accessors
# -----------------------------------------------------------------------------

proc unsafeSeqLen*(seqVar: pointer): int {.inline.} =
  ## Current element count of the seq at `seqVar`.
  seqLenPtr(seqVar)[]

proc unsafeSeqCap*(seqVar: pointer): int {.inline.} =
  ## Current capacity of the seq at `seqVar`.
  let payload = seqPayloadPtr(seqVar)[]
  payloadCapPtr(payload)[]

proc unsafeSeqDataPtr*(seqVar: pointer): pointer {.inline.} =
  ## Raw pointer to the first element of the seq data buffer.
  ## Returns nil if the seq has no allocated payload.
  let payload = seqPayloadPtr(seqVar)[]
  payloadDataPtr(payload)

# -----------------------------------------------------------------------------
# Growth helpers
# -----------------------------------------------------------------------------

proc nextCap(current: int): int {.inline, ensures: result > current.} =
  if current == 0: 
    result = 4 
  else: 
    result = current * 2
  {.assume: result > current.}

proc growPayload*(seqVar: pointer; stride: int; minCap: int) {.requires: stride > 0 and minCap > stride.} =
  let payloadPtrLoc = seqPayloadPtr(seqVar)
  let oldPayload    = payloadPtrLoc[]
  let oldCap        = payloadCapPtr(oldPayload)[]

  var newCap = nextCap(oldCap)
  if newCap < minCap:
    newCap = minCap

  let headerSize = sizeof(int)
  let newPayload = alloc0(headerSize + newCap * stride)
  if newPayload != nil:
    payloadCapPtr(newPayload)[] = newCap

    let currentLen = seqLenPtr(seqVar)[]
    if currentLen > 0:
      copyMem(payloadDataPtr(newPayload), payloadDataPtr(oldPayload), currentLen * stride)

    dealloc(oldPayload)
    payloadPtrLoc[] = newPayload

template unsafeSet*(s: pointer, i: untyped, v: ptr byte, stride: int) {.untyped.} =
  var data = unsafeSeqDataPtr(s)
  copyMem(cast[pointer](cast[int](data) + i * stride), v, stride)

template unsafeGet*(s: pointer, i: untyped, stride: int): ptr byte {.untyped.} =
  var data = unsafeSeqDataPtr(s)
  cast[ptr byte](cast[int](data) + i * stride)


# -----------------------------------------------------------------------------
# Core operation
# -----------------------------------------------------------------------------

proc unsafeAdd*(seqVar: pointer; val: ptr byte; stride: int) =
  ## Append `stride` bytes from `val` to the seq at `seqVar`.
  ##
  ## This bypasses ARC/ORC: no destructor is called on existing elements,
  ## no ref-count is adjusted. Safe only when `T` is a plain-old-data type
  ## or when the caller manages lifetimes explicitly (e.g. via zeroMem).
  let length = seqLenPtr(seqVar)[]
  let cap    = unsafeSeqCap(seqVar)

  if length >= cap:
    growPayload(seqVar, stride, length + 1)

  let data = unsafeSeqDataPtr(seqVar)
  copyMem(cast[pointer](cast[int](data) + length * stride), val, stride)
  seqLenPtr(seqVar)[] = length + 1

# -------------------------------------------------------------------------------
# Safe API
# -------------------------------------------------------------------------------

const header = sizeof(int)

proc ensureCap[T](s: var VSeq[T], len: int) =
  if s.payload.cap < len:
    let newCap = len*2
    let newData = realloc(s.payload, header + newCap * sizeof(T))

    s.payload = cast[ptr VSeqPayload[T]](newData)
    s.payload.cap = newCap

proc newVSeqOfCap*[T](cap: int = 1, len = 0): VSeq[T] {.requires: cap > 0 and len <= cap.} =
  result = VSeq[T](
    len: len,
    payload: cast[ptr VSeqPayload[T]](alloc0(header + cap*sizeof(T))),
    ownsPayload: true)
  result.payload.cap = cap

proc newVSeq*[T](len: int = 0): VSeq[T] =
  result = newVSeqOfCap[T](max(1, len), len=len)
  result.payload.cap = len

template default*[T](x: typedesc[VSeq[T]]): VSeq[T] = newVSeq[T](0)
func len*[T](s: VSeq[T]): int = s.len
func high*[T](s: VSeq[T]): int = s.len - 1

func `[]`*[T](s: VSeq[T], i: int): var T {.inline, requires: i >= 0 and i < s.len.} =
  {.cast(noSideEffect).}: 
    return s.payload.data[i]

func `[]`*[T](s: VSeq[T], i: BackwardsIndex): T {.inline, requires: i.int > 0 and i.int <= s.len.} =
  s[s.len - i.int]

func `[]=`*[T](s: var VSeq[T], i: int, v: sink T) {.inline, requires: i >= 0 and i < s.len.} =
  {.cast(noSideEffect).}: s.payload.data[i] = v

func `[]=`*[T](s: var VSeq[T], i: BackwardsIndex, v: sink T) {.inline, requires: i.int > 0 and i.int <= s.len.} =
  s[s.len - i.int] = v

proc shrink*[T: HasDefault](s: var VSeq[T], newLen: int) {.requires: s.len >= newLen, ensures: s.len == newLen.} =
  for i in newLen..<s.len:
    s[i] = default(T)

  s.len = newLen

proc grow*[T: HasDefault](s: var VSeq[T], newLen: int) {.requires: s.len <= newLen, ensures: s.len == newLen.} = 
  ensureCap(s, newLen)
  let oldLen = s.len
  s.len = newLen

  for i in oldLen..<newLen:
    s[i] = default(T)

  {.assume: s.len == newLen.}

proc setLen*[T: HasDefault](s: var VSeq[T], newLen: int) =
  if s.len < newLen:
    grow(s, newLen)
  else:
    shrink(s, newLen)

proc unsafeAddAndZero*(v: pointer, source: ptr byte, stride: int) =
  v.unsafeAdd(source, stride)
  zeroMem(source, stride)

proc unsafeSetAndZero*(v: pointer, i: int, source: ptr byte, stride: int) =
  v.unsafeSet(i, source, stride)
  zeroMem(source, stride)

proc add*[T: HasDefault](s: var VSeq[T], v: T) =
  s.grow(s.len+1)
  s[s.len-1] = v

proc add*[T: HasDefault](s: var VSeq[T], v: seq[T]) =
  let oldLen = s.len
  s.grow(oldLen + v.len)

  for i in oldLen..<s.len:
    s[i] = v[i - oldLen]

proc `&`*[T](s1, s2: VSeq[T]): VSeq[T] =
  result = newVSeq[T](s1.len + s2.len)
  for i in 0..<s1.len:
    result[i] = s1[i]

  for i in 0..<s2.len:
    result[s1.len + i] = s2[i]

proc pop*[T: HasDefault](s: var VSeq[T]): T {.requires: s.len > 0.} =
  result = s[^1]
  s[^1] = default(T)
  dec s.len

proc delete*[T: HasDefault](s: var VSeq[T], i: int) {.requires: i >= 0 and i < s.len.} =
  for i in i..<s.len-1:
    s[i] = s[i+1]

  s[^1] = default(T)
  dec s.len

proc insert*[T: HasDefault](s: var VSeq[T], i: int, v: T) {.requires: i >= 0 and i < s.len.} =
  s.grow(s.len+1)
  for i in countdown(s.len-1, i+1):
    s[i] = s[i-1]
  s[i] = v


proc del*[T: HasDefault](s: var VSeq[T], i: int) {.requires: i >= 0 and i < s.len.} =
  s[i] = s[^1]
  s[^1] = default(T)
  s.shrink(s.len-1)

proc toSeq*[T: HasDefault](s: VSeq[T]): seq[T] {.ensures: s.len == result.len.} =
  result = newSeq[T](s.len)
  for i in 0..<s.len:
    result[i] = s[i]

proc toVSeq*[T: HasDefault](s: seq[T]): VSeq[T] {.ensures: s.len == result.len.} =
  result = newVSeq[T](s.len)
  for i in 0..<s.len:
    result[i] = s[i]

converter toOpenArray*[T](s {.byref.}: VSeq[T]): openArray[T] {.inline, establishesBorrow.} =
  result = openArray[T]()
  let data = [cast[int](addr s), s.len]
  copyMem(addr result, addr data, sizeof(addr s) + sizeof(int))

proc clear*[T: HasDefault](s: var VSeq[T]) = 
  s.setLen(0)

iterator items*[T](s: VSeq[T]): T =
  for i in 0..<s.len:
    yield s[i]

iterator mitems*[T](s: var VSeq[T]): var T =
  for i in 0..<s.len:
    yield s[i]

iterator pairs*[T](s: VSeq[T]): (int, T) =
  for i in 0..<s.len:
    yield (i, s[i])

iterator mpairs*[T](s: var VSeq[T]): (int, T) =
  for i in 0..<s.len:
    yield (i, s[i])
  
template destroy[T: HasDefault](s: var VSeq[T]) =
  if s.ownsPayload:
    for i in 0..<s.len:
      s[i] = default(T)
    s.payload.dealloc()
    s.ownsPayload = false
  s.len = 0

proc `=wasMoved`*[T](s: var VSeq[T]) =
  s.len = 0
  s.ownsPayload = false

proc `=destroy`*[T: HasDefault](s: var VSeq[T]) =
  destroy(s)

proc `=sink`*[T: HasDefault](dest: var VSeq[T]; src: VSeq[T]) =
  if dest.ownsPayload and dest.payload != src.payload:
    destroy(dest)
  
  dest.payload = src.payload
  dest.len = src.len
  dest.ownsPayload = src.ownsPayload

proc `=copy`*[T: HasDefault](dest: var VSeq[T]; src: VSeq[T]) =
  if src.payload == dest.payload:
    return
  
  let newCap = src.payload.cap

  dest.setLen(src.len)
  for i in 0..<src.len:
    dest[i] = src[i]
    
proc `=dup`*[T: HasDefault](src: VSeq[T]): VSeq[T] =
  result = newVSeqOfCap[T](src.payload.cap)
  result.setLen(src.len)
  for i in 0..<src.len:
    result[i] = src[i]
