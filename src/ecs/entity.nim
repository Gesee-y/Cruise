# ################################################################################################################################################## #
# ################################################################# ECS ENTITY ##################################################################### #
# ################################################################################################################################################## #

import ./fragment
export fragment

type
  Entity* = object
    ## Internal representation of an Entity within the Dense storage.
    ##
    ## This struct is the low-level metadata stored in the world's entity list.
    ## It contains the raw IDs required to locate the entity's component data in memory.
    id*: EntityId
    archetypeId* {.align: 4.}: ArchetypeId

# ################################################################################################################################################## #
# ################################################################## ACCESSORS ##################################################################### #
# ################################################################################################################################################## #

# Retrieves component data from a `FragmentArray` using a raw `Entity`.
template `[]`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N,P,B,T,S], e: Entity):untyped = f[e.id]

# Sets component data in a `FragmentArray` for a raw `Entity`.
proc `[]=`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f:var FragmentArray[N,P,B,T,S], e: Entity, v:B) =
  f[e.id] = v

# ################################################################################################################################################## #
# ################################################################ OPERATORS ####################################################################### #
# ################################################################################################################################################## #

# Equality operator for raw Entity types.
# Checks if the packed IDs are identical.
template `==`*(e1,e2:Entity):bool = (e1.id == e2.id)

# String representation operator for `Entity`.
# Useful for debugging and logging. Displays the Entity ID and its current Archetype ID.
proc `$`*(e:Entity):string = "e" & $e.id & " arch " & $e.archetypeId
