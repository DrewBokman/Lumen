# 📦 Bytecode

Bytecode lets you **compile once and load later** — on another machine, in
another session, or on a client. Lumen understands two formats.

| | 🌟 Lumen bytecode | 🧱 Luau bytecode |
|---|---|---|
| **Make it with** | `Lumen.toBytecode` | `LumenLuau.compile`, `luau-compile --binary`, Lune's `luau.compile` |
| **Load it with** | `Lumen` | `LumenLuau`, `LumenVM`, native Luau |
| **Size** (1,050-line script) | **36 KB** | 54 KB |
| **Load time** (same script) | 13 ms | **4.4 ms** |
| **Running speed** | fastest | ~1.4× slower |

> [!NOTE]
> Bytecode only changes how long a script takes to **get ready**. It never
> changes how fast it **runs**.

## Lumen bytecode

Lumen bytecode is Lumen's resolved syntax tree, saved as a compact binary
string. Loading it rebuilds the closure tree for the whole script.

```lua
-- Server
local bytecode, err = Lumen.toBytecode(source, "ClientCode")
remote:FireClient(player, bytecode)

-- Client
local fn, err = Lumen(bytecode, env) -- recognised automatically
-- or, explicitly:
local proto, err = Lumen.fromBytecode(bytecode)
local fn = Lumen.load(proto, env)
```

Damaged or hand-made Lumen bytecode is rejected with a message instead of
crashing later. LumenLite cannot read or write Lumen bytecode.

## Luau bytecode

Luau bytecode is the format of Luau's own compiler. It is larger, but it loads
about **3× faster**: it is flat and simple to read, and LumenVM builds a
function's closures only when that function first runs.

```lua
local LumenLuau = require(path.to.LumenLuau)

local bytecode = assert(LumenLuau.compile(source, "MyScript"))
local fn, err = LumenLuau(bytecode, env, "MyScript")
```

`LumenLuau.compile` produces **bytecode version 6** and compiles as Luau does at
optimization level 1: the same evaluation order, line numbers, function names,
closure sharing, constant folding and imports — so errors and tracebacks match.
All 103 test snippets and all 259 obfuscated samples behave as with Luau's own
compiler.

### Bytecode from outside the game

LumenVM runs bytecode from any Luau compiler:

```sh
luau-compile --binary script.luau > script.bin   # from the Luau release
```

```lua
-- Lune
local luau = require("@lune/luau")
local bytecode = luau.compile(source)
```

| Supported | |
|---|---|
| Optimization levels | `-O0`, `-O1`, `-O2` |
| Bytecode versions | 3 – 14 |
| Debug levels | 0 – 2 (without line info, `-g0`, errors name line 0, as natively) |

> [!TIP]
> Luau's `-O2` inlines small functions, which LumenVM then runs **faster** than
> LumenLuau's own `-O1` bytecode on code that calls them in a loop.

## Validation

LumenVM checks **every instruction when the bytecode loads**, not when its
function first runs:

- jumps must land on an instruction;
- closures must name a function and carry its captures;
- upvalues must exist.

Malformed or truncated bytecode returns `nil` and a message — it never raises.
`tests/malformed-bytecode.luau` feeds LumenVM every truncation of real
bytecode, thousands of random byte changes, and hand-made bytecode with one
problem each, to keep it that way.

> [!WARNING]
> Validation protects LumenVM, not you. **Bytecode can do anything a script
> could.** Treat it like source code from the same sender.

## LumenVM limits

- `NATIVECALL` and the experimental class instructions are refused — Luau's
  compiler only emits them with native code generation or experimental flags.
- Vector constants need the `vector` library or Roblox's `Vector3`.

---

**Next:** [Performance](Performance) · [How It Works](How-It-Works)
