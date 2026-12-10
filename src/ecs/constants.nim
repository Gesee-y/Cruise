## Shared compile-time configuration and ID layout for Cruise ECS.

const
  MAX_COMPONENT_LAYER* = 4
  PARTITION_ZONE_CAP* = 10
  EVENT_ACTIVE* = false
  UINT_BITS* = sizeof(uint) * 8
  BIT_REMAINDER* = UINT_BITS - 1
  BLK_SHIFT* = 20
  ID_SHIFT* = 32 - BLK_SHIFT
  BLK_MASK* = (1 shl BLK_SHIFT) - 1
  ID_MASK* = (1 shl ID_SHIFT) - 1
  DEFAULT_BLK_SIZE* = UINT_BITS * UINT_BITS
  SPARSE_BLOCK_SIZE* = UINT_BITS
  INITIAL_SPARSE_SIZE* = 10000
  IS_NIM3* = defined(nimony)
  SHIFT16* = 16
  MASK16* = (1 shl SHIFT16) - 1
  MAX_COMPONENTS* = MAX_COMPONENT_LAYER * UINT_BITS
  ECENTITY_KIND_POS* = 5
  ECBASE_POS* = 7
  ECDEST_POS* = 23
  ECCUSTOM_POS* = 39

when sizeof(uint) == 8:
  const BIT_DIVIDER* = 6
else:
  const BIT_DIVIDER* = 5

when defined(js):
  const
    L0_BITS* = 32
    L0_SHIFT* = 5
    L0_MASK* = 31
else:
  const
    L0_BITS* = 64
    L0_SHIFT* = 6
    L0_MASK* = 63

type
  ComponentId* = range[0..MAX_COMPONENTS-1]
  EntityId* = distinct uint32
  ArchetypeId* = distinct uint16

  Range* = object
    s*,e*:int

  TableRange* = object
    ## Represent a range of entities for the dense storage, used for patitions
    r*:Range
    block_idx*:int

  TablePartition* = ref object
    ## Conceptually represent an archetype but in a contiguous storage.
    zones*:seq[TableRange]
    components*:seq[int]
    fill_index*:int


template `==`*(a, b: ArchetypeId): bool = uint16(a) == uint16(b)
template `$`*(a: ArchetypeId): string = $uint16(a)

template `==`*(a, b: EntityId): bool = uint32(a) == uint32(b)
template `$`*(a: EntityId): string = $uint32(a)

template getDenseMeta*(i: EntityId): (uint, uint) =
  (i.blockId, i.slotIndex)

template makeEntityId*[T: SomeInteger, U: SomeInteger](bid: T, idx: U): EntityId =
  ## Pack a block ID and intra-block slot index into an `EntityId`.
  EntityId((bid.uint32 shl ID_SHIFT) or idx.uint32)

template blockId*(id: EntityId): uint =
  ## Extract the block ID from an `EntityId` (shared formula for dense and sparse).
  (uint32(id) shr ID_SHIFT).uint

template slotIndex*(id: EntityId): uint =
  ## Extract the intra-block index from an `EntityId` (shared formula for dense and sparse).
  (uint32(id) and ID_MASK.uint32).uint

template toDenseIdx*(id: EntityId): uint =
  ## Convert an `EntityId` into a linear dense index.
  id.blockId * DEFAULT_BLK_SIZE.uint + id.slotIndex

template toSparseIdx*(id: EntityId): uint =
  ## Convert an `EntityId` into a linear sparse index.
  (id.blockId shl BIT_DIVIDER) or id.slotIndex
  