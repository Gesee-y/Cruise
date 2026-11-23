import plugins
import std/[json, tables]

type
  RegistryConfig = object
    componentToId: Table[string, int]
    idToComponent: seq[string]
    componentToLayout: Table[int, string]
    archetypeToId: Table[string, int] # THe string here is a composition of the components name in the archetype
    idToArchetype: seq[string]
    requiredComps: seq[seq[int]] # Indexed by component id

const
  CONFIG_FILE = "ecs_config.json"

proc nextComponentId(r: RegistryConfig): int = r.idToComponent.len
proc nextArchetypeId(r: RegistryConfig): int = r.idToArchetype.len

proc loadConfig(): RegistryConfig =
  result = RegistryConfig()
  if not fileExist(CONFIG_FILE): return

  let data = json.parseFile(CONFIG_FILE)
  result = parseJson(data.root, RegistryConfig)

proc dumpConfig(r: RegistryConfig) =
  var tree = createJsonTree()
  tree.toJson(r)

  var f = open(CONFIG_FILE, fmWrite)
  f.write($tree)
  close(f)

proc transform(c: var NifCursor): NifBuilder = 
  result = createTree()
  var config = loadConfig()

