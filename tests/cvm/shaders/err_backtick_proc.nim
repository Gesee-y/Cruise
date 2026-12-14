import ../../../src/cvm/bytecode

translateToBytecode()
setShaderName("tests/cvm/shaders/err_backtick_proc")

type Foo = object
  v: int32

proc `+`(a, b: Foo): Foo =
  result = Foo(v: a.v + b.v)

proc main(res {.ssbo.}: var seq[int32]) =
  let a = Foo(v: 1'i32)
  let b = Foo(v: 2'i32)
  let c = a + b
  res[0] = c.v
