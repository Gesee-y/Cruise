import std/assertions
import ../../src/ecs/archetypes
import ../../src/ecs/constants
import ../../src/ecs/mask

var graph = initArchetypeGraph()
var archetypeIds: seq[ArchetypeId] = @[]
var values: seq[int] = @[]

for index in 0..255:
  let value = (index * 73 + 19) and 255
  var components: seq[ComponentId] = @[]
  for bit in 0..7:
    if ((value shr bit) and 1) != 0:
      components.add(ComponentId(bit))
  archetypeIds.add(graph.findArchetype(components))
  values.add(value)

assert graph.nodeCount == 256, "unexpected trie node count"

for index in countdown(255, 0):
  let value = values[index]
  var components: seq[ComponentId] = @[]
  for bit in countdown(7, 0):
    if ((value shr bit) and 1) != 0:
      components.add(ComponentId(bit))
  assert graph.findArchetype(components) == archetypeIds[index],
    "lookup failed for key " & $value

let highComponent = graph.findArchetype([ComponentId(MAX_COMPONENTS - 1)])
let neighboringComponent = graph.findArchetype([ComponentId(MAX_COMPONENTS - 2)])
assert highComponent != neighboringComponent, "high component bit collision"
assert graph.findArchetype([ComponentId(MAX_COMPONENTS - 1)]) == highComponent,
  "high component lookup failed"

let expected = graph.findArchetype([ComponentId(1), ComponentId(7)])
let cached = graph.findArchetypeFast(maskOf(ComponentId(1), ComponentId(7)))
assert cached == expected, "fast lookup returned a different archetype"
assert graph.findArchetypeFast(maskOf(ComponentId(1), ComponentId(7))) == cached,
  "cached lookup changed archetype"
