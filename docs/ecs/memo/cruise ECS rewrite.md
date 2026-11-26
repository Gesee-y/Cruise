# Cruise ECS refactor

I thought that instead of trying to port Cruise entirely with all the macro and shits, we could instead simplify it, greatly.
I will change the API to be as simple and straight forward as possible

Instead of the old API with:

```
let e = w.createEntity(Position, Velocity)
```

To this new API:

```
let arch = w.getArchetype(toComponentId(Position), toComponentId(Velocity))
let e = w.createEntity(arch)
```
It add a "register" phase but we can do a trick:

Have an untyped `toComponentId` macro that generate specialized functions like `toComponentId(_: typedesc[Position]): int = 0` that gets selected afterward.
But it required to have the register in the ECSWorld, we will be forced to have some sort of dict, or return the component id to the user.
so we don't event need macro, just `$` the type then registering it
This is costly be the archetype API make it almost irrelevant, plus the `w.createEntity(Position, Velocity)` becomes just `w.createEntity([w.toComponentId(Position), w.toComponentId(Velocity)])` so we will also have the API for creating entity directly through component id (that can be stored by the user during registration), same with add/remove components
On Nimony it would be a just a macro plugin reading a json from the disk (as there is no compile time variable there)
This greatly simplify the ECS, allows to build sugar on top while not degrading performances
Through the type erased system, we can easily get rid of the function pointers in the registry to simply having a list of type erased components pool

Then once it's done we can make sugar macro whose that allows to have the old API but that just register components and manually fetch archetypes
It's way slower because it fetch archetype instead of being passed the archetype id directly.

## Add/remove components

Adding and removing components will be all around archetype migrations

There is only one API, getting to one archetype to another.
Add/remove is all about that, adding a component is migrating an entity to an another archetype

If using only the migration API with `fromArchetype` and `toArchetype` we pay nothing
Pretty cool

Plus since we heavily reduces macros with the new API we get better compile times and smaller builds
Through the byte level ops for type erasure, we get rid of function pointers and indirections that allows to keep high performances

## Queries

The query API will change, it will now become a typed API made of REAL ops, not macro:

we will have:

- `andq`
- `orq`
- `xorq`
- `notq`
- `modified`

Each of those build some sort of tree that represent the query, then when query time comes, we flatten it and make it filter it.
The benefits of this is that the runtime value components Cruise highlighted is totally possible! without any problem or additional things (like in the older API)

## Conclusions

All these changes while highly simplifying the ECS without degrading performances is the perfect fit for Cruise