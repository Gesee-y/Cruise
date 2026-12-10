# CVM IR (CIR)

CVM translates Nimony's NIF tree into its own intermediate representation,
called CIR. This document describes the node payloads and the ordered
`CIRNode.args` layouts produced by `toIR` and by the semantic/rewriter passes.
`CIRNode.src` (the source `LineInfo`) is present on every node but is omitted
from the grammar below.

## Notation

The notation is EBNF-like; it describes child nodes, not Nim source syntax:

```text
A ::= B | C       one of the alternatives
X?                zero or one X (optional)
X*                zero or more X
X+                one or more X
[]                no children
```

`Node[a, b]` means a node of that kind whose `args` are exactly `a`, then `b`.
Names such as `Expr`, `Stmt`, `Sym`, `Type`, and `Branch` are grammar
placeholders for CIR nodes, not additional `CIRNodeKind` values. Unless noted,
children are stored in `args` in the order shown.

Some node kinds use dedicated fields instead of `args`:

```text
Sym(name, symId)       cnkSym; symId may be SymId(0) for synthetic symbols
RSym(name, tid)        cnkRSym; tid is the resolved type-instance id
IntLit(intVal)         cnkIntLit
UIntLit(uintVal)       cnkUintLit
FloatLit(floatVal)     cnkFloatLit
CharLit(charVal)       cnkCharLit
BoolLit(boolVal)       cnkBoolLit
```

`Sym` and `RSym` have no `args`. Every other active node below stores its
children in `args`. During semantic resolution, a callee/operator `Sym` may be
replaced with an `RSym`.

## Node layouts

### Leaves, expressions, and declarations

| Node kind | `args` or payload | Meaning / construction |
|---|---|---|
| `cnkNone` | `[]` | Zero/default enum value; sentinel, not a normal source node. |
| `cnkEmpty` | `[]` | Missing expression/argument. Also used for compile-time-only `setShaderType` calls. |
| `cnkSym` | `Sym(name, symId)` | Unresolved/source symbol. |
| `cnkRSym` | `RSym(name, tid)` | Resolved symbol, commonly a function or operator. |
| `cnkSymDef` | `[Sym(name), Sym(type)]` | Symbol definition: name followed by its declared type. |
| `cnkIntLit` | `IntLit(intVal)` | Signed integer literal. |
| `cnkUintLit` | `UIntLit(uintVal)` | Unsigned integer literal. |
| `cnkFloatLit` | `FloatLit(floatVal)` | Floating-point literal. |
| `cnkCharLit` | `CharLit(charVal)` | Character literal. |
| `cnkBoolLit` | `BoolLit(boolVal)` | Boolean literal. |
| `cnkInfix` | `[Sym(op) \| RSym(op), Expr, Expr]` | Binary/infix operation; includes arithmetic, comparison, logical, and user-defined infix operators. |
| `cnkPrefix` | `[Sym(op) \| RSym(op), Expr]` | Prefix operation such as negation or `not`. |
| `cnkCall` | `[Sym(name) \| RSym(name), Expr*]` | Ordinary call; first child is the callee and the rest are arguments. |
| `cnkDotExpr` | `[Expr, Sym(field)]` | Field/member access. A multi-field path is nested `cnkDotExpr` nodes. |
| `cnkArrAt` | `[Expr(container), Expr(index)]` | Read `container[index]`; the NIF `[]` callee is omitted. |
| `cnkArrAsgnAt` | `[Expr(container), Expr(index), Expr(value)]` | Write `container[index] = value`; the NIF `[]=` callee is omitted. |
| `cnkAsgn` | `[Sym(lhs), Expr(rhs)]` | Simple assignment. Indexed writes use `cnkArrAsgnAt`. |
| `cnkObjConstr` | `[Sym(type), Kv*]` | Object constructor: type followed by field initializers. |
| `cnkKv` | `[Sym(field), Expr(value)]` | One object-constructor field/value pair. |
| `cnkVarTy` | `[SymDef, Expr?]` | Variable/let/result declaration. Ordinary declarations keep an initializer slot, using `cnkEmpty` when absent; the generated `for` loop variable has only the `SymDef` child. |
| `cnkFma` | `[Expr(lhs), Expr(rhs), Expr(addend)]` | `fma(lhs, rhs, addend)`; introduced by the rewriter, not directly by NIF conversion. |
| `cnkRsqrt` | `[Expr]` | Reciprocal square root; introduced by the rewriter. |
| `cnkConv` | `[Sym(targetType), Expr]` | Conversion node, also used to represent NIF literal suffixes. |

### Statements and control flow

| Node kind | `args` | Meaning / construction |
|---|---|---|
| `cnkStmtList` | `[Stmt*]` | Statement list. Also used as a list of case-label expressions. |
| `cnkSection` | `[Stmt*]` | Grouping node, including unpacked declarations and the loop-variable section of a `for`. |
| `cnkFuncDef` | `[Sym(name), Params, Sym(returnType), Stmt(body)]` | Function definition. A missing Nim return type is stored as `Sym("void")`. |
| `cnkParams` | `[Param*]` | Function parameters in declaration order. |
| `cnkIfStmt` | `[Branch*]` | Branches of an `if`; each branch is `cnkElifBranch` or `cnkElse`. |
| `cnkElifBranch` | `[Expr(condition), Stmt(body)]` | Conditional branch. |
| `cnkElse` | `[Stmt(body)]` | Unconditional final branch; also used for the NIF `else` of a `case`. |
| `cnkWhileStmt` | `[Expr(condition), Stmt(body)]` | While loop. |
| `cnkForStmt` | `[Section(loopVar), Infix(range), Stmt(body)]` | Range loop. `loopVar` contains one `cnkVarTy`; `range` is an infix node for `..` or `..<`. |
| `cnkReturnStmt` | `[Expr]` | Return value; a void return has `cnkEmpty` as its child. |
| `cnkBreakStmt` | `[]` | Break statement. |
| `cnkContinueStmt` | `[]` | Continue statement. |
| `cnkCaseStmt` | `[Expr(selector), CaseBranch+]` | Source `case`; branches are `cnkOfBranch` or `cnkElse`. The semantic pass lowers this to an `if` tree, introducing a temporary when needed. |
| `cnkOfBranch` | `[StmtList(CaseLabel*), Stmt?]` | `of` branch: labels followed by an optional body. |
| `cnkRange` | `[Expr(low), Expr(high)]` | Inclusive low/high label range inside an `of` branch. |

`CaseLabel ::= Expr | cnkRange[Expr, Expr]`. `cnkOfBranch`'s label-list node
is a `cnkStmtList`; individual values and ranges are its children.

### Shader metadata and transpilation markers

`ParamTag ::= [Sym(name), Sym(type)]` is the parameter form created by GPU
pragmas. `GlobalDecl ::= [SymDef, Expr]` is the declaration form created for
global variables; its initializer child can be `cnkEmpty`. The following nodes
can have either form only where stated:

| Node kind | Layout | Meaning |
|---|---|---|
| `cnkShaderName` | `[Sym(stringValue)]` | Shader output name from `setShaderName`. |
| `cnkTriggerGLSL33Transpilation` | `[]` | Transpilation marker for a `translateToGLSL*` call. |
| `cnkTriggerCLTranspilation` | `[]` | Transpilation marker for `translateToOpenCL`. |
| `cnkUniform` | `GlobalDecl` | Uniform global variable. A uniform parameter is diagnosed as invalid. |
| `cnkSSBO` | `ParamTag \| GlobalDecl` | SSBO parameter or global declaration. |
| `cnkTexture` | `ParamTag \| GlobalDecl` | Texture parameter or global declaration. |
| `cnkGlobalIndex` | `ParamTag \| GlobalDecl` | Global-index parameter or declaration. Only one is accepted. |
| `cnkFragmentOutput` | `ParamTag` | Fragment output parameter. |
| `cnkVertexOutput` | `ParamTag` | Vertex output parameter. |
| `cnkVertexVarying` | `ParamTag` | Vertex varying parameter. |
| `cnkVertexInput` | `ParamTag` | Vertex input parameter. |
| `cnkFragmentInput` | `ParamTag` | Fragment input parameter. |

## Pass-introduced shapes

- `toIR` turns NIF `[]` and `[]=` calls into `cnkArrAt` and `cnkArrAsgnAt`;
  it turns `setShaderName` into `cnkShaderName`, `setShaderType` into
  `cnkEmpty`, and transpilation helpers into zero-argument trigger nodes.
- NIF `case` ranges become `cnkRange` nodes within `cnkOfBranch` label lists.
  The semantic pass lowers `cnkCaseStmt` to `cnkIfStmt`; a non-symbol selector
  is first stored in a generated `cnkVarTy`.
- The semantic pass resolves call/operator symbols to `cnkRSym`.
- The rewriter can introduce `cnkFma` and `cnkRsqrt`.

## Declared but not currently emitted by `toIR`

These kinds are present in `CIRNodeKind`; some are referenced by downstream
switches, but the current `toIR` implementation has no producer for them. Their
child layout is therefore not specified by the active NIF-to-CIR grammar:

```text
cnkDecl, cnkFuncSig, cnkBracketExpr, cnkBuffer, cnkSampler, cnkImage,
cnkArray, cnkHiddenDeref, cnkPar, cnkCast, cnkBracket, cnkTypeEqv,
cnkConstDef, cnkTypeDef, cnkIdentDef, cnkDefaultBranch,
cnkHiddenStdConv, cnkHiddenSubConv, cnkHiddenCallConv, cnkStmtListExpr,
cnkDiscardStmt, cnkWritOnly, cnkReadOnly, cnkLocalIndex, cnkLocalSize
```

In particular, NIF `discard` statements are currently ignored by `toIR`;
`cnkDiscardStmt` exists in the enum but is not produced there.
