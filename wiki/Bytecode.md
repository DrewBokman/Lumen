# 📦 Bytecode

Bytecode lets you **compile once and load later**: in another session, on
another machine, or on a client. Lumen understands two formats, and this
page covers how to use each one and how each works, down to the byte.

**Contents:** [The two formats](#the-two-formats) · [Using Lumen bytecode](#using-lumen-bytecode) · [Using Luau bytecode](#using-luau-bytecode) · [Lumen bytecode, byte by byte](#lumen-bytecode-byte-by-byte) · [Luau bytecode, byte by byte](#luau-bytecode-byte-by-byte) · [How LumenVM loads Luau bytecode](#how-lumenvm-loads-luau-bytecode) · [Safety](#safety) · [Limits](#limits)

---

## The two formats

| | 🌟 Lumen bytecode | 🧱 Luau bytecode |
|---|---|---|
| **What it is** | Lumen's resolved syntax tree, serialized | the instruction format of Luau's own compiler |
| **Make it with** | `Lumen.toBytecode` | `LumenLuau.compile`, `luau-compile --binary`, Lune's `luau.compile` |
| **Load it with** | `Lumen` | `LumenLuau`, `LumenVM`, native `luau_load` |
| **Signature** | starts with `"\27LSB"` | starts with a version byte (3–14) |
| **Size** (1,050-line script) | **36 KB** | 52 KB |
| **Load time** (same script) | 13 ms | **5.3 ms** |
| **Memory a loaded copy keeps** | 1,351 KB from source | 757 KB, 2,170 KB once run |
| **Running speed** | fastest | about 1.5× slower |
| **Portable to other tools** | no | yes |

![Bar chart: getting the script ready. Lumen from source 23 ms, Lumen loading Lumen bytecode 13 ms, LumenLuau from source 45 ms, LumenLuau loading Luau bytecode 5.3 ms, Adonis from source 65 ms.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/ready.svg)

> [!NOTE]
> Bytecode only changes how long a script takes to **get ready**. It never
> changes how fast the script **runs**. Lumen runs a script at the same speed
> whether it compiled the source or loaded bytecode, and so does LumenLuau.

**Why the two formats trade off as they do:**

- **Lumen bytecode is smaller** because a syntax tree is a denser description
  of a program than register-machine instructions. `s = s + i % 7 * 2` is
  one tree with five leaves, but four or five instructions.
- **Luau bytecode loads faster** because it is flat: reading it is a loop
  over 32-bit words, and LumenVM prepares a function's closures only when the
  function is **first called**. Loading Lumen bytecode rebuilds the closure
  tree for the **whole** script up front.

---

## Using Lumen bytecode

```lua
local Lumen = require(path.to.Lumen)

-- Server: compile once
local bytecode, err = Lumen.toBytecode(source, "ClientCode")
remote:FireClient(player, bytecode)

-- Client: load it, which skips the lexer and parser
local fn, err = Lumen(bytecode, env)       -- recognised by its "\27LSB" signature
-- or explicitly:
local proto, err = Lumen.fromBytecode(bytecode)
local fn, err = Lumen.load(proto, env)
```

- `Lumen.toBytecode` accepts source **or** a proto from `Lumen.compile`.
- `Lumen(...)`, `Lumen.loadstring` and `Lumen.run` recognise bytecode
  automatically.
- A proto from `Lumen.fromBytecode` can be loaded many times with different
  environments, like one from `Lumen.compile`.
- The chunk name is stored inside the bytecode, so errors name the right
  script.
- LumenLite cannot read or write Lumen bytecode.

## Using Luau bytecode

```lua
local LumenLuau = require(path.to.LumenLuau)

local bytecode = assert(LumenLuau.compile(source, "MyScript"))
local fn, err = LumenLuau(bytecode, env, "MyScript")   -- or LumenLuau.load / LumenVM
```

From outside the game:

```sh
luau-compile --binary -O2 script.luau > script.bin     # the Luau release
```

```lua
-- Lune
local luau = require("@lune/luau")
local bytecode = luau.compile(source, { optimizationLevel = 2 })
```

| LumenVM accepts | |
|---|---|
| Bytecode versions | **3 – 14** |
| Types versions | 1 – 3 (type information is read and skipped) |
| Optimization levels | `-O0`, `-O1`, `-O2` (inlined functions run faster) |
| Debug levels | 0 – 2 (without line info, `-g0`, errors name line 0, as natively) |
| Compile errors | version byte `0` returns the compiler's message, as `loadstring` does |

`LumenLuau.compile` writes **version 6** by default and compiles much as
Luau does at `-O1`. For the example below, its instruction words are
**identical to Luau's own compiler's**. Pass `{ bytecodeVersion = 14 }` for
the version current Luau writes: each function then follows its size, and an
empty userdata-type table and feedback-slot list are written.
`{ optimizationLevel = 0 }` turns off constant folding, imports and shared
closures; `{ debugLevel = 0 }` leaves out line numbers and names. In general
the bytes are not `luau-compile`'s: see [Limits](Limits).

Class syntax has no released Luau bytecode, so LumenLuau compiles it to
ordinary instructions that call a class runtime inside LumenVM. Such bytecode
runs only in LumenVM.

---

## Lumen bytecode, byte by byte

Every example on this page compiles this script, with the chunk name
`"=demo"`:

```lua
local function add(a, b)
	return a + b
end
print(add(2, 3))
```

### Layout

```text
"\27LSB"                      4 bytes  signature
varint   version              BYTECODE_VERSION = 6
varint   flags                1 if the script uses class syntax (version 5 on)
varint   string count
  varint length, bytes        × count  (string table, 1-based)
node     main function        the tree, depth first
```

**Varints** are unsigned LEB128: 7 bits per byte, low bits first, high bit
set on every byte but the last. `300` is `ac 02`.

**Nodes** are a kind number followed by the node's fields, in the order
`NODE_KINDS` lists them. Kind 0 means "no node".

| # | Kind | Fields |
|---:|---|---|
| 1 | `Const` | `value:const` |
| 2 | `LocalVar` | `var:var` |
| 3 | `Upvalue` | `index:uint` |
| 4 | `Global` | `name:string` |
| 5 | `Index` | `line obj:node key:node` |
| 6 | `Call` | `line fn:node args:nodes` |
| 7 | `Method` | `line obj:node name:string args:nodes` |
| 8 | `Vararg` | |
| 9 | `Function` | `params:vars isVararg:bool body:nodes upvals:upvals name:string? source:string?` |
| 10 | `Paren` | `inner:node` |
| 11 | `Binary` | `line op:string left:node right:node` |
| 12 | `Unary` | `line op:string operand:node` |
| 13 | `Table` | `items:items` |
| 14 | `IfExpr` | `conds:nodes values:nodes elseValue:node` |
| 15 | `Interpolated` | `strings:strings exprs:nodes` |
| 16 | `Local` | `line vars:vars exprs:nodes` |
| 17 | `LocalFunction` | `line var:var func:node` |
| 18 | `Assign` | `line targets:nodes exprs:nodes` |
| 19 | `CompoundAssign` | `line target:node op:string value:node` |
| 20 | `CallStatement` | `line call:node` |
| 21 | `Do` | `line body:nodes` |
| 22 | `While` | `line cond:node body:nodes` |
| 23 | `Repeat` | `line body:nodes cond:node` |
| 24 | `If` | `line conds:nodes blocks:blocks elseBlock:nodes?` |
| 25 | `NumericFor` | `line var:var start:node limit:node step:node? body:nodes` |
| 26 | `GenericFor` | `line vars:vars exprs:nodes body:nodes` |
| 27 | `Return` | `line exprs:nodes` |
| 28 | `Break` | `line` |
| 29 | `Continue` | `line` |
| 30 | `IfLocalExpr` | `var:var init:node value:node elseValue:node` (version 4 on) |
| 31 | `ClassGlobal` | `name:string` (version 5 on, as are the next two) |
| 32 | `Private` | `line owner:node obj:node slot:uint static:bool stash:var?` |
| 33 | `Class` | `line name:string var:var? target:node? hidden:var super:node? open:bool fields:strings privateFields:count memberNames:set members:members` |
| 34 | `Captured` | `index:uint` (version 6 on): an `Upvalue` whose value itself was captured, with no box |

**Field types:**

| Type | Encoding |
|---|---|
| `node` / `node?` | a node (kind 0 for none) |
| `nodes` | varint count, then the nodes |
| `nodes?` | `0` for none, or `1` then `nodes` |
| `blocks` | varint count, then that many `nodes` |
| `var` | varint `slot × 2 + captured` |
| `var?` | `0` for none, or a `var` |
| `count` | a varint that may be 0 |
| `set` | varint count, then that many string indexes |
| `members` | varint count, then for each method: name, private slot (0 for a public one), its `Function` node |
| `vars` | varint count, then that many `var` |
| `upvals` | varint count, then `index × 2 + fromParentLocal` each |
| `items` | varint count, then for each item: `1` + key node, or `0`; then the value node |
| `uint`, `bool` | varint (`bool` is 0 or 1) |
| `line` | varint, 0 for none |
| `string` / `string?` | varint index into the string table, 0 for nil |
| `strings` | varint count, then string indexes |
| `const` | a tag varint, then its value (below) |

**Constant tags:**

| Tag | Value | Followed by |
|---:|---|---|
| 0 | `nil` | — |
| 1 | `false` | — |
| 2 | `true` | — |
| 3 | integer 0 ≤ n < 2⁵³ | varint n |
| 4 | integer −2⁵³ < n < 0 | varint −n |
| 5 | any other number (fractions, `-0`, `inf`, `nan`) | 8-byte little-endian double |
| 6 | string | string index |

Names were resolved when the script was parsed, so the tree stores **frame
slots** rather than variable names. Slots start at 4, because `r[1]`–`r[3]`
hold the upvalues, varargs and return values (see
[How It Works §4](How-It-Works#frame-layout)).

### Annotated dump (82 bytes)

```text
1b 4c 53 42                   "\27LSB"
06                            version 6
00                            flags: no class syntax
05                            5 strings
  01 2b                         [1] "+"
  03 61 64 64                   [2] "add"
  05 70 72 69 6e 74             [3] "print"
  0a 6d 61 69 6e 20 63 68 75 6e 6b   [4] "main chunk"
  04 64 65 6d 6f                [5] "demo"

09                            Function (main chunk)
  00                            params: none
  01                            isVararg: yes (main chunks take ...)
  02                            body: 2 statements
  11                            ├ LocalFunction
     01                         │   line 1
     08                         │   var: slot 4, not captured      (8 = 4×2 + 0)
     09                         │   Function
       02 08 0a                 │     params: slot 4 (a), slot 5 (b)
       00                       │     isVararg: no
       01                       │     body: 1 statement
       1b 02 01                 │     Return, line 2, 1 value
         0b 02 01               │       Binary, line 2, op [1] "+"
           02 08                │         LocalVar slot 4 (a)
           02 0a                │         LocalVar slot 5 (b)
       00                       │     upvals: none
       02                       │     name: [2] "add"
       00                       │     source: none
  14 04                         └ CallStatement, line 4
     06 04                          Call, line 4
       04 03                          fn: Global [3] "print"
       01                             1 argument
       06 04                          Call, line 4
         02 08                          fn: LocalVar slot 4 (add)
         02                             2 arguments
         01 03 02                       Const, tag 3: 2
         01 03 03                       Const, tag 3: 3
  00                            upvals: none
  04                            name: [4] "main chunk"
  05                            source: [5] "demo"
```

`add` lives in slot 4 of the main chunk, and `a` lives in slot 4 of `add`'s
own frame. Each function has its own frame, so slot numbers start again
inside each function.

### Decoding and validation

`Lumen.fromBytecode` reads the stream with the same `NODE_KINDS` table,
**inside a `pcall`**, and checks everything as it goes:

- the signature, and that the version is 3, 4 or 5 (`unsupported version …`
  otherwise); an older version is a newer one without its newest node kinds;
- every string length and string index is in range;
- every constant tag is known, and every node kind is known;
- every variable slot is above the reserved slots (`bad variable slot`);
- upvalue descriptors are well formed;
- `Binary`, `Unary` and `CompoundAssign` operators are ones the parser can
  produce (`unknown operator`);
- `break` and `continue` appear only inside loops;
- the root is a `Function`, and nothing follows it (`extra data after the
  end`).

Anything wrong becomes `nil, "invalid bytecode: …"`. `Lumen.load` then builds
the closures under `pcall` too, so a tree that decodes but is still
inconsistent fails at load, never halfway through running.

---

## Luau bytecode, byte by byte

### Layout (as LumenLuau writes it, version 6)

```text
u8       version                  6
u8       types version            1
varint   string count
  varint length, bytes            × count   (1-based; 0 means nil)
varint   proto count
  proto                           × count   (children before parents)
varint   main proto id
```

Each **proto** (function):

```text
u8       maxStack                 registers used
u8       numParams
u8       numUpvalues
u8       isVararg
u8       flags                    (v4+)
varint   type info size, bytes    (v4+; 0 here)
varint   code size (32-bit words)
u32 …    instructions and AUX words
varint   constant count
  constant                        × count
varint   child count
  varint proto id                 × count
varint   lineDefined
varint   debug name               string index
u8       has line info
  u8      gapLog                  span = 2^gapLog instructions
  u8 …    one per word: line delta from the span's base, delta-encoded
  i32 …   one per span: base line, delta-encoded
u8       has debug info           (0: no local or upvalue names)
```

Version 12 and later also write each proto's size before it. LumenVM reads
every version from 3 to 14 and skips the parts it doesn't need.

**Constants:**

| Tag | Constant | Payload |
|---:|---|---|
| 0 | nil | — |
| 1 | boolean | u8 |
| 2 | number | f64 |
| 3 | string | varint string id |
| 4 | import | u32 packed ids (see `GETIMPORT`) |
| 5 | table shape | varint key count, then key constant ids |
| 6 | closure | varint proto id (for `DUPCLOSURE`) |
| 7 | vector | 4 × f32 (x, y, z, w) |
| 8 | table shape with constant values | keys, each with an i32 value constant |
| 11 | vector, doubles | 4 × f64 |

**Instructions** are little-endian 32-bit words. The low byte is the opcode,
and the other three hold the operands in one of three shapes:

```text
 31        24 23        16 15         8 7          0
┌────────────┬────────────┬────────────┬────────────┐
│     C      │     B      │     A      │   opcode   │   ABC
├────────────┴────────────┼────────────┼────────────┤
│      D (signed 16)      │     A      │   opcode   │   AD
├─────────────────────────┴────────────┼────────────┤
│            E (signed 24)             │   opcode   │   E (JUMPX)
└──────────────────────────────────────┴────────────┘
```

Some opcodes (`GETIMPORT`, `GETGLOBAL`, `GETTABLEKS`, `NAMECALL`, the
`JUMPIF*` compares, `NEWTABLE`, `SETLIST`, `FORGLOOP`, `LOADKX`, …) are
followed by an extra 32-bit **AUX** word.

### Annotated dump (126 bytes)

```text
06                            version 6
01                            types version 1
02                            2 strings: [1] "add"  [2] "print"
  03 61 64 64
  05 70 72 69 6e 74
02                            2 protos

── proto 0: add ───────────────────────────────────────────────
03 02 00 00                   maxStack 3, 2 params, 0 upvalues, not vararg
00 00                         flags, no type info
03                            3 words of code
  21 02 00 01                 ADD      R2 = R0 + R1
  16 02 02 00                 RETURN   R2, 1 value          (B = count + 1)
  16 00 01 00                 RETURN   0 values             (end of function)
00                            no constants
00                            no children
01                            lineDefined 1
01                            name [1] "add"
01 18 00 00 00 02 00 00 00    line info: gapLog 24, deltas 0 0 0, base line 2
00                            no debug info

── proto 1: main chunk ─────────────────────────────────────────
05 00 00 01                   maxStack 5, 0 params, 0 upvalues, vararg
00 00                         flags, no type info
0a                            10 words of code
  41 00 00 00                 PREPVARARGS 0
  40 00 00 00                 DUPCLOSURE  R0 = K0 (add)    shared: no upvalues
  0c 01 02 00                 GETIMPORT   R1 = K2 (print)
  00 00 10 40                   AUX 0x40100000: 1 name, string constant 1
  06 02 00 00                 MOVE        R2 = R0
  04 03 02 00                 LOADN       R3 = 2
  04 04 03 00                 LOADN       R4 = 3
  15 02 03 00                 CALL        R2(R3, R4), results to top   (B = args + 1, C = 0: all)
  15 01 00 01                 CALL        R1(… to top), 0 results      (B = 0: to top, C = results + 1)
  16 00 01 00                 RETURN      0 values
03                            3 constants
  06 00                         K0 closure: proto 0
  03 02                         K1 string [2] "print"
  04 00 00 10 40                K2 import 0x40100000
01 00                         1 child: proto 0
00                            lineDefined 0
00                            no name
01 18 00 00 03 00 … 01 00 00 00   line info: base line 1, GETIMPORT onward is line 4
00                            no debug info
01                            main proto: 1
```

Some details worth noticing:

- **`add(2, 3)` passes its results straight into `print`.** The inner `CALL`
  leaves all its results on the stack (`C = 0`), and the outer `CALL` takes
  every argument up to that point (`B = 0`).
- **`DUPCLOSURE` instead of `NEWCLOSURE`.** `add` captures nothing, so Luau
  can create it once and reuse it. LumenLuau applies Luau's sharing rule, so
  `f == g` comparisons come out the same as natively.
- **`GETIMPORT`** resolves `print` with one instruction. Its AUX word packs
  `count << 30 | id1 << 20 | id2 << 10 | id3`, for up to three names
  (`a.b.c`).
- **No `FASTCALL`.** Luau's compiler would emit `FASTCALL` before calls to
  built-ins such as `math.floor`. LumenLuau leaves it out, because it only
  helps Luau's native interpreter.

---

## How LumenVM loads Luau bytecode

```mermaid
flowchart LR
    B[/bytecode string/] --> R[read<br/><i>buffer.readu32, readf64…</i>]
    R --> V[verify every proto]
    V --> M[markBoxes<br/><i>which upvalues are shared boxes</i>]
    M --> F([main function])
    F -->|first call of each function| T[translate<br/>instructions → closures]
    T --> G[group into blocks and regions]
    G --> X([run: pc = ops#91;pc#93;#40;s#41;])
```

1. **Read.** The string is copied into a `buffer` and read with
   `readu8`/`readu32`/`readf64`. Strings, constants and protos become tables.
   Table-shape constants become **pre-sized templates**, so `DUPTABLE` clones
   a table with native Luau's capacity and key order. Import constants are
   resolved when `GETIMPORT` runs, against the script's environment.
2. **Verify.** Every instruction of every function is checked before anything
   runs (see [Safety](#safety)).
3. **Mark boxes.** For the whole program, LumenVM works out which upvalues of
   each function must be **boxes** (`{ table, index }`, shared with the frame
   that made them) because some closure captures them by reference. The rest
   are stored as plain values, which makes them faster to read.
4. **Translate lazily.** The first time a function is called, each
   instruction becomes a closure with its operands built in:
   ```lua
   -- ADD R2 = R0 + R1   (register r is s[r + 5])
   function(s) s[7] = s[5] + s[6] return nxt end
   ```
   Common pairs fuse into one closure (`NAMECALL` + `CALL`, a load plus a
   compare, `t[i].x`). Straight runs become **blocks**, and blocks combine
   into **regions** that follow the source's `if`s and loops. A numeric
   `for` runs entirely inside one closure.
5. **Run.** The function body is just:
   ```lua
   local pc = 1
   repeat pc = ops[pc](s) until pc < 0
   ```

The full mechanics are in
[How It Works §9](How-It-Works#9-lumenvm).

---

## Safety

LumenVM checks **every instruction when the bytecode loads**, not when its
function first runs. Bytecode either loads as a whole or is refused:

| Check | Refused with |
|---|---|
| Empty, truncated, or a cut-off final instruction | `truncated bytecode`, `last instruction is cut off` |
| Version outside 3–14, or types version outside 1–3 | `bytecode version mismatch …` |
| String, constant, child or proto index out of range | `… out of range`, `refers to an unknown function` |
| A jump that lands on an AUX word or outside the function | `jump at instruction N goes outside its function` |
| A closure without exactly its captures after it | `closure at instruction N is missing its captures` |
| A capture with a bad kind, register or upvalue | `closure at instruction N has a bad capture` |
| A capture that belongs to no closure | `capture at instruction N belongs to no closure` |
| An upvalue index past the function's count | `instruction N uses upvalue U of C` |
| A function that doesn't end in a return or jump | `function does not end with a return or a jump` |
| `NATIVECALL`, experimental class opcodes, unknown opcodes | `unsupported opcode N` |

Every message is prefixed with the chunk name and `invalid bytecode:`, and
returned as `nil, message`. LumenVM **never raises** while loading.
`tests/malformed-bytecode.luau` enforces this with every truncation of real
bytecode, thousands of random byte changes, and hand-made bytecode with one
problem each.

Lumen bytecode is checked as it is decoded (see
[Decoding and validation](#decoding-and-validation)).

> [!WARNING]
> Validation protects the **loader**, not your game. **Bytecode can do
> anything the same script could do as source.** Treat bytecode from a client
> exactly like source code from that client, and choose its
> [environment](Environments-and-Sandboxing) accordingly.

---

## Limits

- Lumen writes `BYTECODE_VERSION` (5) and still reads versions 3 and 4.
  Anything older, or newer than the Lumen reading it, is refused: recompile
  from source.
- Lumen bytecode is read only by Lumen, not LumenLite, LumenLuau or native
  Luau.
- LumenLuau's bytecode is limited to 255 registers per function, as native
  Luau is (see [Limits](Limits#register-limit-lumenluau-only)). With
  `bytecodeVersion = 14`, tables of up to 32 `name = value` items keep their
  constant values in the table's template (`DUPTABLE`), as Luau's compiler
  does from version 7 on.
- LumenVM refuses `NATIVECALL` and the experimental class instructions, which
  Luau's compiler only emits with native code generation or experimental
  flags on.
- Vector constants need the `vector` library or Roblox's `Vector3`.

---

**Next:** [Performance](Performance) · [How It Works](How-It-Works)
