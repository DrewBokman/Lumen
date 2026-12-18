# 📖 API Reference

Every module returns a table you can **call directly**, with the same shape as
the built-in `loadstring`:

```lua
local fn, err = Module(sourceOrBytecode, env?, chunkName?, options?)
```

Functions that can fail return `nil, errorMessage` instead of throwing —
except `run`, which throws, and `getfenv`/`setfenv`/`newLimiter`, which raise
on a bad argument.

The module tables are **frozen** (`table.freeze`): code you hand a module to
cannot replace its functions for everyone else. Wrap a module in your own
table if you want to add to it.

**Jump to:** [Lumen and LumenLite](#lumen-and-lumenlite) · [LumenLuau](#lumenluau) · [LumenVM](#lumenvm) · [Limiters](#newlimiteroptions) · [Parameters](#common-parameters) · [Options](#options) · [Errors](#error-messages) · [Availability](#availability-matrix)

---

## Lumen and LumenLite

```lua
local Lumen = require(path.to.Lumen) -- or path.to.LumenLite
```

### `Lumen(sourceOrBytecode, env?, chunkName?, options?)`
### `Lumen.loadstring(sourceOrBytecode, env?, chunkName?, options?)`

→ `function` | `nil, errorMessage`

Compiles and loads in one step. Bytecode strings from `Lumen.toBytecode` are
recognised and loaded directly *(Lumen only)*. `options` takes `chunkName`,
`limiter`, `maxSourceLength` and (Lumen only) `maxBytecodeLength`, and may
take `chunkName`'s place.

```lua
local fn, err = Lumen(source, { print = print, game = game }, "MyScript")
local fn, err = Lumen(source, env, { chunkName = "=Chat", limiter = limiter })
```

### `Lumen.compile(source, chunkName?, options?)`

→ `proto` | `nil, errorMessage`

Parses `source` and returns a reusable **proto**. Nothing runs yet. Use it to
parse once and load many times with different environments. `options` takes
`chunkName` and `maxSourceLength`, and may take `chunkName`'s place. A proto
has no limiter: pass one to each `load`.

```lua
local proto, err = Lumen.compile(source, "MyScript")
local a = Lumen.load(proto, envA)
local b = Lumen.load(proto, envB)
```

### `Lumen.load(protoOrBytecode, env?, options?)`

→ `function` | `nil, errorMessage`

Turns a proto (or, in Lumen, a bytecode string) into a callable function.
Global reads and writes inside the script go to `env`. `options` takes
`limiter` and (Lumen only) `maxBytecodeLength`. There is no chunk name here:
the proto keeps the one it was compiled with.

```lua
local proto = assert(Lumen.compile(source, "Plugin"))
local fn = Lumen.load(proto, env, { limiter = Lumen.newLimiter({ timeout = 1 }) })
```

### `Lumen.toBytecode(sourceOrProto, chunkName?)` <sub>Lumen only</sub>

→ `bytecode` | `nil, errorMessage`

Compiles source (or takes a proto) and returns a string you can store or send,
for example from the server to a client. Takes no options; the limiter goes
to the `load` that reads the bytecode. See [Bytecode](Bytecode).

### `Lumen.fromBytecode(bytecode, options?)` <sub>Lumen only</sub>

→ `proto` | `nil, errorMessage`

Reads a bytecode string back into a proto. Damaged or hand-made bytecode is
rejected with a message instead of crashing later. `options` takes
`maxBytecodeLength`.

### `Lumen.run(sourceOrBytecode, env?, ...)`

→ the script's return values

Compiles, loads and calls, passing `...` to the script. **Throws** if the
source does not compile. `run` takes no options, so it has no chunk name
and no limiter: to limit a script, load it with `Lumen(source, env,
chunkName, { limiter = limiter })` and call the function yourself.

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
| `LumenLuau.compile(source, chunkName?, options?)` | `bytecode` \| `nil, err` | Luau bytecode. `options` (which may take `chunkName`'s place) holds `chunkName`, `optimizationLevel` (0, 1 or 2; default 1; 2 compiles as 1), `debugLevel` (0, 1 or 2; default 1; 0 leaves out line numbers and names), `bytecodeVersion` (6, the default, or 14) and `maxSourceLength`. Other keys are ignored, so one table can go to `compile` and `load`. Refuses a function that needs more than 255 registers or a script with more than 32,767 closures, as Luau does (see [Limits](Limits#register-limit-lumenluau-only)). |
| `LumenLuau.toBytecode(...)` | `bytecode` \| `nil, err` | Alias of `compile`. |
| `LumenLuau.load(bytecode, env?, chunkName?, options?)` | `function` \| `nil, err` | Loads any Luau bytecode; the same as `LumenVM.load`, with the same options (`chunkName`, `limiter`, `maxBytecodeLength`). |
| `LumenLuau.newLimiter(options?)` | limiter | See [newLimiter](#newlimiteroptions). |
| `LumenLuau.run(sourceOrBytecode, env?, ...)` | script results | Throws on a compile error. No options, so no limiter. |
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
bytecode returns `nil` and a message (`[string "MyScript"]: invalid bytecode:
...`) — it never raises. Every instruction is checked as the bytecode loads.
Bytecode that holds a compile error (version byte `0`) returns that error, as
`loadstring` does. `options` takes `chunkName`, `limiter` and
`maxBytecodeLength`, and may take `chunkName`'s place. Without a chunk name,
errors name the script `[string "LumenVM"]`.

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
`limiter:cancel()`. A limiter from any module works with all of them, and one
limiter can govern several scripts from one budget. Limiters are frozen, and
a script never sees one.

```lua
local limiter = Lumen.newLimiter({ steps = 1e7, timeout = 2, memoryKB = 65536 })
local fn = Lumen(source, env, "MyScript", { limiter = limiter })
local ok, err = pcall(fn)
if not ok then print(limiter:status(), err) end  --> timeout  Script timeout: exhausted allowed execution time
```

Every field is optional; with none, the limiter can only be cancelled. A bad
or unknown field **raises** (`bad argument #1 to 'newLimiter' (steps must be a
positive integer)`).

| Field | Type | Meaning |
|---|---|---|
| `steps` | positive integer | Checks the script may pass: one at the start of every script function and one per loop turn. |
| `timeout` | seconds > 0 | `os.clock()` time from the script's first check after the limiter was made or reset, time spent yielded included. |
| `memoryKB` | number > 0 | How far `gcinfo()` may grow above its value at that first check. Approximate. |
| `checkEvery` | integer 1–65536 | Checks between looks at the clock, the heap and `onCheck`. Default 256. |
| `onCheck` | `function(limiter)` | Called at those looks; return anything but `nil`/`false` to stop the script with that value. |

| Method | Returns | Meaning |
|---|---|---|
| `limiter:cancel(reason?)` | – | Stops the script at its next check, for good. The error value is `reason`, or `"Script cancelled"`. |
| `limiter:status()` | `nil` \| `"steps"` \| `"timeout"` \| `"memory"` \| `"check"` \| `"cancelled"` | Why it stopped, if it did. |
| `limiter:stepsUsed()` | `number` | Checks passed so far. |
| `limiter:reset()` | – | Refills `steps`, restarts the clock, retakes the memory baseline and lets a script stopped by one of those run again. Does nothing after `cancel`. |

| Stopped by | Error value |
|---|---|
| `steps` | `"Script exhausted its execution budget"` |
| `timeout` | `"Script timeout: exhausted allowed execution time"` |
| `memoryKB` | `"not enough memory"` |
| `onCheck` | the value it returned |
| `cancel` | `reason`, or `"Script cancelled"` |

The errors carry no position, and a script could raise the same strings
itself, so test `limiter:status()`. A script's `pcall` catches a stop only
until the next check; a script function that catches one and returns to your
code raises it there. Details, sharing and what a limiter cannot do:
[Stopping Scripts](Stopping-Scripts).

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
| `limiter` | `load`, `loadstring` / the module, `LumenVM` | From `newLimiter`: see [above](#newlimiteroptions). |
| `maxSourceLength` | `compile`, `loadstring` / the module | Refuse source longer than this many bytes (a positive integer). |
| `maxBytecodeLength` | Lumen's `load`, `loadstring` and `fromBytecode`; LumenLuau's `load` and `loadstring`; `LumenVM` | Refuse bytecode longer than this many bytes (a positive integer). Not in LumenLite, which reads no bytecode. |
| `optimizationLevel`, `debugLevel`, `bytecodeVersion` | `LumenLuau.compile`, `LumenLuau` | See LumenLuau above. |

`run` and `toBytecode` take no options.

| | `chunkName` | `limiter` | `maxSourceLength` | `maxBytecodeLength` | LumenLuau's levels |
|---|:---:|:---:|:---:|:---:|:---:|
| `Lumen(...)` / `loadstring` | ✅ | ✅ | ✅ | ✅ (Lumen) | – |
| `Lumen.compile` | ✅ | – | ✅ | – | – |
| `Lumen.load` | – | ✅ | – | ✅ (Lumen) | – |
| `Lumen.fromBytecode` | – | – | – | ✅ | – |
| `LumenLuau(...)` / `loadstring` | ✅ | ✅ | ✅ | ✅ | ✅ |
| `LumenLuau.compile` | ✅ | ignored | ✅ | ignored | ✅ |
| `LumenLuau.load`, `LumenVM(...)` / `load` | ✅ | ✅ | – | ✅ | – |

An option a function does not take is refused with `nil, "unknown option
name"`, so a misspelt `limiter` cannot run a script without limits. The one
exception is `LumenLuau.compile`, which ignores the load options so the same
table can go to both.

## Error messages

What the functions that return `nil, errorMessage` say, besides the script's
own syntax errors (`[string "MyScript"]:3: Expected 'end' ...`):

| Problem | Message |
|---|---|
| `source` is not a string | `source must be a string, got number` |
| `options` is not a table | `options must be a table, got string` |
| An option a function does not take | `unknown option limitter` |
| `chunkName` in the options is not a string | `chunkName must be a string, got number` |
| A length option is not a positive integer | `maxSourceLength must be a positive integer` |
| `limiter` did not come from `newLimiter` | `options.limiter must come from newLimiter` |
| Source past `maxSourceLength` | `[string "MyScript"]: source is longer than the limit of 10000 bytes` |
| Bytecode past `maxBytecodeLength` | `bytecode is longer than the limit of 10000 bytes` (LumenVM puts the chunk name first) |
| Damaged Lumen bytecode | `invalid bytecode: ...` |
| Damaged Luau bytecode | `[string "MyScript"]: invalid bytecode: ...` (`truncated bytecode`, `nested too deeply`, ...) |
| A LumenLuau level out of range | `optimizationLevel must be 0, 1 or 2`, `bytecodeVersion must be 6 or 14` |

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
