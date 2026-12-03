

type
  DenseHandle* = object
    ## A safe, public handle to a Dense Entity.
    ##
    ## This handle acts as a safe reference, allowing the system to detect if the entity
    ## has been deleted (stale handle).
    world*: ECSWorld
    widx : uint32
    gen {.align: 4.} : uint16

type
  SparseHandle* = object
    ## A safe, public handle to a Sparse Entity.
    ##
    ## Sparse entities are stored using blocks of 64 (32 depending on the system) elements that don't care about order.
    ## This allows for flexible addition/removal of components at the cost of a bit of iteration speed.
    id*   : EntityId
    gen  : uint16

# ################################################################################################################################################## #
# ################################################################### ACCESSORS #################################################################### #
# ################################################################################################################################################## #

func getEntityPtr*(entities: var seq[Entity], idx: uint32): ptr Entity {.inline.} =
  # DenseHandle.widx is assumed valid within world.entities
  {.assume: idx.int >= 0 and idx.int < entities.len.}
  addr entities[idx.int]

func getEntityId*(entities: seq[Entity], idx: uint32): EntityId {.inline.} =
  # DenseHandle.widx is assumed valid within world.entities
  {.assume: idx.int >= 0 and idx.int < entities.len.}
  entities[idx.int].id

template obj*(d: DenseHandle): ptr Entity = getEntityPtr(d.world.entities, d.widx)

template `[]`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N,P,B,T,S], d: DenseHandle):untyped = 
  ## Retrieves component data from a `FragmentArray` using a raw `Entity`.
  f[d.world.entities[d.widx]]

template `[]=`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f:var FragmentArray[N,P,B,T,S], d: DenseHandle, v:B) = 
  ## Sets component data in a `FragmentArray` for a raw `Entity`.
  f[d.id] = v

template `[]`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: FragmentArray[N,P,B,T,S], d:SparseHandle):untyped = 
  ## Retrieves component data from a `FragmentArray` using a `SparseHandle`.
  ## Sparse storage maps an Entity ID to a component value.  
  f.sparse[d.id.blockId.int][d.id.slotIndex.int]

proc `[]=`*[N: static int, P: static bool, B: object, T, S: AllFragment[B]](f: var FragmentArray[N,P,B,T,S], d:SparseHandle, v:B) = 
  ## Sets component data in a `FragmentArray` for a `SparseHandle`.
  when P: setChangedSparse(f, d.id.toSparseIdx)
  f.sparse[d.id.blockId.int][d.id.slotIndex.int] = v

template `==`*(d1,d2:DenseHandle):bool = 
  ## Equality operator for `DenseHandle`.
  ##
  ## Two handles are equal only if they point to the exact same underlying Entity
  ## **AND** the generation counters match (ensuring neither handle is stale).
  (d1.widx == d2.widx) and (d1.gen == d2.gen)

template `==`*(d1,d2:SparseHandle):bool = 
  ## Equality operator for `SparseHandle`.
  ##
  ## Checks if the sparse IDs and generation counters match.
  (d1.id == d2.id) and (d1.gen == d2.gen)

proc wid*(d:DenseHandle): uint32 = d.widx
template id*(d:DenseHandle): EntityId = getEntityId(d.world.entities, d.widx)