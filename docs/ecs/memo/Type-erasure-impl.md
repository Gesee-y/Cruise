# Adding type erasure to cruise through low level operations

Currently, Cruise ECS makes heavy uses of macros to avoid too much type erasure.
While this works it incurs a huge performance penality on compile types and makes the codes harder to debug and harder for Nim 3 to reason avout it.

So in order to fix that we will use low level byte operations to avoid type erasure and promote some macros back to `proc`.
For this we separate 2 things:

1. **The owning object**, that's the object owning the memory we use, the one that is excluded from the GC in the registering phase
2. **The representation during operations**, instead of having pointer and closures to do operations on components pool, we will just manipulate the object through it's representation in memory, and assume it's just a mere sequence of bytes.
This way we can manipulate it (add/remove/move data without closures nor macro)

So during operations we need an interface to manipulate it's data in a type-independent way.

The real proble is abour SoA structure

Since each field has his own array:

```
tuple[x: array[N, T1], y: array[N, T2], ...] 
```

So how can one make a representation of this efficiently ?
Let's first look at the informations we have:

1. the number of fields (easy take actually)
2. A way to reconstruct the tuple type (through our function `toSoATupleTy`)
3. Cast. Allowing us to switch from raw sequences of bytes to that type, with the correct format 
4. The layout of the type. It allows us to reconstruct the SoA layout of the type

Since the layour of the tuple is mostly:
`array[N, T1] array[N, T2] ...` so it can easily be computed with stride and offset

Now move operations should just operate on byte, then user facing ops should operate on the typed version.

So we will have a dichtomy:

```
type
  ESoAFragment = object
    typeLayout*: ObjectTypeLayout
    rawPointer*: pointer to the start of the tuple data
```

We can do the same with a new `EVecFragment`, except that raw pointer will now point to the start of seq (can even use `VSeq` for this one)
Then we will need unsafe.

The type layout is basically:

```
type
  ObjectTypeLayout = object
    nFields*: int
    size*: int # size of the object
    offsets:*: seq[int] # start offset of each of the fields in their positional order
```

Then we can have the almigthy:

```
type
  EFragmentArray = object
    kind: FragmentKind # To know which kind of array it is (SoA or Vec for now.)
    # It's fields are mostly pointer to those of the real Fragment array
```

Now we can define ops operating on raw sequences of bytes instead of relying on an unholy amount of macros

## Memory safety

In order to keep all that safe, we need to see how VSeq does it.
It make sure to zero the source on unsafe set to make it act as a move, an keeping internal counter right, it's parameters are sink so the object would have got destroyed anyways, and since we only accept `object` and `tuple`, it's pretty safe.

## Affected operation

We will use this new type erasue everytimes it's possible, reducing the huge amount of macros used in the code base.
Some function requires necessary information, so we will have 2 versions of functions:

1. the happy path: On this path we assume the functions has all the runtime informations necessary, for example the id of the archetype, and such kind of informations that requires some slow lookup

2. The provider path: On this path, given the version of Nim, we are free to implement it as we see fit. Maybe with macro, maybe with a simple function, the goal is to keep the same user facing API but with the same performances

Maybe we can et back the old API where we fetch archetypes and use it as keys for operation like instead of `w.createEntity(Pos, Vel)` (which is a cool syntax we can try to keep), we can also have `w.createEntity(posVelArchetype)` which easily reduces 