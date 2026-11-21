# Adding type erasure to cruise through low level operations

Currently, Cruise ECS makes heavy uses of macros to avoid too much type erasure.
While this works it incurs a huge performance penality on compile types and makes the codes harder to debug and harder for Nim 3 to reason avout it.

So in order to fix that we will use low level byte operations to avoid type erasure and promote some macros back to `proc`.
For this we separate 2 things:

1. **The owning object**, that's the object owning the memory we use, the one that is excluded from the GC in the registering phase
2. **The representation during operations**, instead of having pointer and closures to do operations on components pool, we will just manipulate the object through it's representation in memory, and assume it's just a mere sequence of bytes.
This way we can manipulate it (add/remove/move data without closures nor macro)

So during operations we need an interface to manipulate it's data in a type-independent way.

