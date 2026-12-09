import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("bug_case_dropped")

type
  Enumeration = enum
    A, B, C

  Obj = object
    case 
    of ObjA:
      x: int
    of ObjB:
      y: int

  ExplicitObj = object
    case kind: Enumeration
    of A:
      aVal: int32
    of B:
      bVal: int32
    else:
      cVal: int32

proc main(res {.ssbo.}: var seq[int32]) =
  var x: int32 = 1'i32
  var r: int32 = 99'i32
  var e = A
  var o = ObjA(x: 1)
  var eo = ExplicitObj(kind: A, aVal: 13'i32)
  case x
  of 1'i32:
    r = 42'i32
  else:
    r = 77'i32
  res[0] = r

  case e
  of A:
    r = 5'i32
  of B:
    r = 7'i32
  else: discard
  res[1] = r

  case x
  of 1'i32:
    r = 42'i32
  of 2'i32:
    r = 7'i32
  else:
    r = 77'i32
  res[2] = r

  case o:
    of ObjA(x):
      r = 1'i32
    of ObjB(y):
      r = 6'i32
  res[3] = r

  case x
  of 1'i32..5'i32:
    r = 42'i32
  else:
    r = 77'i32
  res[4] = r

  case x.float32
  of 1'f32:
    r = 42'i32
  else:
    r = 77'i32
  res[5] = r

  case eo.kind
  of A:
    r = eo.aVal
  of B:
    r = eo.bVal
  else:
    r = eo.cVal
  res[6] = r
