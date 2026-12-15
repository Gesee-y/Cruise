# CVM Rewrite

Ok, CVM was the real first time I made an actually usable compiler so it has so much quirks and patch coming from my initial inexperience.
But now, since I already got a bit more better at this, I can actually redesign it to make it way better.

The new design goal are the following:

1. Validate the whole compiler through static contracts
2. Clearly separate responsability (no more TypeCache having liveness informations)
3. Reorder phases and put the rewrite before sem
4. Have cleaner global symbol state and accesors functions

With these in mind, the design can only be cleaner.
I don't need to rewrite everything from scratch, just implement each part then patch bugs like my life depends on it.

I find the `ir.nim` pretty well written, we just need it to fill a global symbol table and we are good

Nimony's prover can't express structural invariants so, we will need a tons of accessors. Why ? Because they can locally be proven and the caller can be safe that the result is valid.

Then `sem` doing hoisting is also a bit quirky, we can properly make the rewrite pass do it, afterall it's his job.

Then we need to cleanup the type cache and we could also make it throw more errors so invalid state are catched even faster.

So this should be a pretty quick rewrite that will really increase the compiler robustness, hopefully I don't frie in between.

Also I forgot.
We should be able to bootstrap at the end of this rewrite.
What does it mean ? That the interpreter should be built with CVM. That's actually crazy as VM specialization requires macro but hey, we can just go one abstraction higher and just generate the program that will generate the VM (through templates not macros)

but that's compile time sadly, well I will figure it out I guess.
