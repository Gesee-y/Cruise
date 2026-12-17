import ../../src/events/events 
import ../../src/profile/benchmarks

const SAMPLE = 10000000

var added = 0
proc cb(arg: tuple[a:int, b:int]) = discard

var notif = newNotifier[tuple[a:int, b:int]]()

notif.connect(cb)
notif.connect(cb)
notif.connect(cb)
notif.connect(cb)
notif.connect(cb)

proc run_bench_emission(n:int) =
  var notif2 = newNotifier[tuple[a:int, b:int]]()
  
  var b = benchmark("emission without listeners",n):
    notif2.emit((1,2))
  showDetailed(b)

  for i in 1..1:
    notif2.connect(cb)

  b = benchmark("emission with 1 listeners",n):
    notif2.emit((1,2))
  showDetailed(b)

  for i in 1..9:
    notif2.connect(cb)

  b = benchmark("emission with 10 listeners",n):
    notif2.emit((1,2))
  showDetailed(b)

  for i in 1..90:
    notif2.connect(cb)

  b = benchmark("emission with 100 listeners",n):
    notif2.emit((1,2))
  showDetailed(b)

#benchmark "emission deferred", SAMPLE:
#  notif.emitDefer((1,2))

#benchmark "defer flush",SAMPLE*100:
#  notif.flush()

run_bench_emission(SAMPLE)

var notif2 = newNotifier[tuple[a:int, b:int]]()
var b = benchmark("map", SAMPLE):
  discard map(notif2, proc(arg: tuple[a,b: int]): int = arg.a + arg.b)
showDetailed(b)

var notif3 = newNotifier[tuple[a:int, b:int]]()
b = benchmark("filter", SAMPLE):
  discard filter(notif3, proc(arg: tuple[a,b: int]): bool = arg.a > arg.b)
showDetailed(b)

var notif4 = newNotifier[tuple[a:int, b:int]]()
var notif5 = newNotifier[tuple[a:int, b:int]]()
enableValue(notif4)
enableValue(notif5)

b = benchmark("merge", SAMPLE):
  discard merge(notif4,notif5)
showDetailed(b)

var notif6 = newNotifier[tuple[a:int, b:int]]()
var notif7 = newNotifier[tuple[a:int, b:int]]()
enableValue(notif6)
enableValue(notif7)
b = benchmark("zip", SAMPLE):
  discard zip(notif6,notif7, proc(arg: tuple[a, b: tuple[a:int, b:int]]): int = arg.a.a + arg.b.b)
showDetailed(b)

b = benchmark("Emit mode", SAMPLE):
  # mode par défaut
  notif.emit((1, 2))
showDetailed(b)

b = benchmark("Value mode", SAMPLE):
  enableValue(notif)
  notif[0] = (1, 2)
showDetailed(b)
