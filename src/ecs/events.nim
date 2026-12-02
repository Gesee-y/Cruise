# ################################################################################################# #
# ########################################### EVENTS ############################################## #
# ################################################################################################# #

type
  DenseEntityCreatedEvent* = object
    ## Event emitted when a dense entity is created.
    ## Fired after the entity has been allocated and registered.
    entity*: DenseHandle

  DenseEntityDestroyedEvent* = object
    ## Event emitted when a dense entity is destroyed.
    ## `last` represents the last valid dense index before destruction.
    entity*: DenseHandle
    last*: EntityId
    w*: pointer

  DenseComponentAddedEvent* = object
    ## Event emitted when one or more components are added to a dense entity.
    entity*: DenseHandle
    componentIds*: seq[ComponentId]

  DenseComponentRemovedEvent* = object
    ## Event emitted when one or more components are removed from a dense entity.
    entity*: DenseHandle
    componentIds*: seq[ComponentId]

  DenseEntityMigratedEvent* = object
    ## Event emitted when a dense entity migrates between archetypes.
    ## This usually happens after a structural change.
    entity*: DenseHandle
    oldId*: EntityId
    lastId*: EntityId
    oldArchetype*: ArchetypeId
    newArchetype*: ArchetypeId

  DenseEntityMigratedBatchEvent* = object
    ids*: seq[EntityId]
    oldIds*: seq[EntityId]
    newIds*: seq[EntityId]
    oldArchetype*: ArchetypeId
    newArchetype*: ArchetypeId

  SparseEntityCreatedEvent* = object
    ## Event emitted when a sparse entity is created.
    entity*: SparseHandle

  SparseEntityDestroyedEvent* = object
    ## Event emitted when a sparse entity is destroyed.
    entity*: SparseHandle

  SparseComponentAddedEvent* = object
    ## Event emitted when one or more components are added to a sparse entity.
    entity*: SparseHandle
    componentIds*: seq[ComponentId]

  SparseComponentRemovedEvent* = object
    ## Event emitted when one or more components are removed from a sparse entity.
    entity*: SparseHandle
    componentIds*: seq[ComponentId]

  DensifiedEvent* = object
    ## Event emitted when a sparse entity is converted into a dense entity.
    oldSparse*: SparseHandle
    newDense*: DenseHandle

  ## Event emitted when a dense entity is converted into a sparse entity.
  SparsifiedEvent* = object
    oldDense*: DenseHandle
    newSparse*: SparseHandle

  ArchetypeCreatedEvent* = object
    ## Event emitted when a new archetype is created.
    archetypeId*: ArchetypeId
    mask*: ArchetypeMask
    componentIds*: seq[ComponentId]

# ################################################################################################# #
# ######################################## EVENT SYSTEM ########################################### #
# ################################################################################################# #

type
  EventCallback*[T] = proc(event: T) {.closure.}

  EventPool*[T] = object
    ## Pool storing callbacks for a given event type.
    ## Uses a free-list to avoid reallocations.
    callbacks: seq[EventCallback[T]]
    active: seq[bool]
    freeSlots: seq[int]

  EventManager* = ref object
    ## Central event manager holding all ECS events.
    denseEntityCreated: EventPool[DenseEntityCreatedEvent]
    denseEntityDestroyed: EventPool[DenseEntityDestroyedEvent]
    denseComponentAdded: EventPool[DenseComponentAddedEvent]
    denseComponentRemoved: EventPool[DenseComponentRemovedEvent]
    denseEntityMigrated: EventPool[DenseEntityMigratedEvent]
    denseEntityMigratedBatch: EventPool[DenseEntityMigratedBatchEvent]

    sparseEntityCreated: EventPool[SparseEntityCreatedEvent]
    sparseEntityDestroyed: EventPool[SparseEntityDestroyedEvent]
    sparseComponentAdded: EventPool[SparseComponentAddedEvent]
    sparseComponentRemoved: EventPool[SparseComponentRemovedEvent]

    densifiedEvent: EventPool[DensifiedEvent]
    sparsifiedEvent: EventPool[SparsifiedEvent]

    archetypeCreated: EventPool[ArchetypeCreatedEvent]

# ################################################################################################# #
# ##################################### EVENT POOL API ############################################ #
# ################################################################################################# #

proc initEventPool*[T](): EventPool[T] =
  ## Initialize an empty event pool.
  result = EventPool[T](callbacks: @[], active: @[], freeSlots: @[])

proc subscribe*[T](pool: var EventPool[T], callback: EventCallback[T]): int =
  ## Subscribe a callback to an event pool.
  ## Returns an integer subscription ID that can be used to unsubscribe.
  if pool.freeSlots.len > 0:
    result = pool.freeSlots.pop()
    # freeSlots only stores indices previously allocated in pool.callbacks/pool.active
    {.assume: result >= 0 and result < pool.callbacks.len and result < pool.active.len.}
    pool.callbacks[result] = callback
    # pool.active has the same length as pool.callbacks
    {.assume: result >= 0 and result < pool.active.len.}
    pool.active[result] = true
  else:
    result = pool.callbacks.len
    pool.callbacks.add(callback)
    pool.active.add(true)

proc unsubscribe*[T](pool: var EventPool[T], id: int) =
  ## Unsubscribe a callback using its subscription ID.
  if id >= 0 and id < pool.callbacks.len:
    # pool.active and pool.callbacks are always grown/cleared in lockstep
    {.assume: id < pool.active.len.}
    pool.active[id] = false
    pool.freeSlots.add(id)

proc trigger*[T](pool: var EventPool[T], event: T) =
  ## Trigger an event and notify all subscribed callbacks.
  for i in 0 ..< pool.callbacks.len:
    # pool.active and pool.callbacks always have the same length
    {.assume: i < pool.active.len.}
    if pool.active[i]:
      # Callback invocation does not shrink pool.callbacks
      {.assume: i < pool.callbacks.len.}
      pool.callbacks[i](event)

proc clear*[T](pool: var EventPool[T]) =
  ## Clear all callbacks from the pool.
  pool.callbacks.setLen(0)
  pool.active.setLen(0)
  pool.freeSlots.setLen(0)

# ################################################################################################# #
# ################################### EVENT MANAGER API ########################################### #
# ################################################################################################# #

proc initEventManager*(): EventManager =
  ## Initialize a fully populated event manager.
  new(result)
  result.denseEntityCreated = initEventPool[DenseEntityCreatedEvent]()
  result.denseEntityDestroyed = initEventPool[DenseEntityDestroyedEvent]()
  result.denseComponentAdded = initEventPool[DenseComponentAddedEvent]()
  result.denseComponentRemoved = initEventPool[DenseComponentRemovedEvent]()
  result.denseEntityMigrated = initEventPool[DenseEntityMigratedEvent]()
  result.denseEntityMigratedBatch = initEventPool[DenseEntityMigratedBatchEvent]()

  result.sparseEntityCreated = initEventPool[SparseEntityCreatedEvent]()
  result.sparseEntityDestroyed = initEventPool[SparseEntityDestroyedEvent]()
  result.sparseComponentAdded = initEventPool[SparseComponentAddedEvent]()
  result.sparseComponentRemoved = initEventPool[SparseComponentRemovedEvent]()

  result.densifiedEvent = initEventPool[DensifiedEvent]()
  result.sparsifiedEvent = initEventPool[SparsifiedEvent]()

  result.archetypeCreated = initEventPool[ArchetypeCreatedEvent]()


proc onDenseEntityCreated*(em: var EventManager, cb: EventCallback[DenseEntityCreatedEvent]): int =
  em.denseEntityCreated.subscribe(cb)

proc onDenseEntityDestroyed*(em: var EventManager, cb: EventCallback[DenseEntityDestroyedEvent]): int =
  em.denseEntityDestroyed.subscribe(cb)

proc onDenseComponentAdded*(em: var EventManager, cb: EventCallback[DenseComponentAddedEvent]): int =
  em.denseComponentAdded.subscribe(cb)

proc onDenseComponentRemoved*(em: var EventManager, cb: EventCallback[DenseComponentRemovedEvent]): int =
  em.denseComponentRemoved.subscribe(cb)

proc onDenseEntityMigrated*(em: var EventManager, cb: EventCallback[DenseEntityMigratedEvent]): int =
  em.denseEntityMigrated.subscribe(cb)

proc onDenseEntityMigratedBatch*(em: var EventManager, cb: EventCallback[DenseEntityMigratedBatchEvent]): int =
  em.denseEntityMigratedBatch.subscribe(cb)

proc onSparseEntityCreated*(em: var EventManager, cb: EventCallback[SparseEntityCreatedEvent]): int =
  em.sparseEntityCreated.subscribe(cb)

proc onSparseEntityDestroyed*(em: var EventManager, cb: EventCallback[SparseEntityDestroyedEvent]): int =
  em.sparseEntityDestroyed.subscribe(cb)

proc onSparseComponentAdded*(em: var EventManager, cb: EventCallback[SparseComponentAddedEvent]): int =
  em.sparseComponentAdded.subscribe(cb)

proc onSparseComponentRemoved*(em: var EventManager, cb: EventCallback[SparseComponentRemovedEvent]): int =
  em.sparseComponentRemoved.subscribe(cb)

proc onDensified*(em: var EventManager, cb: EventCallback[DensifiedEvent]): int =
  em.densifiedEvent.subscribe(cb)

proc onSparsified*(em: var EventManager, cb: EventCallback[SparsifiedEvent]): int =
  em.sparsifiedEvent.subscribe(cb)

proc onArchetypeCreated*(em: var EventManager, cb: EventCallback[ArchetypeCreatedEvent]): int =
  em.archetypeCreated.subscribe(cb)

proc offDenseEntityCreated*(em: var EventManager, id: int) =
  em.denseEntityCreated.unsubscribe(id)

proc offDenseEntityDestroyed*(em: var EventManager, id: int) =
  em.denseEntityDestroyed.unsubscribe(id)

proc offDenseComponentAdded*(em: var EventManager, id: int) =
  em.denseComponentAdded.unsubscribe(id)

proc offDenseComponentRemoved*(em: var EventManager, id: int) =
  em.denseComponentRemoved.unsubscribe(id)

proc offDenseEntityMigrated*(em: var EventManager, id: int) =
  em.denseEntityMigrated.unsubscribe(id)

proc offDenseEntityMigratedBatch*(em: var EventManager, id: int) =
  em.denseEntityMigratedBatch.unsubscribe(id)

proc offSparseEntityCreated*(em: var EventManager, id: int) =
  em.sparseEntityCreated.unsubscribe(id)

proc offSparseEntityDestroyed*(em: var EventManager, id: int) =
  em.sparseEntityDestroyed.unsubscribe(id)

proc offSparseComponentAdded*(em: var EventManager, id: int) =
  em.sparseComponentAdded.unsubscribe(id)

proc offSparseComponentRemoved*(em: var EventManager, id: int) =
  em.sparseComponentRemoved.unsubscribe(id)

proc offDensified*(em: var EventManager, id: int) =
  em.densifiedEvent.unsubscribe(id)

proc offSparsified*(em: var EventManager, id: int) =
  em.sparsifiedEvent.unsubscribe(id)

proc offArchetypeCreated*(em: var EventManager, id: int) =
  em.archetypeCreated.unsubscribe(id)

proc emitDenseEntityCreated*(em: var EventManager, entity: DenseHandle) =
  em.denseEntityCreated.trigger(DenseEntityCreatedEvent(
    entity: entity,
  ))

proc emitDenseEntityDestroyed*(em: var EventManager, entity: DenseHandle, last:EntityId, world: pointer) =
  em.denseEntityDestroyed.trigger(DenseEntityDestroyedEvent(
    entity: entity,
    last: last,
    w: world
  ))

proc emitDenseComponentAdded*(em: var EventManager, entity: DenseHandle, componentIds: openArray[ComponentId]) =
  em.denseComponentAdded.trigger(DenseComponentAddedEvent(
    entity: entity,
    componentIds: componentIds.toSeq
  ))

proc emitDenseComponentRemoved*(em: var EventManager, entity: DenseHandle, componentIds: openArray[ComponentId]) =
  em.denseComponentRemoved.trigger(DenseComponentRemovedEvent(
    entity: entity,
    componentIds: componentIds.toSeq
  ))

proc emitDenseEntityMigrated*(em: var EventManager, entity: DenseHandle, old,lst:EntityId,
                             oldArchetype, newArchetype: ArchetypeId) =
  em.denseEntityMigrated.trigger(DenseEntityMigratedEvent(
    entity: entity,
    oldId: old,
    lastId: lst,
    oldArchetype: oldArchetype,
    newArchetype: newArchetype
  ))

proc emitDenseEntityMigratedBatch*(em: var EventManager, ids,old,lst:seq[EntityId],
                             oldArchetype, newArchetype: ArchetypeId) =
  em.denseEntityMigratedBatch.trigger(DenseEntityMigratedBatchEvent(
    ids: ids,
    oldIds: old,
    newIds: lst,
    oldArchetype: oldArchetype,
    newArchetype: newArchetype
  ))

proc emitSparseEntityCreated*(em: var EventManager, entity: SparseHandle) =
  em.sparseEntityCreated.trigger(SparseEntityCreatedEvent(
    entity: entity,
  ))

proc emitSparseEntityDestroyed*(em: var EventManager, entity: SparseHandle) =
  em.sparseEntityDestroyed.trigger(SparseEntityDestroyedEvent(
    entity: entity,
  ))

proc emitSparseComponentAdded*(em: var EventManager, entity: SparseHandle, componentIds: openArray[ComponentId]) =
  em.sparseComponentAdded.trigger(SparseComponentAddedEvent(
    entity: entity,
    componentIds: componentIds.toSeq
  ))

proc emitSparseComponentRemoved*(em: var EventManager, entity: SparseHandle, componentIds: openArray[ComponentId]) =
  em.sparseComponentRemoved.trigger(SparseComponentRemovedEvent(
    entity: entity,
    componentIds: componentIds.toSeq
  ))

proc emitDensified*(em: var EventManager, oldSparse: SparseHandle,
                   newDense: DenseHandle) =
  em.densifiedEvent.trigger(DensifiedEvent(
    oldSparse: oldSparse,
    newDense: newDense,
  ))

proc emitSparsified*(em: var EventManager, oldDense: DenseHandle,
                    newSparse: SparseHandle) =
  em.sparsifiedEvent.trigger(SparsifiedEvent(
    oldDense: oldDense,
    newSparse: newSparse,
  ))

proc emitArchetypeCreated*(em: var EventManager, archetypeId: ArchetypeId,
                          mask: ArchetypeMask, componentIds: seq[ComponentId]) =
  em.archetypeCreated.trigger(ArchetypeCreatedEvent(
    archetypeId: archetypeId,
    mask: mask,
    componentIds: componentIds
  ))
