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

proc getComponentId(r: var RegistryConfig, ty: string): int =
  result = r.componentToId.getOrDefault(-1)
  if result < 0:
    result = r.nextComponentId
    r.componentToId[ty] = result

proc isComponentType(r: RegistryConfig, ty: string): bool =
  ty in r.componentToId

proc toComponentId(r: var RegistryConfig, buf: var NifBuilder, ty: string) =
  var id = r.getComponentId(ty)
  buf.addIntLit(id)

proc transform(c: var NifCursor): NifBuilder = 
  result = createTree()
  var config = loadConfig()
  var n = c

