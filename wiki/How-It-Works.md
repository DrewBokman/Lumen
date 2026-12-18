# 🛠️ How It Works

This page walks through Lumen's internals: how source text becomes something
Luau can run, and the tricks that make it fast while keeping native Luau's
behaviour. It goes down to frame layouts, opcodes and stack walks. Every
snippet is taken from, or closely follows, the code in
[`src/`](https://github.com/DrewBokman/Lumen/tree/main/src).

> [!NOTE]
> Line counts and names refer to the hand-written sources in `src/`. The
> modules in `dist/` are generated from them by `tools/build.luau`.

**Contents**

1. [The big picture](#the-big-picture)
2. [Lexer](#1-lexer)
3. [Parser and name resolution](#2-parser-and-name-resolution)
4. [The syntax tree](#3-the-syntax-tree)
5. [The closure compiler (Lumen, LumenLite)](#4-the-closure-compiler-lumen-lumenlite)
6. [Calls, entry points and stack depth](#5-calls-entry-points-and-stack-depth)
7. [Runtime error locations](#6-runtime-error-locations)
8. [Lumen bytecode](#7-lumen-bytecode)
9. [The Luau bytecode compiler (LumenLuau)](#8-the-luau-bytecode-compiler-lumenluau)
10. [LumenVM](#9-lumenvm)
11. [The sandbox](#10-the-sandbox)
12. [The build](#11-the-build)
13. [Design trade-offs](#12-design-trade-offs)

---

## The big picture

```mermaid
flowchart LR
    S[/Source text/] --> LX[Lexer<br/><i>3 parallel arrays</i>]
    LX --> P[Parser<br/><i>resolves every name</i>]
    P -->|resolved syntax tree| SPLIT{ }

    SPLIT --> ENC[Lumen bytecode<br/>encoder / decoder]
    ENC --> CC
    SPLIT --> CC[Closure compiler]
    CC --> RUN1([🌟 Lumen / LumenLite<br/>tree of specialised closures])

    SPLIT --> LBC[Luau bytecode compiler<br/><i>register allocation, -O1</i>]
    LBC -->|Luau bytecode v6| VM
    EXT[/luau-compile, Lune,<br/>luau_compile/] -.->|Luau bytecode v3–14| VM
    VM[LumenVM<br/>verify → lazy translate] --> RUN2([🧱 LumenLuau / ⚙️ LumenVM<br/>instruction closures, blocks, regions])
```

| File | Lines | What it holds |
|---|---:|---|
| `src/Lumen.luau` | ~7,700 | Lexer, parser, closure compiler, default environment, Lumen bytecode, public API |
| `src/LuauBytecode.luau` | ~1,900 | Syntax tree → Luau bytecode (only in LumenLuau) |
| `src/LumenVM.luau` | ~2,500 | Luau bytecode reader, verifier, translator, runtime |
| `src/Sandbox.luau` | ~1,300 | `getfenv`/`setfenv`/`error`/`debug` stand-ins, limiters and option reading, shared by both engines |

The core idea is the same in both engines: **do all the decoding once, ahead
of time, and leave Luau with nothing but closure calls at run time.** A
classic Lua-in-Lua VM like FiOne reads an instruction, decodes its operands
and dispatches on its opcode, over and over, while the script runs. Lumen
does that work when the script loads.

---

## 1. Lexer

`lex(src, chunkName)` makes a single pass over the source and returns
**three parallel arrays** rather than an array of token tables:

```lua
local K, V, L = lex(src, chunkName)
-- K[i]  kind:  "name", "number", "string", "eof", "interpBegin" | "interpMid" | "interpEnd",
--              or the keyword / symbol itself ("local", "+=", "...")
-- V[i]  value: the name, the number, the decoded string
-- L[i]  line number
```

Parallel arrays avoid allocating a table per token, and the parser reads
`K[p]` with a single index.

- **Symbols** use longest match, from three lookup tables: `SYMBOLS3`
  (`...`, `..=`, `//=`), `SYMBOLS2` (`==`, `~=`, `<=`, `>=`, `..`, `//`, the
  compound assignments, `->`, `::`) and `SYMBOLS1`.
- **Keywords** are the 21 Lua 5.1 reserved words. `continue` is *not* one: it
  is contextual (see below), as in Luau.
- **Numbers** accept `0x`, `0b`, `_` separators, exponents and fractions.
- **Strings** decode `\n \t \r \a \b \f \v \\ \" \' \``, decimal `\ddd`, `\xXX`,
  `\u{XXXX}` (encoded as UTF-8, by hand when there is no `utf8` library), `\z`
  (skips the whitespace that follows), and long brackets `[==[ ... ]==]`.
- **String interpolation** `` `a {b} c` `` is split into `interpBegin`,
  `interpMid` and `interpEnd` tokens around the embedded expressions. The
  lexer keeps a brace-depth stack, so `` `{ {1} }` `` nests correctly.

---

## 2. Parser and name resolution

`parse(src, chunkName)` is a recursive-descent parser. Binary expressions use
**precedence climbing**, with the binding powers of the Lua 5.1 reference
parser:

```lua
local BINARY_PRIORITY = {          -- { left, right }
    ["or"] = { 1, 1 },  ["and"] = { 2, 2 },
    ["<"] = { 3, 3 },  [">"] = { 3, 3 },  ["<="] = { 3, 3 },  ...
    [".."] = { 5, 4 },             -- right associative
    ["+"] = { 6, 6 },  ["-"] = { 6, 6 },
    ["*"] = { 7, 7 },  ["/"] = { 7, 7 },  ["//"] = { 7, 7 },  ["%"] = { 7, 7 },
    ["^"] = { 10, 9 },             -- right associative
}
local UNARY_PRIORITY = 8
```

### Names are resolved while parsing

The parser keeps a **function state** (`fs`) for each function it is inside:

```lua
fs = {
    parent = fs,
    active = {},       -- locals in scope, innermost last
    nactive = 0,
    maxSlot = FIRST_SLOT_OFFSET,
    upvals = {},       -- { fromParentLocal = bool, index = number }
    upvalLookup = {},
    isVararg = false,
    loops = 0,         -- for break / continue
}
```

Every identifier becomes one of three node kinds as soon as it is parsed:

| Node | Meaning | At run time |
|---|---|---|
| `LocalVar { var }` | a local of this function, with a fixed **frame slot** | `r[slot]` |
| `Upvalue { index }` | a local of an enclosing function | `r[1][index]` |
| `Global { name }` | anything else | `r[1][envIndex][name]` |

When a name is found in an enclosing function, the parser adds an upvalue
descriptor to **every function in between** and sets `var.captured = true`
on the original local. That flag drives the most important decision in the
compiler: a local that is never captured lives directly in a frame slot, and
one that is captured lives in a shared box (see [§4](#captured-locals-live-in-boxes)).

### Matching Luau's parser

- **Error messages** use Luau's wording and positions:
  `'end' expected (to close 'if' at line 1) near '<eof>'`. The
  "to close" part is left out when the opener is on the same line, as Luau
  does.
- **Nesting limit:** native Luau refuses code nested more than 1,000 levels
  deep. The parser counts depth the same way (statements, expressions,
  binary operators, suffix chains) and fails with Luau's own message:
  *"Exceeded allowed recursion depth; simplify your expression to make the
  code compile"*.
- **`continue`** is a keyword only at the start of a statement and only when
  the next token is not one of `= ( . [ : , {`, a string or a compound
  assignment. So `continue = 5` and `continue()` still work.
- **`break`/`continue` outside a loop** are syntax errors (`fs.loops`).
- **Types** (annotations, `type`/`export type`, generics and their
  defaults, `::` casts, function types, unions, intersections, optionals,
  singletons, packs, `typeof(...)`, `read`/`write` properties and
  `type function`) are parsed by `parseType` and **discarded**, as Roblox
  does when it runs a script.
- **Attributes** (`@native`, `@checked`, `@[...]` lists) are parsed and
  ignored.

---

## 3. The syntax tree

Nodes are plain tables with a kind `k`. The full list, with the fields of
each, is `NODE_KINDS` in `src/Lumen.luau`. It doubles as the schema for
[Lumen bytecode](#7-lumen-bytecode):

| Expressions | Statements |
|---|---|
| `Const` `LocalVar` `Upvalue` `Global` | `Local` `LocalFunction` |
| `Index` `Call` `Method` `Vararg` | `Assign` `CompoundAssign` `CallStatement` |
| `Function` `Paren` `Binary` `Unary` | `Do` `While` `Repeat` `If` |
| `Table` `IfExpr` `Interpolated` | `NumericFor` `GenericFor` `Return` `Break` `Continue` |

Nodes that can fail at run time (`Index`, `Call`, `Method`, `Binary`,
`Unary`, and every statement) carry a `line`, so errors can name it.

---

## 4. The closure compiler (Lumen, LumenLite)

`newCompiler(chunkName)` returns `compileFunction(proto)`. Each syntax-tree
node compiles to a **Luau closure** that takes the running function's frame
`r`:

- `compileExpr(node)` returns `f(r) → value`;
- `compileMulti(node)` returns `f(r) → ...` for calls and `...`;
- `compileStatement(node)` returns `f(r) → signal`.

### Frame layout

Every call of a script function gets **one table**, `r` ("registers"):

```text
r[1]   its upvalue table: shared boxes, then its environment
r[2]   its extra arguments (...), packed, or false
r[3]   the value(s) being returned (see "Control flow")
r[4…]  its locals, one fixed slot each
```

```lua
local UPVALUES, VARARGS, RESULT = 1, 2, 3
local FIRST_SLOT_OFFSET = 3
```

Arguments land directly in their slots, because the frame is built as
`{ upvalues, varargs, false, ... }`. Slots are reused when scopes end, as
registers are in real Luau, so the frame stays small.

### Captured locals live in boxes

A local that no closure captures is just `r[slot]`. A captured local that
something assigns to after its declaration holds a **box**, a one-element
table `{ value }`, and every closure that captures it holds the same box.

A captured local that nothing assigns to again (most of them: local
functions, required modules, parameters, loop variables) needs no box. The
closure takes a copy of the value when it is created, since the value can
never change. That saves an allocation where the local is declared and an
index every time it is read. A local function that refers to itself is the
exception: it is captured before it has its value, so it keeps a box. A
local that is a constant, such as `local Scale = 3`, is simply read as `3`.

Declaring a captured local always creates a **new** box. Because a loop body
re-declares its locals on every iteration, each iteration gets its own
variable, which is the semantics closures need:

```lua
local fns = {}
for i = 1, 3 do
    fns[i] = function() return i end   -- three boxes, three different i's
end
```

Captured parameters are boxed on entry: `r[slot] = { r[slot] }`.

### Per-instance upvalue tables carry the environment

When a `Function` node runs, it builds the new function's upvalue table from
its parent's frame:

```lua
local upvalues = create(myEnvIndex)
for i = 1, upvalueCount do
    if fromParentLocal[i] then
        upvalues[i] = parent[sourceIndex[i]]            -- a box in the parent's frame
    else
        upvalues[i] = parent[UPVALUES][sourceIndex[i]]  -- one of the parent's own upvalues
    end
end
upvalues[myEnvIndex] = parent[UPVALUES][parentEnvIndex] -- inherit the environment
```

The environment sits **just after the upvalue boxes**, in the function
instance's own table. That is how `setfenv(f, env)` can change one function,
even while it is running, and how functions created afterwards inherit the
change, exactly as in native Luau. A global read compiles to:

```lua
return function(r)
    return r[UPVALUES][ei][name]
end
```

### Specialisation: one closure per shape

A naive tree-walker makes one closure call per node. Lumen recognises common
**shapes** and emits one closure for the whole shape, reading plain locals
from the frame and inlining constants.

| Source | Naive | Lumen |
|---|---|---|
| `i % 7` | `mod(local(r), const(r))`: 3 calls | `function(r) return r[s] % 7 end`: 1 call |
| `s = s + v` | assign → add → local, local: 4 calls | one closure, read-add-store |
| `t[i]` (plain locals) | index → local, local | `r[ts][r[ks]]` |
| `print(x)` | call → global, local | global read and call in one closure |
| `lib.f(x)` | call → index → local, const | field read and call in one closure |
| `local x = f(a, b)` | local → call → … | the call is made inside the declaration closure |
| `if n <= 10 then` | if → compare → local, const | the test is inlined into the `if` closure |

Some of the specialisations:

- **Binary operators** are specialised on their operands: local∘local,
  local∘constant, constant∘local, and so on, for every arithmetic and
  comparison operator.
- **Calls** are specialised by argument count (0–3 and more), so the common
  cases never build an argument table. When the last argument is a call or
  `...`, Luau spreads it naturally because it is in last position.
- **A call as an operand** (`fib(n - 1) + fib(n - 2)`) is made inside the
  operator's closure, which saves both a closure call and a Luau stack frame.
- **Multiple assignment** to plain locals (`local a, b = f()`, `a, b = b, a`)
  stores straight into frame slots without building a table, for up to six
  values.
- **Method calls** respect Luau's evaluation order: arguments are evaluated
  *before* the method is looked up, so `missing:method(f())` calls `f` and
  then fails, as natively.

### Concatenation chains

Native Luau evaluates every part of `a .. b .. c .. d` left to right, then
joins them **in one step, from the right**. Joining pair by pair would copy
each partial string again, which costs O(n²) in the chain's length. Lumen
flattens the chain:

```lua
-- up to 6 parts: one closure, joined by Luau in one step
return function(r) return a(r) .. b(r) .. c(r) .. d(r) end
-- up to 48: the 6th part is a closure for the rest of the chain
-- longer: table.concat when every part is a string or number,
--         otherwise pair by pair from the right (keeps __concat semantics)
```

An error in the chain is reported on the line of its **last** part, as
native Luau does.

### Table constructors and iteration order

`pairs` and `next` visit keys in an order that depends on the hash part's
**capacity**. A table built by `{ a = 1, b = 2 }` in native Luau starts with
exactly the capacity its constructor needs. Lumen reproduces this: it builds
a template with that capacity (`sizedTable(arrayCount, hashCount)`, rounded
up to a power of two as Luau does), then clears it. Each evaluation of the
constructor `table.clone`s the template, which copies the capacity. So
iteration order matches native Luau, which some scripts (and obfuscators)
rely on, and the table never regrows while it is filled.

### Control flow: statements return signals

Each statement closure returns `nil` ("carry on") or a signal:

```lua
local BREAK, CONTINUE, RETURN_ONE, RETURN_MANY = 1, 2, 3, 4
```

A block runs its statements in order and passes any signal outward. Loops
consume `BREAK` and `CONTINUE`. A `return` stores its value(s) in `r[3]`
(`RESULT`) and returns `RETURN_ONE` or `RETURN_MANY`. The function's body
then returns `r[3]`, or `unpack(r[3], 1, r[3].n)`.

There are no exceptions or coroutines for control flow, only integer
compares.

### Tail shapes

The end of a function is special-cased, because it is where recursion
happens:

- A final `return <expr>` is returned **directly** by the function body.
- A final `if c then return a else return b end` is evaluated directly
  too, with no result table.
- A block ending in `return <expr>` evaluates the expression itself instead
  of calling a separate return closure.

Each of these removes a Luau stack frame from every recursive call, which is
why [recursion depth](Limits#recursion-depth) is about 10,000 rather than
half that.

### Decision trees

An `if` / `elseif` chain whose conditions all compare **the same plain
local with constants**, with nothing running between the tests (the typical
shape of an opcode switch in an obfuscated script):

```lua
if op <= 40 then
    if op <= 20 then A else B end
elseif op <= 60 then C else D end
```

compiles to **one closure** that walks the tree for a given value the first
time and **remembers the leaf**. Later runs with the same value cost one
table lookup, however deep the tree is.

---

## 5. Calls, entry points and stack depth

Every script function is a Luau closure called `entry`. It has two paths:

```lua
local function entry(...)
    if CALLEE == entry or SITES[info(2, "f")] ~= nil then
        -- Called from inside the script: run the body directly.
        CALLEE = nil
        local r = { upvalues, varargs, false, ... }
        ...                                   -- statements, tail
    end
    if (...) == INFO_SENTINEL then return shortName, definedLine, paramCount, isVararg, chunkName end
    if (...) == ENV_SENTINEL  then ... return upvalues[myEnvIndex] end
    return protect(run, ...)                  -- called from outside: xpcall
end
```

- **Script → script calls** set the global `CALLEE` to the function just
  before calling it. The callee checks `CALLEE == entry`, which is cheaper
  than asking `debug.info` who called it, and runs its body directly. The
  body is written out inside `entry` rather than called, to save a Luau
  stack frame on every script call.
- **Host → script calls** (your code, `pcall`, `task.spawn`, events, the
  script's own callbacks) go through `protect`, which runs the body under
  `xpcall(run, locateError, ...)` so errors can be rewritten (see
  [§6](#6-runtime-error-locations)).
- **Sentinels**: the stand-ins ask a function about itself by calling it
  with `INFO_SENTINEL` or `ENV_SENTINEL`, private tables scripts can never
  get hold of. This means no per-function metadata table is needed. A
  script function is recognised by **the line its closure was defined on**
  (`debug.info(fn, "l") == ENTRY_LINE`), which is cached per function.

A script call therefore costs **two Luau stack frames**: the closure making
the call, and `entry`. Native Luau uses one, which explains the ~10,000
recursion limit against native's ~20,000.

---

## 6. Runtime error locations

An error raised inside a Lumen closure would normally read
`Lumen:1234: attempt to index nil with 'x'`, which names the module instead of
the script. Lumen fixes this **without slowing the hot path at all**.

1. At compile time, every closure is recorded in a weak-keyed table:
   `SITES[closure] = "ChunkName:line"`. That costs nothing at run time.
2. When an error escapes to `protect`'s `xpcall`, the handler
   `locateError` runs **before the stack unwinds**. It walks up with
   `debug.info(level, "f")` to the innermost closure found in `SITES`.
3. It replaces the module's `Lumen:1234:` prefix with that site's
   `[string "MyScript"]:12:`.

```lua
local function locateError(message)
    ...
    local level = 2
    while true do
        local fn = info(level, "f")
        if fn == nil then return message end
        local site = SITES[fn]
        if site and site ~= true then
            lastErrorLine = siteLine(site)
            return site .. ": " .. sub(message, prefixEnd + 1)
        end
        level += 1
    end
end
```

Because the **innermost** node is compiled first and recorded first, the
reported line is that of the operator, index or call that actually failed,
not of the enclosing statement. Errors that are not strings, or that don't
carry the module's prefix (`error({})`, `error("x", 0)`), pass through
untouched.

**Dead coroutines.** Native Luau keeps a dead thread's frames for
`debug.traceback(co)` and `debug.info(co, ...)`. Lumen's frames unwind to the
outermost script call first, so when `locateError` sees that nothing on the
thread will catch the error, it saves the frames (names, sources and lines,
with the functions in a weak-valued table) in `DEAD_FRAMES[thread]`.

---

## 7. Lumen bytecode

*(Lumen only; LumenLite leaves this section out.)*

Lumen bytecode is the **resolved syntax tree, serialized**. Loading it skips
the lexer and parser and goes straight to the closure compiler.

```text
"\27LSB"                    signature
varint   version            BYTECODE_VERSION = 3
varint   string count
         { varint length, bytes } × count
node     the main function
```

- Every integer is an **unsigned LEB128 varint** (7 bits per byte, high bit
  means "more").
- Strings are **interned** in one table and written as an index (0 = nil).
- A node is its kind number (its index in `NODE_KINDS`) followed by its
  fields, in the order `NODE_KINDS` lists them. Kind 0 means "no node".
- A local is written as `slot * 2 + (captured and 1 or 0)`, one varint.
- Constants are tagged: `nil`, `false`, `true`, non-negative integers and
  negative integers as varints (below 2^53, never `-0`), every other number
  as a little-endian 8-byte double, and strings as a string-table index.

`Lumen.fromBytecode` validates as it reads: a bad signature, a version
mismatch, an unknown node kind or a truncated stream becomes `nil, message`.
The decoder runs under `pcall`, and building closures from a hand-made tree
is protected too, so damaged bytecode cannot crash later.

> [!IMPORTANT]
> Changing a node's fields changes the format. `BYTECODE_VERSION` must be
> increased whenever `NODE_KINDS` changes.

---

## 8. The Luau bytecode compiler (LumenLuau)

`src/LuauBytecode.luau` compiles Lumen's syntax tree to **real Luau
bytecode, version 6** (types version 1), matching what Luau's compiler emits
at **`-O1`**. The output loads in native `luau_load`, Lune's `luau.load` and
LumenVM.

### Pass 1: `analyze`

A walk over the whole tree that records, for every local:

- `written`: whether it is assigned after its declaration;
- `functionDepth`, `loopDepth`: where it is declared;
- `init`: the function or expression it starts as.

For every function it records the locals its upvalues refer to. It also
notes whether the script names `getfenv` or `setfenv` anywhere: if so,
imports and closure sharing are turned off, as Luau does, because the
environment can change under them.

### Pass 2: code generation

**Registers.** Each function gets up to **255** registers. Locals take the
lowest registers, in declaration order. Temporaries are allocated above the
innermost local and released after each statement. Expressions are compiled
*into a target register*, so `a + b + c` and `t.x.y.z` reuse one temporary
however long they are. Going over 255 fails with
`chunk:line: Out of registers when trying to allocate …`, as natively.

**Upvalue capture**, as Luau does it:

| Capture | When | Meaning |
|---|---|---|
| `CAPTURE_VAL` | the local is never written after its declaration | copy the value |
| `CAPTURE_REF` | the local is reassigned | reference the register; `CLOSEUPVALS` closes it when the scope ends |
| `CAPTURE_UPVAL` | it is already an upvalue of this function | pass it on |

Luau's `RETURN` leaves upvalues open, so every by-reference local is closed
before a return.

**Closure sharing (`DUPCLOSURE`).** A function expression whose upvalues all
keep their values, and are top-level locals outside loops (or functions that
are themselves shared), is created **once** and reused, so `f == g` comes
out as it does natively. Cycles are guarded against.

**Constant folding.** A local that is never reassigned and starts as a
constant *is* that constant. Arithmetic on numbers, `..` on strings, unary
`-` and `not` on constants are computed at compile time, using Luau's own
operators, so the results are exactly what the script would get. Only
operations that cannot fail are folded.

**Imports (`GETIMPORT`).** `print`, `math.floor` and `a.b.c` (up to three
names) become a single `GETIMPORT` with the packed import id in its AUX
word:

```text
aux = count << 30 | k1 << 20 | k2 << 10 | k3
```

**Instruction encoding.**

```lua
-- ABC:  op | A << 8 | B << 16 | C << 24
-- AD:   op | A << 8 | (D & 0xffff) << 16     (D is signed 16-bit)
-- E:    op | E << 8                          (E is signed 24-bit, JUMPX)
```

Opcodes in `LOP_HAS_AUX` are followed by a 32-bit AUX word.

**Jumps** are emitted with offset 0 and patched once the target is known. A
jump farther than ±32,767 instructions is rewritten at the end, as Luau
does: an unconditional jump becomes `JUMPX` (24-bit offset), and a
conditional one jumps to a `JUMPX` placed right after it, which the
following instruction steps over.

**Evaluation order** matches Luau's: the targets of an assignment are
evaluated, then the values, then the stores. A local assigned in the same
statement is never used as a table or key register that is read later.

**Line info** is written as Luau writes it: per span of `2^gapLog`
instructions, an absolute base line, then one byte per instruction for its
offset from that base. Debug info (local names) is not written.

`FASTCALL` instructions are **not** emitted: they only matter to Luau's
native interpreter, and LumenVM runs builtins at full speed anyway.

---

## 9. LumenVM

LumenVM runs any Luau bytecode from version 3 to 14, at any optimization and
debug level.

### Loading

`readBytecode` reads the string through the `buffer` library
(`readu8`, `readu32`, `readf64`, …): the string table, then every proto
(stack size, parameter count, vararg flag, upvalue count, instructions,
constants, child protos, line info, debug names), then the main proto.
Version 0 holds a compile error, which is returned as the error message.

### Verification

Every proto is checked by `verify` **at load time**, so bytecode loads or is
refused as a whole and never fails halfway through running:

- the instruction stream must not end in the middle of an AUX word;
- every jump (`D`, `E` and `LOADB`'s `C` offsets) must land **on the start
  of an instruction**, not on an AUX word and not outside the function;
- every `NEWCLOSURE`/`DUPCLOSURE` must name a real child proto and be
  followed by exactly that child's number of `CAPTURE` instructions, with
  valid kinds and in-range register or upvalue indexes;
- every `CAPTURE` must belong to a closure instruction;
- `GETUPVAL`/`SETUPVAL` must name an existing upvalue;
- the last instruction must be `RETURN` or an unconditional jump;
- `NATIVECALL` and the experimental class opcodes are refused.

`markBoxes` then decides, for the whole program, which upvalues of each
function are **boxes** and which are plain values (see below).

### Frame layout

A call's registers live in one table `s`. Register `r` is `s[r + 5]`:

```text
s[1]  closure record: upvalues, then the environment
s[2]  extra arguments of a vararg function (packed), or nil
s[3]  "top": last slot filled by a multi-value call or ...
s[4]  open upvalue boxes of this call (register → box), or false
s[5…] registers 0, 1, 2, …
```

Each frame is a `table.clone` of a **pre-sized template** (`p.frame`), which
is cheaper than letting a table grow.

**Upvalues.** Upvalues captured by value, which is most of them, are stored
as plain values in the closure record. Upvalues captured by reference are
**boxes** `{ table, index }`: while the local is alive the box points into
the frame (`{ s, r + 5 }`), and `CLOSEUPVALS` moves the value into a
one-slot table of its own:

```lua
fn = function(s)
    local open = s[4]
    if open then
        for index, box in open do
            if index >= ra then
                box[1] = { s[index] }
                box[2] = 1
                open[index] = nil
            end
        end
    end
    return nxt
end
```

### Translation: instructions become closures, lazily

`translate(p)` runs the **first time** a function is called, not at load
time, so a large script whose functions mostly don't run loads quickly.
Each instruction becomes a closure with its operands **baked in as
upvalues**, which returns the index of the next instruction:

```lua
-- ADD A B C
fn = function(s) s[ra] = s[rb] + s[rc] return nxt end
-- ADDK A B K
fn = function(s) s[ra] = s[rb] + kc return nxt end
-- GETIMPORT A K (two names)
fn = function(s) s[ra] = s[1][envIndex][k1][k2] return nxt end
```

`ra`, `rb`, `rc` already include the `+5` offset, and `nxt` is the
already-resolved next index. The function body is then a minimal dispatch
loop:

```lua
local pc = 1
repeat
    pc = ops[pc](s)
until pc < 0        -- a RETURN returns the negated first result slot
```

### Superinstructions

Common instruction pairs become a single closure:

| Pair | Source | Fused |
|---|---|---|
| `NAMECALL` + `CALL` | `obj:method(a, b)` | look up and call in one closure |
| `LOADN`/`LOADK` + `JUMPIF*` | `if i < 5 then` | load and compare in one closure |
| `GETTABLE` + `GETTABLEKS` | `t[i].x` | both indexes in one closure |
| constant + comparison | `x == "foo"` | the constant inlined in the test |

### Blocks and regions

Dispatching once per instruction would still cost a table index and a
closure call each. LumenVM builds two layers on top:

1. **Blocks.** A straight run of instructions (no jump lands inside it, and
   only its last one can branch) becomes one closure that calls them in
   turn, via `sequence(fns, from, to)`, which unrolls up to six calls per
   closure. **A call ends its block**, so a script call doesn't stack extra
   frames, which protects recursion depth.
2. **Regions.** Blocks are merged into the source's structure: sequences,
   `if/then`, `if/then/else` and loops. A region runs its blocks itself and
   returns where control goes after it, so an `if` or a loop runs without
   going back to the dispatch loop.
3. **Numeric `for` loops** are run in place by a single closure that keeps
   the index in a Luau local. This is safe because Luau's compiler never
   writes the loop's index register; if the script assigns the variable,
   the compiler copies it first.

The per-instruction closures are kept. Every index the dispatch loop can be
handed still works, and errors still name each instruction's own line via
`SITES`.

### Calls and errors

`newFunction(p, cl)` mirrors Lumen's `entry` (see [§5](#5-calls-entry-points-and-stack-depth)):
`CALL` sets `CALLEE` and the callee runs its dispatch loop directly, while
calls from outside go through `xpcall(entry, locateError, ...)`. Every
instruction closure is in `SITES` with its `"chunk:line"`, and error
rewriting works exactly as in [§6](#6-runtime-error-locations).

---

## 10. The sandbox

`src/Sandbox.luau` is shared by both engines: the build inlines it at
`--#include Sandbox.luau`. Each engine supplies the functions that know its
own stack layout (`frameKind`, `isScriptFunction`, `frameAtLevel`,
`collectFrames`, `findFrame`).

### The default environment

```lua
local DEFAULT_GLOBALS = { assert = assert, error = error, ..., game = game, task = task, ...,
    getfenv = getfenvStandIn(nil),   -- no access to host environments
    setfenv = setfenvStandIn(nil),
}
table.freeze(DEFAULT_GLOBALS)

local function newDefaultEnvironment()
    return setmetatable({}, { __index = DEFAULT_GLOBALS, __metatable = "The metatable is locked" })
end
```

Each script gets a fresh, empty table. Reads fall through to the frozen
`DEFAULT_GLOBALS` and writes land in the script's own table. Because the
fallback is frozen and the metatable locked, no script can change what the
next script sees. `_G` and `shared` are the host's, as in Roblox.

### Adopting your environment

When you pass an environment, `adoptEnvironment(env)` looks at four names,
`getfenv`, `setfenv`, `error` and `debug`. If the table holds the **real
built-in** (checked with `debug.info(fn, "s") == "[C]"` and its name), it is
swapped **inside the table** for its stand-in. For `debug`, a frozen copy is
made with `traceback` and `info` replaced. So `_G.getfenv` and code that walks
the environment find the right functions. Global reads of those four names
also go through `adapt(name, value)`, in case the script's environment
changes later.

### Stand-ins

| Stand-in | What it does differently |
|---|---|
| `getfenv(level \| fn)` | counts **script** stack levels (one per script call, as natively, not per Lumen closure); reads a script function's environment through `ENV_SENTINEL` |
| `setfenv(level \| fn, env)` | same, and writes the function instance's upvalue slot |
| `error(msg, level)` | prefixes `chunk:line:` of the script frame at `level` |
| `debug.traceback` | lists script frames with their names and lines, then host frames below them |
| `debug.info(level \| fn, opts)` | answers `s l n a f` for script functions from `INFO_SENTINEL` and the frame's current line |

**Counting levels.** `frameAtLevel` walks `debug.info(i, "f")` and
classifies each frame with `frameKind` (cached per function): an `entry`
(one script call), a `run` (a script call entered from outside, whose frames
up to its matching `entry` count as one), one of the module's own helpers
(skipped), or a host function (one level). This reproduces the levels a
script would see natively.

**No escape.** With the default environment, `getfenv`/`setfenv` given a
non-script function or level 0 raise an error instead of reaching the host's
environments. They are only forwarded to the real built-ins when your
environment holds them.

> [!WARNING]
> **Neither module names `getfenv` or `setfenv` as globals.** Doing so makes
> Luau mark the module's environment as unsafe and turn off fast built-in
> calls (`GETIMPORT` and `FASTCALL`) for the whole module. The stand-ins
> reach the real functions only as table fields.

### Execution limits

A limiter (`newLimiter`, in `Sandbox.luau`) is a frozen table holding its
state under the key `"LumenLimiter/1"`, the same in both engines, so one
limiter works with all four modules. An engine given one compiles a
**tick** into the load:

- **Lumen** puts a `Check` node first in every loop body and runs the tick on
  entry to every script function. A load without a limiter gets exactly the
  closures it got before limits existed: the check is added when the proto is
  loaded, never stored in the proto.
- **LumenVM** runs the tick first in every block that starts a function or
  that a jump goes back to. Every cycle through the code has such an edge, so
  every loop turn and call is checked without an extra Luau stack frame.

The tick only decrements a counter. When the slice of `checkEvery` ticks is
used up, `limitReached` looks at the step budget, `os.clock()`, `gcinfo()` and
`onCheck`, and grants the next slice. A stop sets `state.reason` and raises
the error value; every later tick raises it again, so the script's own
`pcall` cannot get past it. A script function called from the host returns
through `reraise`, which raises the stop there if the script caught it and
returned normally.

Options are read by `readOptions`, which lets the table take the chunk name's
place and refuses unknown keys, so a misspelt `limiter` is an error, not a
script without limits.

---

## 11. The build

`lune run tools/build` generates every module in `dist/` from `src/`:

| Output | Made from |
|---|---|
| `dist/lumen/Lumen.luau` | `src/Lumen.luau` with `--#include Sandbox.luau` replaced by the file |
| `dist/lumen/LumenLite.luau` | the same, with every `--#if FULL` … `--#end` section removed (the bytecode encoder, decoder and API), and its documentation adjusted (`LITE_TEXT`) |
| `dist/luau/LumenVM.luau` | `src/LumenVM.luau` with the sandbox included |
| `dist/luau/LumenLuau.luau` | Lumen.luau's header, lexer and parser (sections 1–2), then `LuauBytecode.luau`, with LumenVM inside, and a small API layer |

CI runs the build and fails if `dist/` would change, so the committed
modules are always the ones the sources produce.

### Repository layout

```text
dist/                the modules, ready to use
  lumen/               Lumen.luau, LumenLite.luau
  luau/                LumenLuau.luau, LumenVM.luau
src/                 the files edited by hand
  Lumen.luau           lexer, parser, closure compiler, Lumen bytecode
  LuauBytecode.luau    syntax tree to Luau bytecode
  LumenVM.luau         the Luau bytecode runner
  Sandbox.luau         getfenv, setfenv, error and debug stand-ins, limiters
tools/build.luau     makes dist/ from src/
tests/               conformance, malformed bytecode, limits, isolation, benchmarks, corpus
aftman.toml          the pinned Lune version
```

---

## 12. Design trade-offs

| Decision | Gain | Cost |
|---|---|---|
| Closures instead of a decode loop | about 5× faster than FiOne (2.7–11× by workload) | more memory per loaded script (one closure per node): 1,351 KB for a 1,050-line script, against 757 KB in LumenVM before it runs ([Performance](Performance#memory)) |
| Resolving names at parse time | locals are a single table index | none at run time; the bytecode stores slots |
| Boxing only captured locals | uncaptured locals cost one index | the parser must track `captured` across functions |
| Two Luau frames per script call | `xpcall` only at the host boundary, accurate errors | ~10,000-deep recursion vs native ~20,000 |
| `SITES` + stack walk for errors | zero run-time cost | a walk up the stack when an error is raised |
| Lazy translation in LumenVM | Luau bytecode loads ~2.5× faster than Lumen bytecode | the first call of each function pays for it, and its closures stay (2,170 KB once the 1,050-line script has run every function) |
| Registers in a table (LumenVM) | runs any Luau bytecode | ~1.5× slower than Lumen's direct slot reads |
| Pre-sized table templates | native `pairs` order, no regrowing | a template kept per constructor |

---

**Next:** [Performance](Performance) · [Limits](Limits) · [Contributing](Contributing)
