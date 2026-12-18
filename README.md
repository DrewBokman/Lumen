# Lumen

A `loadstring` for Roblox: Luau compilers and runners written in Luau. It
is a readable, much faster replacement for Yueliang + FiOne (the
`loadstring` admin systems such as Adonis ship with), it understands modern
Luau syntax, and scripts behave as they do in native Luau, errors and
tracebacks included.

```lua
local Lumen = require(path.to.Lumen)

local fn, err = Lumen("print('hi')")
if fn then fn() else warn(err) end
```

📚 **Docs: [drewbokman.github.io/Lumen](https://drewbokman.github.io/Lumen/)** · also on the [wiki](https://github.com/DrewBokman/Lumen/wiki).

## Which module?

Lumen comes as four modules. Each is one ModuleScript with no dependencies:
take it from `dist/`, or the `.rbxm` from the
[releases page](https://github.com/DrewBokman/Lumen/releases).

| Module | What it does | Use it when |
|---|---|---|
| **Lumen** (`dist/lumen/Lumen.luau`) | Compiles source to a tree of Luau closures and runs it. Can save a script as Lumen bytecode and load it back. | **The default.** You run scripts from source, or compile on one side and load on the other (server to client). Fastest at running code. |
| **LumenLite** (`dist/lumen/LumenLite.luau`) | Lumen without Lumen bytecode, about 550 lines smaller. | You only ever run from source and want the smaller module. Same speed as Lumen. |
| **LumenLuau** (`dist/luau/LumenLuau.luau`) | Compiles source to **real Luau bytecode** and runs it with LumenVM. | You need Luau's own bytecode format, or you load many saved scripts and each load must be quick. |
| **LumenVM** (`dist/luau/LumenVM.luau`) | Runs **real Luau bytecode**, from LumenLuau or from Luau's own compiler. No compiler inside. | You already have Luau bytecode (from `luau-compile`, Lune or LumenLuau) and only need to run it. Smallest and quickest to `require`. |

If you're not sure, use **Lumen**.

### How they differ

There are two ways to run a script here, and two bytecode formats.

**Two engines.**
- **Lumen and LumenLite** turn the syntax tree into a tree of Luau
  closures. Each closure knows a whole expression or statement:
  `s = s + i % 7 * 2` becomes one closure that reads and writes locals
  directly.
- **LumenLuau and LumenVM** run Luau bytecode. LumenVM turns each instruction
  into a closure the first time its function runs, and groups straight runs
  and loops. Bytecode spells the same statement out as several instructions
  passing values through registers, which LumenVM keeps in a table. That is
  why it runs about 1.5× slower than Lumen.

**Two bytecode formats.**
- **Lumen bytecode** (`Lumen.toBytecode`) is Lumen's syntax tree, saved.
  It is compact, but only Lumen reads it, and loading it means rebuilding
  the closure tree for the whole script.
- **Luau bytecode** (`LumenLuau.compile`) is the format of Luau's own
  compiler, which native Luau, LumenVM and other Luau tools load. It is
  larger, but it loads about 2.5× faster: it is flat and simple to read, and
  LumenVM builds a function's closures only when the function first runs.

Bytecode changes how long a script takes to get ready, never how fast it
runs: Lumen runs a script at the same speed whether it compiled the source
or loaded Lumen bytecode, and so does LumenLuau.

### How they compare

A 1,050-line script, then 14 workloads (milliseconds; every figure is from
the [Benchmarks](#benchmarks) table below, the same run; one machine,
interpreted, as Roblox runs scripts; timings vary by about 10% between
runs):

| | Lumen, from source | Lumen, via Lumen bytecode | LumenLuau, from source | LumenLuau, via Luau bytecode |
|---|---:|---:|---:|---:|
| Compile and load in one step | **23** | – | 45 | – |
| Compile to bytecode (once, e.g. on the server) | – | 28 | – | 39 |
| Load that bytecode (each time it is used) | – | 13 | – | **5.3** |
| Bytecode size | – | **36 KB** | – | 52 KB |
| Memory each loaded copy keeps ([Memory](#memory)) | 1,351 KB; 1,415 once run | not measured | 757 KB; 2,170 once run | not measured |
| Running speed | **fastest** | **fastest** (same) | about 1.5× slower | about 1.5× slower (same) |

What this means in practice:

- **Compile once, run once:** call `Lumen(source)`. Making bytecode and then
  loading it takes longer than compiling directly.
- **Compile on the server, load on clients:** Lumen bytecode saves about
  40% of each load (13 ms against 23) and keeps Lumen's running speed.
- **Many saved scripts, each loaded often and run briefly:** LumenLuau's
  bytecode loads about 2.5× faster than Lumen's, and a loaded copy keeps
  half the memory until it runs (LumenVM builds each function's closures on
  its first call), which can outweigh its slower running.
- **Code that runs for a long time:** Lumen. Its 1.5× lead (about 2× on
  caught errors and iteration) is the difference that keeps growing.
- **You need real Luau bytecode:** LumenLuau to make it, LumenVM to run it.

All four pass every snippet in `tests/cases.luau` and behave the same:
errors name the script's lines, each script gets its own environment, and
`getfenv`, `setfenv`, `debug.traceback`, `debug.info` and
`error(message, level)` describe the script's own functions. (Those snippets
are Lumen's own tests, so they emphasise what it was built for; see
[Tests](#tests).) They differ on what they accept: LumenLuau compiles to
Luau bytecode, so it can refuse a few extreme scripts that stock Luau, Lumen
and LumenLite accept, such as comparisons nested more than 127 deep (see
[Limits](#limits)).

## Why Lumen

- **Fast to compile.** About 2.8× faster than Yueliang, and 36–54× faster than
  loaders built on the real Luau compiler transpiled to Luau.
- **Fast to run.** About 5× faster than FiOne overall (2.7–11× by workload), because scripts become closures
  instead of bytecode decoded by an interpreter loop. On Luau bytecode,
  LumenVM is about 4.5× faster than Fiu, the interpreter other Luau-in-Luau
  loaders use.
- **Small in memory.** A required Lumen keeps about 0.5 MB; the loaders
  built on the transpiled Luau compiler keep about 23 MB. See
  [Memory](#memory).
- **Modern Luau.** Compound assignment, `continue`, if-expressions, `//`,
  string interpolation, type annotations and declarations, attributes,
  generalized iteration, `0b`/`_` number literals, `\x` `\u{}` `\z` escapes.
- **Useful errors.** Syntax errors and runtime errors name the script and line:
  `[string "MyScript"]:12: attempt to index nil with 'x'` (the same shape
  Luau's own `loadstring` uses), down to the line of the
  operator, call or index that failed. That also holds inside the script's
  own `pcall`, in callbacks and for scripts loaded from bytecode.
- **Sandboxed globals.** Each script gets its own environment; globals it
  sets never leak into yours or another script's. Without an environment of
  yours, scripts share a frozen table of built-ins behind a locked
  metatable, so one script cannot replace `print` for the next. `_G` and
  `shared` are shared on purpose, as in Roblox.
- **Real `getfenv`/`setfenv`.** They work on the script's own functions and
  stack levels, per function, as in native Luau. With the default
  environment they cannot reach the host's environments.
- **The script sees its own stack.** `debug.traceback`, `debug.info` and
  `error(message, level)` describe the script's functions, names and lines,
  not this module's. Scripts that inspect themselves behave as they do
  natively.
- **Same table order.** `pairs` and `next` visit the keys of a table written
  as `{ a = 1, b = 2 }` in the order native Luau does.
- **Runs obfuscated scripts.** Tested on 259 samples from 15 obfuscators
  (Luraph, MoonSec, IronBrew, Prometheus, PSU and others): 258 behave
  exactly as in native Luau. See [Tests](#tests).

## Usage

### Lumen and LumenLite

```lua
local Lumen = require(path.to.Lumen) -- or path.to.LumenLite

-- Same shape as the built-in loadstring:
local fn, err = Lumen("print('hi')")

-- With your own environment and a name used in error messages:
local fn, err = Lumen(source, { print = print, game = game }, "MyScript")

-- Parse once, run many times with different environments:
local proto, err = Lumen.compile(source, "MyScript")
local a = Lumen.load(proto, envA)
local b = Lumen.load(proto, envB)

-- Compile, load and run in one call (throws on a syntax error):
local result = Lumen.run(source, env)

-- Lumen bytecode: compile on the server, run on a client (not in LumenLite).
local bytecode = Lumen.toBytecode(source, "ClientCode") -- server
remote:FireClient(player, bytecode)
local fn, err = Lumen(bytecode, env)                     -- client

-- Read or replace a loaded script's environment from the host:
Lumen.setfenv(fn, newEnv)
local current = Lumen.getfenv(fn)
```

If you pass no environment, the script gets a fresh table whose missing keys
fall back to the Luau standard library and the Roblox globals.

Every loading function takes an options table after the chunk name, or in
its place: `chunkName`, `limiter` (see [Stopping a
script](#stopping-a-script-limits-and-cancellation)), `maxSourceLength` and
`maxBytecodeLength`. An unknown option is refused. The module tables are
frozen. Every signature, option and error message is in the
[API Reference](https://github.com/DrewBokman/Lumen/wiki/API-Reference).

### LumenLuau

The same API as Lumen, with Luau bytecode in place of Lumen bytecode:

```lua
local LumenLuau = require(path.to.LumenLuau)

local fn, err = LumenLuau(source, env, "MyScript")          -- like loadstring
local bytecode, err = LumenLuau.compile(source, "MyScript") -- Luau bytecode
local fn, err = LumenLuau(bytecode, env, "MyScript")         -- or LumenLuau.load
```

`LumenLuau.compile` makes Luau bytecode version 6, which native Luau also
loads (`luau_load`, Lune's `luau.load`). It compiles as Luau does at
optimization level 1: the same evaluation order, line numbers, function
names, closure sharing, constant folding and imports, so errors and
tracebacks match. All 126 of Lumen's test snippets and all 259 obfuscated samples
behave as with Luau's own compiler. A third argument sets options:
`LumenLuau.compile(source, "MyScript", { bytecodeVersion = 14 })` writes the
version current Luau writes, `optimizationLevel = 0` turns off constant
folding, imports and shared closures, and `debugLevel = 0` leaves out line
numbers and names. Roblox offers no way to make Luau
bytecode, so this is the way to make it in a game.

### LumenVM

```lua
local LumenVM = require(path.to.LumenVM)

local fn, err = LumenVM(bytecode)                     -- same shape as loadstring
local fn, err = LumenVM(bytecode, env, "MyScript")    -- your environment and chunk name
if fn then fn() else warn(err) end

LumenVM.setfenv(fn, newEnv)
local current = LumenVM.getfenv(fn)
```

The bytecode can come from `LumenLuau.compile`, or from outside the game:
`luau-compile --binary script.luau` from the
[Luau](https://github.com/luau-lang/luau) release, `luau.compile` in
[Lune](https://github.com/lune-org/lune), or `luau_compile` in C. Any
optimization level works (`-O0` to `-O2`), as do bytecode versions 3 to 14
and debug levels 0 to 2. Luau's `-O2` inlines small functions, which
LumenVM then runs faster than LumenLuau's bytecode on code that calls them
in a loop. Without line information (`-g0`), errors name line 0, as they
do natively.

Malformed or truncated bytecode returns nil and a message instead of raising
an error. Every instruction is checked when the bytecode loads, not when its
function first runs: jumps must land on an instruction, closures must name a
function and carry its captures, and upvalues must exist.
`tests/malformed-bytecode.luau` feeds LumenVM truncated, changed and
hand-made bytecode to keep it that way. Bytecode that holds a compile error
(version byte 0) returns that error, as `loadstring` does. Bytecode can do
anything a script could: treat it like source code from the same sender.

### Stopping a script: limits and cancellation

Every module can stop a script that runs too long, uses too much memory, or
that you cancel. Make a limiter and pass it in the options, which go after
the chunk name (or in its place):

```lua
local limiter = Lumen.newLimiter({
	steps = 1e7,       -- checks allowed: one per function call and one per loop turn
	timeout = 2,       -- seconds, from the script's first check
	memoryKB = 65536,  -- how far the Luau heap may grow while it runs (approximate)
	checkEvery = 256,  -- checks between looks at the clock, the heap and onCheck
	onCheck = nil,     -- function(limiter): return a value to stop with it
})

local fn, err = Lumen(source, env, "MyScript", { limiter = limiter })
local ok, err = pcall(fn) -- err: "Script exhausted its execution budget"

limiter:cancel("Kicked")  -- from anywhere: the script stops at its next check, for good
limiter:status()          -- nil, "steps", "timeout", "memory", "check" or "cancelled"
limiter:stepsUsed()
limiter:reset()           -- refill the budget and restart the clock (not after cancel)
```

Every field is optional: `Lumen.newLimiter()` only lets you cancel. The
same limiter works with `Lumen.load`, `LumenLite`, `LumenLuau` and
`LumenVM`, and one limiter can govern several scripts, in any of them, from
one budget. The errors are plain strings (`"Script exhausted its execution
budget"`, `"Script timeout: exhausted allowed execution time"`, `"not
enough memory"`, the reason given to `cancel` or `"Script cancelled"`), so
check `limiter:status()` rather than the message: a script can raise the
same string itself.

A script cannot get past a stop. `pcall` in the script catches it, but the
next check stops the script again, and a script function that returns
normally to your code after catching it raises it there. It stops in loops
of every kind, in recursion, and in callbacks such as a `table.sort`
comparator or a `__index` function. What a limiter cannot do is listed in
[SECURITY.md](SECURITY.md#what-limits-cannot-do).

Without a limiter, Lumen makes exactly the code it made before limits
existed, so unlimited scripts run as fast as ever. With one, each function
call and each loop turn costs one more small call: about 15 to 25% on code
that calls functions, up to about 60% on the tightest arithmetic loops.

Two options limit what is loaded at all: `maxSourceLength` refuses source
longer than that many bytes, before parsing it, and `maxBytecodeLength`
does the same for bytecode:

```lua
local fn, err = Lumen(source, env, { chunkName = "=Chat", maxSourceLength = 10000 })
-- nil, "Chat: source is longer than the limit of 10000 bytes"
```

An unknown option is refused (`nil, "unknown option limitter"`) rather than
ignored, so a misspelt `limiter` cannot run a script without limits.

LumenVM's limits, besides those of Lumen below that are about the stack:
- `NATIVECALL` and the experimental class instructions are refused: Luau's
  compiler emits them only with native code generation or experimental
  flags on.
- Vector constants need the `vector` library or Roblox's `Vector3`.

## Repository

```
dist/                the modules, ready to use
  lumen/               Lumen.luau, LumenLite.luau
  luau/                LumenLuau.luau, LumenVM.luau
src/                 the files edited by hand; dist/ is made from them
  Lumen.luau           lexer, parser, closure compiler, Lumen bytecode
  LuauBytecode.luau    syntax tree to Luau bytecode (LumenLuau only)
  LumenVM.luau         the Luau bytecode runner
  Sandbox.luau         getfenv, setfenv, error and debug stand-ins and limiters, shared
                       by Lumen.luau and LumenVM.luau
tools/build.luau     makes dist/ from src/ (lune run tools/build)
tests/               see below
aftman.toml          the Lune version the tools and tests use
```

| Test file | What it does |
|---|---|
| `tests/cases.luau` | The test snippets. |
| `tests/conformance.luau` | Checks every module and LumenLuau's Luau bytecode against native Luau on those snippets. |
| `tests/syntax.luau` | Checks newer syntax and syntax errors against results recorded from the luau CLI (`tests/syntax-cases.luau`), and classes with `--classes` (`tests/class-cases.luau`). |
| `tests/malformed-bytecode.luau` | Checks that LumenVM refuses truncated, changed and hand-made Luau bytecode when it loads, and never raises. |
| `tests/benchmark.luau` | Times every module against native Luau and other loaders, measures their memory, and rewrites the tables below. |
| `tests/memory.luau` | How the benchmark measures live memory and allocation, which Luau does not report directly. |
| `tests/bytecode-benchmark.luau` | Times Luau bytecode runners alone: native Luau, LumenVM and Fiu. |
| `tests/workloads.luau` | The workloads both benchmarks run. |
| `tests/corpus/` | Runs real obfuscated scripts in native Luau and a module, and compares them. |
| `tests/fetch-competitors.luau` | Downloads the other loaders for the benchmarks into `tests/vendor/` (not committed). |
| `tests/studio-debug-check.luau` | Paste into the Roblox Studio command bar: compares `debug.traceback`, `debug.info` and `error(message, level)` in Lumen with native Luau. |

## How it works

All the compilers share the first two steps:

1. **Lexer**: source text to tokens.
2. **Parser**: tokens to a syntax tree. It also resolves every name to a
   local, an upvalue or a global.

Lumen and LumenLite then:

3. **Lumen bytecode** (optional, not in LumenLite): the resolved syntax tree
   to a compact binary string, and back.
4. **Closure compiler**: the syntax tree to a tree of Luau closures. Common
   shapes (`x + 1`, `t[i]`, `s = s + v`, `print(x)`, `{ x = a, y = b }`,
   ...) get specialised closures that read locals straight from the frame.
   Running a script just calls those closures.

LumenLuau instead:

3. **Luau bytecode compiler** (`src/LuauBytecode.luau`): the syntax tree to
   Luau bytecode, one pass, with Luau's register allocation, jumps, upvalue
   capture and closure sharing.
4. **LumenVM** loads it: the first time a function is called, each of its
   instructions becomes a Luau closure with its operands built in
   (`ADD 3 1 2` becomes `function(s) s[8] = s[6] + s[7] return 12 end`),
   common pairs (`NAMECALL` + `CALL`, a constant + a comparison, `t[i].x`)
   become one, and straight runs and loops are grouped into closures of
   their own. Nothing is decoded while the script runs.

## Benchmarks

<!-- benchmark:start -->
|  | Native | **Lumen** | **LumenLuau** | **LumenLite** | **LumenVM** (Luau bytecode) | Adonis (Yueliang + FiOne) | LuauVM | vLuau |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Compile a 1,050-line script | 3.6 | 23 | 45 | 25 | 9.0 | 65 | 1,253 | 828 |
| That script: compile it to bytecode | 3.5 | 28 | 39 | – | 3.6 | – | – | – |
| That script: bytecode size | 53 KB | 36 KB | 52 KB | – | 53 KB | – | – | – |
| That script: load it from bytecode | 0.07 | 13 | 5.3 | – | 5.3 | – | – | – |
| Cold start: compile and run a 15-line script once | 0.05 | 0.23 | 0.69 | 0.24 | 0.38 | 0.69 | 12 | 8.3 |
| Closures and method calls | 18 | 175 | 236 | 167 | 232 | 1,124 | 1,334 | 1,232 |
| Recursive fib(24) | 4.7 | 47 | 80 | 51 | 82 | 389 | 467 | 420 |
| Caught errors | 184 | 223 | 468 | 235 | 472 | 2,463 | 2,555 | 449 |
| Tight arithmetic loop | 35 | 233 | 363 | 245 | 370 | 1,158 | 2,157 | 2,164 |
| Strings | 30 | 63 | 103 | 64 | 98 | 225 | 382 | 380 |
| Tables | 30 | 151 | 195 | 153 | 207 | 541 | 825 | 811 |
| Module-level table used in a function | 8.6 | 130 | 228 | 129 | 96 | 1,049 | 1,390 | 1,242 |
| Inheritance and method dispatch | 19 | 119 | 188 | 120 | 191 | – | 1,091 | 958 |
| Sort with a script comparator | 35 | 552 | 692 | 558 | 689 | 2,053 | 2,348 | 1,953 |
| Coroutines (resume and yield) | 64 | 93 | 111 | 96 | 111 | 247 | 298 | 299 |
| Varargs and select | 23 | 168 | 296 | 168 | 280 | 677 | 1,064 | 1,070 |
| Iteration (pairs, ipairs, next) | 33 | 82 | 149 | 85 | 143 | 316 | 539 | 508 |
| Floating-point math | 45 | 349 | 492 | 355 | 418 | 1,183 | 1,908 | 1,938 |
| String methods | 22 | 60 | 106 | 59 | 96 | – | 298 | 302 |
| Large code: compile `Lumen.luau` (8,570 lines of modern Luau) | 15 | 104 | 168 | 104 | 38 | can't parse | 4,305 | 3,267 |
| Large code: that `Lumen.luau` compiling the 1,050-line script | 23 | 202 | 282 | 202 | 253 | – | 1,038 | failed |
| Large code: that `Lumen.luau` running fib(18) | 2.7 | 37 | 62 | 36 | 53 | – | 215 | failed |
| Time to `require` the module | – | 16 | 16 | 16 | 7.3 | 17 | 313 | 332 |
| Lumen's own test snippets passed (out of 126; they favour Lumen) | – | 126 | 126 | 126 | 126 | 83 | 106 | 108 |
| Deepest recursion | 19,994 | 9,993 | 9,991 | 9,993 | 9,991 | 6,662 | 6,663 | 19,993 |

_Generated by `lune run tests/benchmark` on 2026-12-17. Interpreted (native code generation off), as Roblox runs ordinary scripts. Times in milliseconds, lower is better: best of 3 runs, or of 5 for compiling. Tests are the snippets in `tests/cases.luau`, compared with native Luau: Lumen's own tests, written alongside it, so they emphasise what it was built to match (error messages, tracebacks, `getfenv` and `setfenv`, iteration order) and favour it; they are not a neutral measure of correctness. No script or loader here can turn off Luau's fast built-ins for the others (see the top of `tests/benchmark.luau`)._
<!-- benchmark:end -->

**Reading the table.** Lumen and LumenLite share a compiler, so they run at
the same speed. LumenLuau and LumenVM share a runtime, so they do too.
LumenVM's column runs bytecode from Luau's own compiler (native code, at
`-O2`, which also inlines small functions: hence its lead on "Module-level
table"), so its compile row is mostly Luau's. vLuau runs the real
Luau compiler, transpiled to Luau (LuauCeption), with the Fiu bytecode
interpreter; LuauVM is built the same way. Adonis fails two of the
workloads. Each time is the best of 3 (or 5) runs within one benchmark run;
between two whole runs on the same machine, figures moved by 3% at the
median and 9% at the 90th percentile, and short timings (a few
milliseconds) by up to about 30%, so a gap of 10% or less between two
columns does not rank them. For what the numbers mean when choosing a
module, see [Which module?](#which-module).

### Memory

The same run also measures memory: what each module keeps once it is
required, what a loaded script keeps (before and after it runs), what each
allocates along the way, and how much garbage the workloads make.

<!-- memory:start -->
|  | Native | **Lumen** | **LumenLuau** | **LumenLite** | **LumenVM** (Luau bytecode) | Adonis (Yueliang + FiOne) | LuauVM | vLuau |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Module: memory it keeps after `require` (KB) | – | 483 (482–483) | 394 (392–396) | 441 (440–442) | 179 (178–182) | 258 (257–259) | 23,038 (23,035–23,040) | 23,732 (23,731–23,735) |
| Module: memory allocated by `require` (KB) | – | 545 | 460 | 489 | 227 | 308 | 23,363 | 24,028 |
| Loaded script (the 1,050-line one): memory each copy keeps, loaded (KB) | 140 | 1,351 | 757 | 1,351 | 757 | 3,090 | 3,377 | 2,671 (2,670–2,671) |
| Loaded script: memory each copy keeps after running once (KB) | 140 | 1,415 (1,415–1,416) | 2,170 | 1,415 (1,415–1,416) | 2,172 | 3,090 | 3,377 | 2,671 |
| Loaded script: memory allocated loading it (KB) | 148 | 5,975 | 10,519 | 5,975 | 1,645 | 9,021 | 103,970 | 63,044 |
| Loaded script: memory allocated running it once (KB) | 81 | 236 | 4,593 | 236 | 4,554 | 349 | 525 | 506 |
| Workloads: garbage made, one run of each of the 12 every loader completes (MB) | 43 | 323 | 431 | 323 | 389 | 823 for 10 of them; 2 made too much to measure | 924 for 10 of them; 2 made too much to measure | 789 for 10 of them; 2 made too much to measure |
| Workloads: share of their time spent collecting garbage (estimate) | 2% | 6% | 3% | 3% | 4% | 3% (of those 10) | 3% (of those 10) | 1% (of those 10) |

_Generated by `lune run tests/benchmark` on 2026-12-17, in the same run as the table above. Each loader is measured in fresh Lune processes, one per figure and round; median of 5 rounds, with the lowest and highest in brackets where they differ (most figures are the same in every round). Memory a module keeps and allocates is its first `require` in the process, not counting Luau's compiler. The loaded script is the 1,050-line one plus a call of each of its 150 functions, 10 copies held at once; Native Luau and LumenVM load it from bytecode compiled beforehand. "Keeps" is live memory once garbage is collected: repeated measurements agree within a few KB (per copy, a tenth of that). "Allocated" is every object made, garbage included, exact to the byte when no collection runs in between, which the measurement checks. Garbage and the share of time collecting it come from one run of each workload (best of 3 for times), in the first round only; timings vary by several percent, so read the share as ±5 points. A workload that made more garbage than fits between two collections (about 250 MB) cannot be measured. Luau cannot force a collection: `tests/memory.luau` explains how each figure is worked out._
<!-- memory:end -->

**How memory is measured, and how far to trust it.** Luau lets a script read
the size of its heap (`collectgarbage("count")`) but not force a full
collection or count allocations, so `tests/memory.luau` works both out from
that one number. Live memory: it makes garbage of a known size until two
collection cycles have finished (a weak table shows each one) and the sweep
after them has freed everything it will, and keeps going until two cycles in
a row give the same figure; the result is the live heap to within a few KB.
Allocation: it holds a 256 MB buffer so that the collector stays idle for
hundreds of megabytes, waits for the end of a sweep, and reads the heap
before and after; it then checks that no cycle finished in between, and
repeats the measurement if one did. Every figure comes from a fresh Lune
process, so nothing the timings left behind is counted, and is the median of
five such processes. Two limits: memory Luau frees without a collection (the
old array of a table that grew) is not counted as allocated, and a workload
that makes more garbage than fits between two collections (about 250 MB) is
reported as too much to measure rather than estimated. The share of time
spent collecting garbage compares two best-of-3 timings, so it is good to
about ±5 points.

`tests/bytecode-benchmark.luau` compares Luau bytecode runners alone: native
Luau, LumenVM and Fiu on the same bytecode. In a run on the same day,
LumenVM ran it about 4.5× faster than Fiu and loaded it 1.4–1.7×
faster, and LumenLuau compiled to it about 22× faster than the
compilers that ship with Fiu.

To regenerate the table, from the repository root with
[Lune](https://github.com/lune-org/lune):

```sh
lune run tests/fetch-competitors path/to/LuauVM.rbxm   # once; the path is optional
lune run tests/benchmark                               # updates the table above
lune run tests/benchmark --native                      # with native code generation; prints only
lune run tests/bytecode-benchmark                      # Luau bytecode runners only; prints a table
```

### Against LuauCompila and Ouro

[LuauCompila](https://github.com/vantoanvh/LuauCompila) and
[Ouro](https://github.com/kohltastrophe/ouro) are ports of the Luau compiler
with their own virtual machines. These numbers come from LuauCompila's own
benchmark (its `Benchmarks/Run.mjs`, at commit `7bdfafc`, with Ouro at
`2e4090d`), with Lumen added as one more engine, on official Luau 0.750. They
are not produced by `tests/benchmark`, which runs on Lune and cannot load
either project.

Running speed: 222 workloads that every engine passes, as a slowdown against
the stock Luau VM (geometric mean, lower is better). Lumen runs the source;
every other engine runs bytecode that Luau's own compiler made at `-O2`. This
is a **single round**, with no spread to report, so gaps of about 5% or less
are within noise and do not rank the engines.

|  | Interpreted | Native code generation | Workloads passed |
| --- | ---: | ---: | ---: |
| LuauCompila BakedVM | 7.54× | 7.61× | 223 / 223 |
| **Lumen** | 8.17× | 9.59× | 223 / 223 |
| LuauCompila VM | 8.42× | 8.97× | 223 / 223 |
| **LumenVM** | 10.98× | 12.15× | 223 / 223 |
| Ouro | 25.08× | 18.30× | 222 / 223 |

Compile speed: nine inputs, relative to LuauCompila's compiler (geometric
mean, three rounds, lower is better). "Identical" counts scripts whose
bytecode equals `luau-compile`'s at `-O2`, out of the 887 it compiles.

|  | Interpreted | Native code generation | Identical to `luau-compile` |
| --- | ---: | ---: | ---: |
| **Lumen** (own bytecode) | 0.79× | 1.25× | not Luau bytecode |
| LuauCompila | 1.00× | 1.00× | 886 |
| **LumenLuau** | 1.13× | 1.93× | 0 |
| Ouro | 2.04× | 2.99× | 884 (with its flags on) |

Size of the Luau source each one ships:

|  | Size | Files |
| --- | ---: | ---: |
| **Lumen** (compiler and runtime) | 267 KB | 1 |
| **LumenLuau** + **LumenVM** | 370 KB | 2 |
| LuauCompila compiler + VM | 577 KB | 20 |
| LuauCompila compiler + BakedVM | 10.6 MB | 149 |
| Ouro | 958 KB | 41 |

Source size is what a project ships, not the memory it uses when running:
for that, see [Memory](#memory), which measures Lumen's modules against
Adonis, LuauVM and vLuau (LuauCompila and Ouro were not measured).

Compatibility, recursion depth and a per-category breakdown are on the
[Comparison](https://github.com/DrewBokman/Lumen/wiki/Comparison) wiki page.

LuauCompila's BakedVM is the fastest of these and about forty times Lumen's
size. Interpreted, Lumen and LuauCompila's plain VM are level (8.17× against
8.42×, within noise); with native code generation Lumen is about 7% slower.
LumenLuau's bytecode runs on the stock VM but is never byte-for-byte what
`luau-compile` writes: it has no `-O2` inlining, register reuse or FASTCALL,
and its register allocation can refuse a few extreme scripts that
`luau-compile` accepts (see [Limits](#limits)). That limit is LumenLuau's
alone: Lumen and LumenLite have no registers.

## Tests

The tools and tests run on [Lune](https://github.com/lune-org/lune), at the
version pinned in `aftman.toml`. Install it with
[Aftman](https://github.com/LPGhatguy/aftman) or
[Rokit](https://github.com/rojo-rbx/rokit), which both read that file:

```sh
aftman install
```

Then, from the repository root:

```sh
lune run tests/conformance
lune run tests/limits      # limiters, cancellation and compile limits, in every module
lune run tests/isolation   # what a script can and cannot reach, in four kinds of environment
```

```
build          from      result
LumenVM        Luau -O0  126/126 passed
LumenVM        Luau -O1  126/126 passed
LumenVM        Luau -O2  126/126 passed
Native Luau    LumenLuau 126/126 passed
LumenVM        LumenLuau 126/126 passed
Lumen          source    126/126 passed, scripts isolated, threads freed, nesting as native
Lumen          bytecode  126/126 passed
LumenLite      source    126/126 passed, scripts isolated, threads freed, nesting as native
LumenLuau      source    126/126 passed, scripts isolated, threads freed, nesting as native
LumenLuau      bytecode  126/126 passed
LumenVM        bytecode  scripts isolated, threads freed
Lumen          source    126/126 passed in a Roblox-like environment
LumenLite      source    126/126 passed in a Roblox-like environment
LumenLuau      source    126/126 passed in a Roblox-like environment
LumenVM        bytecode  126/126 passed in a Roblox-like environment
```

The snippets are Lumen's own tests, added with each feature and fix, so
they emphasise what Lumen was built to match (error messages, tracebacks,
`getfenv` and `setfenv`, iteration order); they show Lumen matches native
Luau there, not that it matches everywhere. Luau's own conformance suite is
the neutral check: Lumen passes 33 of the 36 files that stock Luau passes
from the command line (see the
[Comparison](https://github.com/DrewBokman/Lumen/wiki/Comparison) wiki
page).

LumenVM runs each snippet compiled by Luau at every optimization level and
compares it with native Luau running the same bytecode. "from LumenLuau" is
LumenLuau's Luau bytecode, run by native Luau and by LumenVM, and
compared with native Luau running its own compiler's output.

"Scripts isolated" means a script loaded without an environment could not
change what the next one sees. "Threads freed" means coroutines that died
from an error are garbage collected. "Nesting as native" means code nested
just within native Luau's limit compiles and code just past it is refused.
The Roblox-like environment has frozen library tables and a locked
metatable, as Roblox gives scripts; behaviour that needs Roblox itself
(`task`, events, instances) is not covered, and
`tests/studio-debug-check.luau` checks the `debug` functions there by hand.

LumenVM is also given bytecode that is broken on purpose: every truncation
of real bytecode, thousands of random byte changes, and hand-made bytecode
with one problem each. It must refuse each one when it loads, with a
message, and never raise an error:

```sh
lune run tests/malformed-bytecode
```

Only the files in `src/` are edited by hand. After changing them, run
`lune run tools/build` to regenerate `dist/`: lines between `--#if FULL`
and `--#end` are left out of LumenLite, and the line
`--#include Sandbox.luau` in Lumen.luau and LumenVM.luau becomes
`src/Sandbox.luau`.
GitHub Actions runs the tests on every push and pull request, and fails if
the generated files are out of date.

Lumen is also checked against real obfuscated scripts: 259 samples from
[terrorlua/obfuscator-samples](https://github.com/terrorlua/obfuscator-samples),
spread over 15 obfuscators and their versions. Each runs sandboxed in native
Luau and in Lumen, and the library calls it makes, its output, its return
values and its error are compared. 258 match exactly, in Lumen, LumenLite
and LumenLuau. The other one recurses deeper than Lumen allows (see
Limits). Compiled to Luau bytecode by LumenLuau and run by native Luau, all 259
match.

```sh
lune run tests/corpus/run                                      # Lumen
lune run tests/corpus/run --loader dist/lumen/LumenLite.luau    # LumenLite
lune run tests/corpus/run --loader dist/luau/LumenLuau.luau     # LumenLuau
```

The first run downloads the samples listed in `tests/corpus/samples.txt`
(about 76 MB, from a fixed commit of that repository) into
`tests/corpus/samples/`; a full run takes a few minutes. It fails only on
differences not listed in `tests/corpus/known.txt`. It is not part of
GitHub Actions: run it locally.

## Limits

- Recursion goes about 10,000 calls deep (Yueliang + FiOne: about 6,600),
  against about 20,000 in native Luau: each script call uses two Luau stack
  frames, the function and the expression or statement making the call.
- A runtime error in an expression spanning several lines can name a line
  next to the one native Luau would name.
- When you pass your own environment, `getfenv`, `setfenv`, `error` and
  `debug` are replaced by script-aware versions. They are put in the
  environment table itself, whether it holds the built-ins or reaches them
  through `__index`, so that `_G.getfenv`, `getfenv()[name]` and walking the
  table all find the script-aware ones: `rawget(getfenv(), "debug")` is
  therefore not nil, as it would be natively. A frozen environment cannot
  take them: a script reading one of these four from it with a name made at
  run time gets the real one, which describes this module.
- On a coroutine that died from an error, `debug.info(co, level, "f")`
  returns nil once nothing else holds that function; native Luau keeps it
  for as long as the coroutine exists. Names, sources and lines are kept.
- Code that native Luau accepts can still be too deeply nested for Lumen to
  load, such as ten nested `(function() ... end)` each followed by hundreds
  of calls `()()...`: building it runs out of Luau stack, and Lumen returns
  nil and "stack overflow".
- Native Luau refuses a function that needs more than 255 registers, which
  very deeply nested calls or tables reach (about 126 levels of
  `f(1, f(1, ...))`). Lumen and LumenLite have no registers and accept them.
  LumenLuau compiles to Luau bytecode, so it refuses them as native Luau
  does, and it also refuses **some scripts native Luau compiles**, because a
  few shapes need more registers in LumenLuau than in Luau: comparisons
  nested more than 127 deep, an interpolated string with more than 253 `{}`
  parts, keyed tables nested exactly 255 deep. Ordinary code is far from
  these. This is LumenLuau's limit only (and its bytecode's): LumenVM runs
  bytecode from Luau's own compiler unaffected. See the
  [Limits](https://github.com/DrewBokman/Lumen/wiki/Limits#register-limit-lumenluau-only)
  wiki page.
- LumenLuau's bytecode behaves as `luau-compile`'s does, but it is not the
  same bytes: it has no fast calls to built-ins, no inlining or loop
  unrolling (`optimizationLevel = 2` compiles as 1), and no local or upvalue
  names (`debugLevel = 2` compiles as 1). `pairs` over a table
  that starts empty and is filled by assignments can go in another order
  than natively, because Luau sizes such a table from those assignments.
- Classes are experimental in Luau (behind its `DebugLuauUserDefinedClasses`
  flags) and may change. A class or object is a table underneath: a script
  that uses class syntax sees it as Luau does, one with no class syntax sees
  a table. LumenLuau compiles classes to bytecode that only LumenVM runs,
  and names an object a table when it is compared with a number or string.
  LumenVM does not run the experimental class bytecode Luau's own compiler
  writes.
- LumenVM keeps registers in a table, so a value a running function no
  longer uses can stay alive until its register is written again: a weak
  table can hold an entry a little longer than natively.
- An `xpcall` handler runs after the failing call has unwound, so
  `debug.traceback()` in it starts at the `xpcall`.
- Types are read and thrown away, exactly as when Roblox runs a script: type
  checking only happens in the editor.

## Contributing

Bug reports and pull requests are welcome: see
[CONTRIBUTING.md](CONTRIBUTING.md) for setup, the rules that keep Lumen
correct and fast, and how to add a test. Report security problems privately,
as described in [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).
