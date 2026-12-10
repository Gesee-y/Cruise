# CVM IR

In order to reduce the complexity of the compiler and make it easier to work with, CVM uses it's own IR (Intermediate Representation) called `CIR`.

Here we document the structure of the different node kind and constructs

- `cnkEmpty`: Used to represent a missing argument in a node (when that argument is optional)

- `cnkSym`: Have a string `name` and for variables, a `symId` which is necessary when we need to ask anything to nimony

- `cnkRSym`: Is a resolved symbol, used for function name, it has a string `name` and a int `tid` which is the Id of it's type instance

- `cnkSymDef`, args = `Sym Sym`: the first symbol is the name of the symbol getting definer and the 2nd one is the type.

- `cnkIntLit`: Represent an integer litteral, has an `intVal` field 

- `cnkFloatLit`: Represent a float litteral, has an `floatVal` field 

- `cnkCharLit`: Represent a char litteral, has an `charVal` field 

- `cnkBoolLit`: Represent a bool litteral, has an `boolVal` field 

- `cnkUintLit`: Represent an unsigned integer litteral, has an `uintVal` field 


