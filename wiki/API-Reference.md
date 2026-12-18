# 📖 API Reference

Every module returns a table you can **call directly**, with the same shape as
the built-in `loadstring`:

```lua
local fn, err = Module(sourceOrBytecode, env?, chunkName?, options?)
```

Functions that can fail return `nil, errorMessage` instead of throwing —
except `run`, which throws.

**Jump to:** [Lumen and LumenLite](#lumen-and-lumenlite) · [LumenLuau](#lumenluau) · [LumenVM](#lumenvm) · [Limiters](#newlimiteroptions) · [Parameters](#common-parameters) · [Options](#options) · [Availability](#availability-matrix)

---

## Lumen and LumenLite

```lua
local Lumen = require(path.to.Lumen) -- or path.to.LumenLite
```

### `Lumen(sourceOrBytecode, env?, chunkName?, options?)`
### `Lumen.loadstring(sourceOrBytecode, env?, chunkName?, options?)`

→ `function` | `nil, errorMessage`

Compiles and loads in one step. Bytecode strings from `Lumen.toBytecode` are
recognised and loaded directly *(Lumen only)*.

```lua
local fn, err = Lumen(source, { print = print, game = game }, "MyScript")
```

### `Lumen.compile(source, chunkName?, options?)`

→ `proto` | `nil, errorMessage`

Parses `source` and returns a reusable **proto**. Nothing runs yet. Use it to
parse once and load many times with different environments.

```lua
local proto, err = Lumen.compile(source, "MyScript")
local a = Lumen.load(proto, envA)
local b = Lumen.load(proto, envB)
```

### `Lumen.load(protoOrBytecode, env?, options?)`

→ `function` | `nil, errorMessage`

Turns a proto (or, in Lumen, a bytecode string) into a callable function.
Global reads and writes inside the script go to `env`.

### `Lumen.toBytecode(sourceOrProto, chunkName?)` <sub>Lumen only</sub>

→ `bytecode` | `nil, errorMessage`

Compiles source (or takes a proto) and returns a string you can store or send,
for example from the server to a client. See [Bytecode](Bytecode).

### `Lumen.fromBytecode(bytecode, options?)` <sub>Lumen only</sub>

→ `proto` | `nil, errorMessage`

Reads a bytecode string back into a proto. Damaged or hand-made bytecode is
rejected with a message instead of crashing later.

### `Lumen.run(sourceOrBytecode, env?, ...)`

→ the script's return values

Compiles, loads and calls, passing `...` to the script. **Throws** if the
source does not compile.

```lua
local sum = Lumen.run("local a, b = ... return a + b", nil, 2, 3) --> 5
```

### `Lumen.getfenv(fn)` / `Lumen.setfenv(fn, env)`

→ `environment` / `fn`

Read or replace the environment of a function from a loaded script — the
function Lumen returned, or one the script created. Functions it creates
afterwards inherit the new environment. Passing a function that did not come
from a Lumen script raises an error.

```lua
Lumen.setfenv(fn, newEnv)
local current = Lumen.getfenv(fn)
```

---

## LumenLuau

The same API as Lumen, with **Luau bytecode** in place of Lumen bytecode.

```lua
local LumenLuau = require(path.to.LumenLuau)
```

| Function | Returns | Notes |
|---|---|---|
| `LumenLuau(sourceOrBytecode, env?, chunkName?, options?)` | `function` \| `nil, err` | Luau bytecode is recognised and loaded directly. `options` are those of `compile` and `load` together. |
| `LumenLuau.loadstring(...)` | `function` \| `nil, err` | Same as calling the module. |
| `LumenLuau.compile(source, chunkName?, options?)` | `bytecode` \| `nil, err` | Luau bytecode. `options` (which may take `chunkName`'s place) holds `optimizationLevel` (0, 1 or 2; default 1; 2 compiles as 1), `debugLevel` (0, 1 or 2; default 1; 0 leaves out line numbers and names) `bytecodeVersion` (6, the default, or 14) and `maxSourceLength`. |
| `LumenLuau.toBytecode(...)` | `bytecode` \| `nil, err` | Alias of `compile`. |
| `LumenLuau.load(bytecode, env?, chunkName?, options?)` | `function` \| `nil, err` | Loads any Luau bytecode (see LumenVM). |
| `LumenLuau.newLimiter(options?)` | limiter | See [newLimiter](#newlimiteroptions). |
| `LumenLuau.run(sourceOrBytecode, env?, ...)` | script results | Throws on a compile error. |
| `LumenLuau.getfenv(fn)` / `LumenLuau.setfenv(fn, env)` | env / `fn` | As in Lumen. |

```lua
local bytecode, err = LumenLuau.compile(source, "MyScript") -- Luau bytecode
local fn, err = LumenLuau(bytecode, env, "MyScript")         -- or LumenLuau.load
```

> [!NOTE]
> The bytecode `LumenLuau.compile` makes also loads in native Luau
> (`luau_load`, Lune's `luau.load`). Roblox itself offers no way to make Luau
> bytecode, so this is the way to make it inside a game.

---

## LumenVM

Runs Luau bytecode. There is no compiler inside.

```lua
local LumenVM = require(path.to.LumenVM)
```

### `LumenVM(bytecode, env?, chunkName?, options?)`
### `LumenVM.load(bytecode, env?, chunkName?, options?)`

→ `function` | `nil, errorMessage`

Loads Luau bytecode and returns the main function. Malformed or truncated
bytecode returns `nil` and a message — it never raises. Bytecode that holds a
compile error (version byte `0`) returns that error, as `loadstring` does.

```lua
local fn, err = LumenVM(bytecode, env, "MyScript")
if fn then fn() else warn(err) end
```

Accepts bytecode from `LumenLuau.compile`, `luau-compile --binary`, Lune's
`luau.compile`, or `luau_compile` in C — any optimization level (`-O0` to
`-O2`), bytecode versions 3 to 14, and debug levels 0 to 2.

### `LumenVM.getfenv(fn)` / `LumenVM.setfenv(fn, env)`

As in Lumen.

---

## `newLimiter(options?)`

`Lumen.newLimiter`, `LumenLite.newLimiter`, `LumenLuau.newLimiter`,
`LumenVM.newLimiter` → `limiter`

Makes a limiter to pass as the `limiter` option: it stops the script when it
runs too many steps or too long, uses too much memory, or when you call
`limiter:cancel()`. A limiter from any module works with all of them.

```lua
local limiter = Lumen.newLimiter({ steps = 1e7, timeout = 2, memoryKB = 65536 })
local fn = Lumen(source, env, "MyScript", { limiter = limiter })
limiter:cancel("Kicked")  -- also :status(), :stepsUsed(), :reset()
```

Fields, methods and error values are on [Stopping Scripts](Stopping-Scripts).

---

## Common parameters

| Parameter | Type | Meaning |
|---|---|---|
| `source` | `string` | Luau source code. |
| `env` | `table?` | The script's global environment. Omit it for a fresh sandbox — see [Environments and Sandboxing](Environments-and-Sandboxing). |
| `chunkName` | `string?` | Names the script in errors. `"MyScript"` → `[string "MyScript"]:3:`; `"=MyScript"` → `MyScript:3:`. Defaults to the source (or `"LumenVM"` for bytecode). |
| `proto` | opaque | A parsed script from `Lumen.compile` / `Lumen.fromBytecode`. Reusable. |
| `options` | `table?` | See [Options](#options). May take `chunkName`'s place. |

## Options

| Option | Taken by | Meaning |
|---|---|---|
| `chunkName` | anything that takes a chunk name | The chunk name, when the options take its place. |
| `limiter` | `load`, `loadstring` / the module, `LumenVM` | From `newLimiter`: see [Stopping Scripts](Stopping-Scripts). |
| `maxSourceLength` | `compile`, `loadstring` / the module | Refuse source longer than this many bytes. |
| `maxBytecodeLength` | `load`, `loadstring`, `fromBytecode`, `LumenVM` | Refuse bytecode longer than this many bytes. |
| `optimizationLevel`, `debugLevel`, `bytecodeVersion` | `LumenLuau.compile`, `LumenLuau` | See LumenLuau above. |

An option a function does not take is refused with `nil, "unknown option
name"`, except by `LumenLuau.compile`, which ignores the load options so the
same table can go to both.

## Availability matrix

| | Lumen | LumenLite | LumenLuau | LumenVM |
|---|:---:|:---:|:---:|:---:|
| `Module(...)` / `loadstring` | ✅ | ✅ | ✅ | ✅ (bytecode) |
| `compile` | ✅ proto | ✅ proto | ✅ Luau bytecode | – |
| `load` | ✅ | ✅ (proto) | ✅ | ✅ |
| `run` | ✅ | ✅ | ✅ | – |
| `toBytecode` | ✅ Lumen | – | ✅ Luau | – |
| `fromBytecode` | ✅ | – | – | – |
| `getfenv` / `setfenv` | ✅ | ✅ | ✅ | ✅ |
| `newLimiter` | ✅ | ✅ | ✅ | ✅ |

---

**Next:** [Environments and Sandboxing](Environments-and-Sandboxing) · [Bytecode](Bytecode)
