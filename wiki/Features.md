# ✅ Features

Everything Lumen can do, in one place. For how each part works, see
[How It Works](How-It-Works); for the edges, see [Limits](Limits).

**Contents:** [Language](#language) · [Loading and running](#loading-and-running) · [Errors and debugging](#errors-and-debugging) · [Environments and sandboxing](#environments-and-sandboxing) · [Bytecode](#bytecode) · [Fidelity to native Luau](#fidelity-to-native-luau) · [Performance](#performance) · [Where it runs](#where-it-runs) · [Testing](#testing) · [Per module](#per-module)

---

## Language

Lumen accepts all of **Lua 5.1** plus modern **Luau** syntax. Lumen and
LumenLite take any script of that syntax that native Luau compiles (apart
from [extremely deep nesting](Limits#extremely-deep-nesting));
LumenLuau, which compiles to Luau bytecode, refuses a few extreme scripts
that native Luau compiles, such as a function with more than about 250
locals in one block (see
[Limits](Limits#register-limit-lumenluau-only)).

### Lua 5.1

| Feature | Supported |
|---|:---:|
| `local`, globals, multiple assignment (`a, b = b, a`) | ✅ |
| Functions, closures, upvalues, recursion, varargs `...`, `select("#", ...)` | ✅ |
| Methods `obj:m()` and `function t.a.b:c()` | ✅ |
| `if`/`elseif`/`else`, `while`, `repeat … until` (the condition sees the body's locals) | ✅ |
| Numeric `for` (any step, float steps), generic `for` with `pairs`/`ipairs`/`next`/custom iterators | ✅ |
| `break`, `do … end`, `return` anywhere a block allows it | ✅ |
| Every operator: arithmetic, `..`, comparisons, `and`/`or`/`not`, `#`, unary `-` | ✅ |
| Metatables and every metamethod (`__index`, `__newindex`, `__call`, `__concat`, `__eq`, `__lt`, `__le`, `__len`, `__unm`, arithmetic, `__tostring`, …) | ✅ |
| Table constructors: array, keyed, `[expr] =` keys, trailing call / `...` expansion, `;` separators | ✅ |
| Long strings and comments `[[…]]`, `[==[…]==]`, `--[[ … ]]` | ✅ |
| Escapes `\n \t \r \a \b \f \v \\ \" \'`, decimal `\ddd`, escaped newlines | ✅ |
| Coroutines: `create`, `resume`, `yield`, `wrap`, `status`, `isyieldable`, `running`, `close` | ✅ |
| `pcall`, `xpcall` (with handlers), `error` with any value | ✅ |

### Luau

| Feature | Example | Supported |
|---|---|:---:|
| Compound assignment | `x += 1`, `s ..= "!"`, `n //= 2`, `t.n ^= 2` | ✅ |
| `continue` (contextual: `continue = 5` still works) | `if skip then continue end` | ✅ |
| If-expressions | `local x = if a then b elseif c then d else e` | ✅ |
| Floor division | `7 // 2` | ✅ |
| String interpolation, nested | `` `Hi {name}, {#items} items` `` | ✅ |
| Generalized iteration, with `__iter` | `for k, v in t do` | ✅ |
| Number literals | `0xFF`, `0b1010`, `1_000_000`, `1e-3` | ✅ |
| Escapes | `\x41`, `\u{1F600}`, `\z` | ✅ |
| Type annotations | `local x: number`, `function f(a: T): T` | ✅ parsed, dropped |
| Type casts | `x :: any` | ✅ parsed, dropped |
| Type declarations | `type P = { x: number }`, `export type …` | ✅ parsed, dropped |
| Generics and defaults, packs, unions, intersections, optionals, singletons | `type F<T = string, U...> = (T) -> U...` | ✅ parsed, dropped |
| `typeof` types, `read`/`write` properties | `type T = typeof(x)` | ✅ parsed, dropped |
| Type functions | `type function f(t) … end` | ✅ parsed, dropped |
| Function attributes, with parameters | `@native function f() end`, `@[native]`, `@[deprecated{reason = "old"}]` | ✅ parsed and checked, then ignored |
| Constant locals | `const LIMIT = 10`, `const function f() end` | ✅ |
| `if local` and `while local` | `if local v = find(k) then … end`, `while local line = read() do … end`, `if const …` | ✅ |
| `if local` in if-expressions | `local n = if local v = t.x then v else 0` | ✅ |
| Exported values | `export local x = 1`, `export function f() end`, `export const K = 2` | ✅ |
| Explicit type instantiation | `f<<number>>(1)`, `obj:m<<string>>("s")` | ✅ parsed, dropped |
| Classes (experimental in Luau, behind its `DebugLuauUserDefinedClasses` flags) | `class Point public x function len(self) … end end`, `open class`, `extends`, `private _n`, `__init`, `class.isinstance` | ✅ |
| `break`/`continue` outside a loop | | ❌ refused, as natively |

### Libraries

Scripts get whatever their environment gives them. The default environment
provides the full Luau standard library (`string`, `table`, `math`, `bit32`,
`buffer`, `coroutine`, `debug`, `os`, `utf8`, `vector`, and the base
functions) and **every Roblox global**: `game`, `workspace`, `Instance`, `Vector3`, `CFrame`, `Color3`, `UDim2`, `Enum`, `task`,
`require`, `warn`, `tick`, `wait`, `spawn`, `delay`, `TweenInfo`,
`RaycastParams`, `DateTime`, `Random`, `SharedTable`, `Font`,
`SecurityCapabilities` and the rest. Outside Roblox, the Roblox-only names
are simply `nil`.

---

## Loading and running

| Capability | How |
|---|---|
| Drop-in `loadstring` | `Lumen(source, env?, chunkName?, options?)` → `fn` or `nil, err` |
| Compile once, load many times with different environments | `Lumen.compile` + `Lumen.load` |
| Compile, load and run in one call, with arguments | `Lumen.run(source, env, ...)` |
| Pass arguments and get results | `fn(...)` receives `...`; `return` values come back |
| Never throws on bad input | syntax errors and bad bytecode return `nil, message` |
| Script names in messages | `chunkName`: `"Name"` → `[string "Name"]`, `"=Name"` → `Name` |
| Read or replace a loaded function's environment | `Lumen.getfenv(fn)`, `Lumen.setfenv(fn, env)` |
| Stop runaway scripts | `{ limiter = Lumen.newLimiter({ steps, timeout, memoryKB }) }`; `limiter:cancel()` from anywhere. See [Stopping Scripts](Stopping-Scripts) |
| Refuse oversized input | `maxSourceLength`, `maxBytecodeLength` options |
| Typos in options are caught | an unknown option returns `nil, "unknown option ..."` |
| Module can't be tampered with | the module tables are frozen |
| Functions keep working after loading | closures, callbacks, coroutines and connections made by scripts work anywhere |
| Yield across script code | `task.wait`, `coroutine.yield`, events all work inside scripts |

See [API Reference](API-Reference) for signatures.

---

## Errors and debugging

| Capability | Detail |
|---|---|
| Syntax errors worded as Luau words them | `[string "S"]:3: Expected 'end' (to close 'then' at line 1), got <eof>` |
| Runtime errors name the script line | `[string "S"]:12: attempt to index nil with 'x'`, down to the operator, index or call that failed |
| Correct lines inside the script's own `pcall` | and in callbacks, coroutines, and scripts loaded from bytecode |
| `error(message, level)` | levels count the script's own calls, as natively |
| `debug.traceback()` | lists the script's functions, names and lines, then the host frames below |
| `debug.traceback(co)` / `debug.info(co, …)` | works on other coroutines, including ones an error killed |
| `debug.info(level \| fn, "slnaf")` | source, line, name, arity, vararg and function for script functions |
| Nesting limit errors | code nested past Luau's 1,000-level limit fails with Luau's own message |
| Register limit (LumenLuau) | `Out of registers when trying to allocate …`, as natively |

---

## Environments and sandboxing

| Capability | Detail |
|---|---|
| Isolated globals per script | each script gets its own table; its globals never leak |
| Frozen built-ins | the default fallback table is frozen, behind a locked metatable |
| Custom environments | pass any table; reads and writes go there |
| Environment inheritance | functions a script creates inherit its environment |
| Per-function `setfenv` | change one function's environment, even while it runs |
| Real `getfenv`/`setfenv` semantics | stack levels and functions, as natively |
| No escape to the host | with the default environment, `getfenv`/`setfenv` can't reach host environments |
| Script-aware built-ins in your table | real `getfenv`, `setfenv`, `error`, `debug` in your env are swapped for stand-ins, so `_G.getfenv` works too |
| Shared state where Roblox shares it | `_G` and `shared` are the host's |

See [Environments and Sandboxing](Environments-and-Sandboxing).

---

## Bytecode

| Capability | Module |
|---|---|
| Save a script as compact Lumen bytecode, load it later or elsewhere | Lumen |
| Recognise bytecode automatically in `Lumen(…)` | Lumen |
| Compile source to **real Luau bytecode** inside a game: version 6 by default, version 14 on request | LumenLuau |
| Compile options: `optimizationLevel`, `debugLevel`, `bytecodeVersion` | LumenLuau |
| Run Luau bytecode from `luau-compile`, Lune, `luau_compile` in C | LumenVM, LumenLuau |
| Bytecode versions 3–14, optimization levels `-O0`–`-O2`, debug levels 0–2 | LumenVM |
| Bytecode holding a compile error returns that error | LumenVM |
| Every instruction verified at load time; malformed bytecode returns `nil, message`, never raises | LumenVM, Lumen |
| Lazy translation: functions are prepared on first call | LumenVM |

See [Bytecode](Bytecode).

---

## Fidelity to native Luau

Lumen is tested to behave like native Luau, not just to run the same
programs:

- **Same results** on all 126 snippets in `tests/cases.luau`, in every
  module, in a plain and a Roblox-like environment. They are Lumen's own
  tests, so they emphasise what it was built for; on Luau's own conformance
  suite Lumen passes 33 of 36 files (see [Comparison](Comparison)).
- **Same evaluation order**: operands left to right, method lookup after
  arguments, assignment targets before values.
- **Same `..` semantics**: whole chains joined in one step from the right,
  `__concat` included.
- **Same `pairs`/`next` order** for tables written as constructors.
- **Same closure identity** (LumenLuau): closures Luau would share are
  shared, so `f == g` matches.
- **Same constant folding** (LumenLuau), computed with Luau's own
  operators.
- **Same nesting limits**: code just within native Luau's limit compiles,
  and code just past it is refused.
- **Threads freed**: coroutines that died from an error are garbage
  collected.
- **Obfuscated scripts**: 258 of 259 samples from 15 obfuscators behave
  identically (all 259 via LumenLuau's bytecode in native Luau).

---

## Performance

- Compiles about **2.8×** faster than Yueliang, and **36–54×** faster than the
  real Luau compiler transpiled to Luau.
- Runs about **5×** faster than FiOne overall; LumenVM runs Luau bytecode about **4.5×**
  faster than Fiu and loads it **1.4–1.7×** faster.
- A required Lumen keeps about **0.5 MB** of memory, and a loaded 1,050-line
  script about 1.4 MB (see [Performance](Performance#memory)).
- Zero-cost error locations: nothing extra runs until an error is raised.
- About **10,000** calls of recursion depth (Yueliang + FiOne: ~6,600).

Full numbers: [Performance](Performance).

---

## Where it runs

| Place | Supported |
|---|:---:|
| Roblox server scripts | ✅ |
| Roblox client (LocalScripts), including where `loadstring` is disabled | ✅ |
| Roblox plugins and the command bar | ✅ |
| Lune, and any Luau runtime with `table.clone`, `table.freeze` and `debug.info` | ✅ |
| Interpreted or with native code generation | ✅ |

Every module is **one ModuleScript** with **no dependencies**.

---

## Testing

| Suite | Checks |
|---|---|
| `tests/conformance` | every module and LumenLuau's bytecode against native Luau, plus isolation, freed threads and nesting limits |
| `tests/malformed-bytecode` | every truncation, thousands of random byte changes and hand-made bad bytecode: refused at load, never raises |
| `tests/corpus/run` | 259 real obfuscated scripts, compared call by call with native Luau |
| `tests/benchmark`, `tests/bytecode-benchmark` | speed against native Luau and other loaders |
| `tests/studio-debug-check` | `debug` functions inside Roblox Studio |

CI runs the conformance and malformed-bytecode suites, and checks that
`dist/` is up to date, on every push and pull request.

---

## Per module

| | Lumen | LumenLite | LumenLuau | LumenVM |
|---|:---:|:---:|:---:|:---:|
| Run source | ✅ | ✅ | ✅ | – |
| Run Lumen bytecode | ✅ | – | – | – |
| Make Lumen bytecode | ✅ | – | – | – |
| Run Luau bytecode | – | – | ✅ | ✅ |
| Make Luau bytecode | – | – | ✅ | – |
| Reusable compiled proto | ✅ | ✅ | (bytecode) | (bytecode) |
| Sandbox, `getfenv`/`setfenv`, `debug` stand-ins | ✅ | ✅ | ✅ | ✅ |
| Accepts > 255 registers per function | ✅ | ✅ | – (as native) | – |
| Compiles every script native Luau compiles | ✅ | ✅ | – (a few extreme shapes: see [Limits](Limits#register-limit-lumenluau-only)) | (no compiler) |
| Relative running speed | fastest | fastest | ~1.5× slower | ~1.4× slower (with `-O2` bytecode) |

---

**Next:** [Getting Started](Getting-Started) · [How It Works](How-It-Works)
