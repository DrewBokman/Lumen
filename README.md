# Lumen

A `loadstring` for Roblox: a Luau compiler and runner written in Luau. It is
a readable, faster replacement for Yueliang + FiOne (the `loadstring` that
admin systems such as Adonis ship with), and it understands modern Luau
syntax.

```lua
local Lumen = require(path.to.Lumen)

local fn, err = Lumen("print('hi')")
if fn then fn() else warn(err) end
```

## Why

- **Fast to compile.** About 3.5× faster than Yueliang, and 50–70× faster than
  loaders built on the real Luau compiler transpiled to Luau.
- **Fast to run.** Scripts become a tree of plain Luau closures, not bytecode
  decoded by an interpreter loop. That makes them 4–7× faster than FiOne.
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
- **Bytecode.** Compile on the server, send the string to a client and load
  it there without parsing again. This is Lumen's own format (its syntax
  tree, saved as a string), not Luau bytecode: Roblox and the Luau
  compiler can't read it, and Lumen can't load bytecode made by them.
- **Real Luau bytecode too.** `Lumen.toLuauBytecode` compiles a script to
  the bytecode Luau's own compiler makes, which native Luau loads.
  `LumenVM.luau` runs that bytecode (or `luau-compile`'s) in Luau, and
  `LumenLuau.luau` is Lumen built around it: source to Luau bytecode to
  LumenVM. See [Luau bytecode](#luau-bytecode-lumenluau-and-lumenvm).

## Files

```
dist/     the modules, ready to use: take one from here
src/      the two files edited by hand
tools/    the build that makes dist/ from src/
tests/    test cases, conformance tests, benchmark, obfuscated-script corpus
```

**Modules** (`dist/`, or the `.rbxm` files on the
[releases page](https://github.com/DrewBokman/Lumen/releases)):

| File | What it is |
|---|---|
| `Lumen.luau` | The full module, with bytecode support. Start here. |
| `LumenLite.luau` | The same compiler without Lumen's bytecode (about 500 lines smaller). Use it when you never save or send bytecode. |
| `LumenLuau.luau` | Lumen compiling to real Luau bytecode, run by LumenVM's runtime. See [Luau bytecode](#luau-bytecode-lumenluau-and-lumenvm). |
| `LumenVM.luau` | Runs real Luau bytecode, from Lumen or from Luau's own compiler. |
| `*.min.luau` | Lumen, LumenLite and LumenLuau minified: about a third smaller. Names and line breaks are kept. |

**Everything else:**

| File | What it is |
|---|---|
| `src/Lumen.luau`, `src/LumenVM.luau` | The source. Every file in `dist/` is made from these. |
| `tools/build.luau` | Makes `dist/` from `src/` (`lune run tools/build`). |
| `tests/cases.luau` | The test snippets. |
| `tests/conformance.luau` | Checks every module, minified file and Lumen's Luau bytecode against native Luau on those snippets. |
| `tests/benchmark.luau` | Times every module against native Luau and other loaders, and rewrites the table below. |
| `tests/corpus/` | Runs real obfuscated scripts in native Luau and a module, and compares them. |
| `tests/fetch-competitors.luau` | Downloads the other loaders for the benchmark into `tests/vendor/` (not committed). |
| `tests/studio-debug-check.luau` | Paste into the Roblox Studio command bar: compares `debug.traceback`, `debug.info` and `error(message, level)` in Lumen with native Luau. |
| `aftman.toml` | The Lune version the tools and tests use. |

Put Lumen or LumenLite in your game as a ModuleScript. Both have the same API,
except that `toBytecode`, `fromBytecode` and loading bytecode strings exist
only in `Lumen.luau`.

## Usage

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

-- Bytecode: compile on the server, run on a client (Lumen.luau only).
local bytecode = Lumen.toBytecode(source, "ClientCode") -- server
remote:FireClient(player, bytecode)
local fn, err = Lumen(bytecode, env)                     -- client

-- Read or replace a loaded script's environment from the host:
Lumen.setfenv(fn, newEnv)
local current = Lumen.getfenv(fn)
```

If you pass no environment, the script gets a fresh table whose missing keys
fall back to the Luau standard library and the Roblox globals.

## Luau bytecode: LumenLuau and LumenVM

Lumen's own bytecode (`Lumen.toBytecode`) is its syntax tree, saved: only
Lumen reads it. Lumen can also make and run **real Luau bytecode**, the
format of Luau's own compiler:

- `Lumen.toLuauBytecode(source, chunkName?)` compiles a script to Luau
  bytecode (version 6) that native Luau loads (`luau_load`, Lune's
  `luau.load`). It compiles as Luau does at optimization level 1: the same
  evaluation order, line numbers, function names, closure sharing and
  constant folding, so errors and tracebacks match. All 103 test snippets
  and all 259 obfuscated samples behave as with Luau's own compiler.
- `LumenVM.luau` runs Luau bytecode in Luau, from Lumen or from Luau's
  compiler.
- `LumenLuau.luau` puts the two together, with the same API as Lumen:

```lua
local LumenLuau = require(path.to.LumenLuau)

local fn, err = LumenLuau(source, env, "MyScript")          -- like loadstring
local bytecode, err = LumenLuau.compile(source, "MyScript") -- Luau bytecode
local fn, err = LumenLuau(bytecode, env, "MyScript")         -- or LumenLuau.load
```

So there are two ways to compile a script to bytecode and run it:

| | Lumen | LumenLuau |
|---|---|---|
| Bytecode | Lumen's own (the syntax tree) | Luau's own format, which native Luau also loads |
| Runs scripts as | a tree of closures built from the syntax tree | LumenVM: one closure per instruction, grouped into blocks and loops |
| Running speed | faster (about 1.4× on average) | |
| Loading saved bytecode | | faster (about 3×) |
| Compiling from source | faster (about 2×) | |
| Bytecode size | smaller (about 2/3) | |

See [Benchmarks](#benchmarks) for the measurements.

### LumenVM

LumenVM can also be used on its own, with bytecode from anywhere:

```lua
local LumenVM = require(path.to.LumenVM)

local fn, err = LumenVM(bytecode)                     -- same shape as loadstring
local fn, err = LumenVM(bytecode, env, "MyScript")    -- your environment and chunk name
if fn then fn() else warn(err) end

LumenVM.setfenv(fn, newEnv)
local current = LumenVM.getfenv(fn)
```

Roblox offers no way to compile to Luau bytecode, but `Lumen.toLuauBytecode`
does it in Luau. The bytecode can also come from outside the game:
`luau-compile --binary script.luau` from the
[Luau](https://github.com/luau-lang/luau) release, `luau.compile` in
[Lune](https://github.com/lune-org/lune), or `luau_compile` in C. Any
optimization level works (`-O0` to `-O2`), as do bytecode versions 3 to 14
and debug levels 0 to 2. Without line information
(`-g0`), errors name line 0, as they do natively.

Malformed or truncated bytecode returns nil and a message instead of raising
an error. Bytecode that holds a compile error (version byte 0) returns that
error, as `loadstring` does. Bytecode can do anything a script could: treat
it like source code from the same sender.

**How it runs.** Loading reads every function in the bytecode. The first
time one is called, each of its instructions becomes a Luau closure with
its operands built in (`ADD 3 1 2` becomes
`function(s) s[8] = s[6] + s[7] return 12 end`), and common pairs
(`NAMECALL` + `CALL`, a constant + a comparison, `t[i].x`) become one. Straight runs of
instructions and loops are grouped into closures of their own, so the
loop that runs a function rarely dispatches a single instruction.
Nothing is decoded while the script runs.

**When to use it.** When what you have is Luau bytecode. Lumen runs most
code faster: its closures are built from the syntax tree, which says more
than registers do. See the LumenVM column in [Benchmarks](#benchmarks).

**Limits** (besides those of Lumen below that are about the stack):
- Recursion goes about 10,000 calls deep, as in Lumen.
- `NATIVECALL` and the experimental class instructions are refused: Luau's
  compiler emits them only with native code generation or experimental
  flags on.
- Vector constants need the `vector` library or Roblox's `Vector3`.

## How it works

1. **Lexer**: source text to tokens.
2. **Parser**: tokens to a syntax tree. It also resolves every name to a
   local, an upvalue or a global.
3. **Bytecode** (optional): the resolved syntax tree to a compact binary
   string, and back. The format is Lumen's own, not Luau bytecode
   (for that, see [Luau bytecode](#luau-bytecode-lumenluau-and-lumenvm)).
4. **Compiler**: the syntax tree to a tree of Luau closures. Common shapes
   (`x + 1`, `t[i]`, `s = s + v`, `print(x)`, `{ x = a, y = b }`, ...) get
   specialised closures that read locals straight from the frame.

Running a script just calls those closures.

## Benchmarks

<!-- benchmark:start -->
|  | Native | **Lumen** | **LumenLuau** | **LumenLite** | **LumenVM** (Luau bytecode) | Adonis (Yueliang + FiOne) | LuauVM | vLuau |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Compile a 1,050-line script | 3.7 | 20 | 38 | 20 | 8.1 | 61 | 1,418 | 917 |
| That script: compile it to bytecode | 3.5 | 24 | 34 | – | 3.8 | – | – | – |
| That script: bytecode size | 53 KB | 36 KB | 54 KB | – | 53 KB | – | – | – |
| That script: load it from bytecode | 0.07 | 13 | 4.5 | – | 4.1 | – | – | – |
| Cold start: compile and run a 15-line script once | 0.05 | 0.20 | 0.58 | 0.17 | 0.48 | 0.66 | 14 | 8.8 |
| Closures and method calls | 18 | 215 | 222 | 192 | 233 | 1,504 | 1,427 | 1,261 |
| Recursive fib(24) | 4.7 | 57 | 82 | 58 | 81 | 386 | 484 | 425 |
| Caught errors | 193 | 462 | 472 | 480 | 478 | 2,626 | 2,638 | 470 |
| Tight arithmetic loop | 38 | 241 | 363 | 248 | 372 | 1,749 | 2,335 | 2,236 |
| Strings | 28 | 64 | 101 | 66 | 107 | 313 | 446 | 407 |
| Tables | 21 | 154 | 198 | 157 | 200 | 642 | 874 | 844 |
| Module-level table used in a function | 9.3 | 143 | 234 | 143 | 95 | 1,107 | 1,451 | 1,289 |
| Inheritance and method dispatch | 21 | 133 | 186 | 134 | 189 | – | 1,155 | 995 |
| Sort with a script comparator | 38 | 547 | 695 | 576 | 717 | 2,083 | 2,433 | 1,959 |
| Coroutines (resume and yield) | 70 | 95 | 113 | 93 | 111 | 256 | 323 | 317 |
| Varargs and select | 9.4 | 165 | 306 | 171 | 296 | 708 | 1,141 | 1,161 |
| Iteration (pairs, ipairs, next) | 10 | 93 | 149 | 96 | 148 | 338 | 577 | 543 |
| Floating-point math | 34 | 350 | 490 | 352 | 447 | 1,253 | 2,168 | 2,078 |
| String methods | 23 | 64 | 117 | 73 | 103 | – | 474 | 602 |
| Large code: compile `Lumen.luau` (7,051 lines of modern Luau) | 17 | 64 | 126 | 65 | 36 | can't parse | 4,780 | 3,643 |
| Large code: that `Lumen.luau` compiling the 1,050-line script | 17 | 179 | 245 | 182 | 192 | – | 675 | failed |
| Large code: that `Lumen.luau` running fib(18) | 3.2 | 51 | 61 | 47 | 59 | – | 221 | failed |
| Cost to `require` the module (time, memory allocated) | – | 21 ms, ~1 MB | 17 ms, ~499 KB | 13 ms, ~-144 KB | 8.4 ms, ~223 KB | 21 ms, ~826 KB | 357 ms, ~25 MB | 344 ms, ~30 MB |
| Tests passed (out of 103) | – | 103 | 103 | 103 | 103 | 75 | 89 | 90 |
| Deepest recursion | 19,994 | 9,991 | 9,991 | 9,991 | 9,991 | 6,662 | 6,663 | 19,993 |

_Generated by `lune run tests/benchmark` on 2026-12-13. Interpreted (native code generation off), as Roblox runs ordinary scripts. Times in milliseconds, lower is better: best of 3 runs, or of 5 for compiling. Tests are the snippets in `tests/cases.luau`, compared with native Luau. No script or loader here can turn off Luau's fast built-ins for the others (see the top of `tests/benchmark.luau`)._
<!-- benchmark:end -->

**Reading the table.** Lumen and LumenLite share a compiler, so they run at
the same speed; LumenLite is just smaller. LumenLuau and LumenVM share a
runtime, so they run at about the same speed too. LumenVM's bytecode comes
from Luau's own compiler (native code, at `-O2`, which also inlines small
functions: hence its lead on "Module-level table"), so its compile row is
mostly Luau's. LuauVM and vLuau run the real Luau compiler, transpiled to
Luau (LuauCeption), with the Fiu bytecode interpreter. The workloads from
"Inheritance" down exercise method lookup through `__index` chains, calls
from built-ins back into the script (`table.sort`), coroutine switches,
`...` and `select`, the three ways to iterate, float math and string
methods; Adonis fails two of them.

**Lumen or LumenLuau?** Both compile a script to bytecode you can store and
load later, and both pass every test.

- **Lumen runs scripts faster**, by about 1.4× on average over the 14
  workloads (from about the same on closures, caught errors and coroutines
  to 1.8× on varargs and string methods). Its closures are built from the
  syntax tree: `s + i % 7 * 2` is one closure reading locals directly,
  while bytecode spells it out as instructions passing values through
  registers, a table here.
- **LumenLuau loads bytecode about 3× faster** (4.5 ms against 13 ms for
  the 1,050-line script): reading Luau bytecode is simple, and LumenVM turns
  a function into closures only when it is first called. Its module is
  smaller to `require` too.
- **Compiling from source takes LumenLuau about twice as long** (38 ms
  against 20): both parse the same way, then LumenLuau generates and writes
  bytecode and LumenVM reads it back. Its bytecode is about 1.5× larger
  (54 KB against 36 KB), about the size of Luau's own, because it keeps a
  line number for every instruction.
- **Only LumenLuau's bytecode is Luau's format**, which native Luau and
  other Luau tools load.

So use Lumen for scripts that run for a while, and LumenLuau when loading
saved bytecode quickly matters more than running speed, or when you need
real Luau bytecode.

To regenerate the table, from the repository root with
[Lune](https://github.com/lune-org/lune):

```sh
lune run tests/fetch-competitors path/to/LuauVM.rbxm   # once; the path is optional
lune run tests/benchmark                               # updates the table above
lune run tests/benchmark --native                      # with native code generation; prints only
```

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
```

```
build          from      result
LumenVM        Luau -O0  103/103 passed
LumenVM        Luau -O1  103/103 passed
LumenVM        Luau -O2  103/103 passed
Native Luau    Lumen bc  103/103 passed
LumenVM        Lumen bc  103/103 passed
Lumen          source    103/103 passed, scripts isolated, threads freed, nesting as native
Lumen          bytecode  103/103 passed
LumenLite      source    103/103 passed, scripts isolated, threads freed, nesting as native
LumenLuau      source    103/103 passed, scripts isolated, threads freed, nesting as native
LumenLuau      bytecode  103/103 passed
Lumen.min      source    103/103 passed, scripts isolated, threads freed, nesting as native
LumenLite.min  source    103/103 passed, scripts isolated, threads freed, nesting as native
LumenLuau.min  source    103/103 passed, scripts isolated, threads freed, nesting as native
LumenVM        bytecode  scripts isolated, threads freed
Lumen          source    103/103 passed in a Roblox-like environment
LumenLite      source    103/103 passed in a Roblox-like environment
LumenLuau      source    103/103 passed in a Roblox-like environment
LumenVM        bytecode  103/103 passed in a Roblox-like environment
```

LumenVM runs each snippet compiled by Luau at every optimization level and
compares it with native Luau running the same bytecode. "Lumen bc" is
`Lumen.toLuauBytecode`'s output, run by native Luau and by LumenVM, and
compared with native Luau running its own compiler's output.

"Scripts isolated" means a script loaded without an environment could not
change what the next one sees. "Threads freed" means coroutines that died
from an error are garbage collected. "Nesting as native" means code nested
just within native Luau's limit compiles and code just past it is refused.
The Roblox-like environment has frozen library tables and a locked
metatable, as Roblox gives scripts; behaviour that needs Roblox itself
(`task`, events, instances) is not covered, and
`tests/studio-debug-check.luau` checks the `debug` functions there by hand.

Only `src/Lumen.luau` and `src/LumenVM.luau` are edited by hand. After
changing them, run `lune run tools/build` to regenerate `dist/`: lines
between `--#if FULL` and `--#end` are left out of LumenLite.
GitHub Actions runs the tests on every push and pull request, and fails if
the generated files are out of date.

Lumen is also checked against real obfuscated scripts: 259 samples from
[terrorlua/obfuscator-samples](https://github.com/terrorlua/obfuscator-samples),
spread over 15 obfuscators and their versions. Each runs sandboxed in native
Luau and in Lumen, and the library calls it makes, its output, its return
values and its error are compared. 258 match exactly, in Lumen, LumenLite
and LumenLuau. The other one recurses deeper than Lumen allows (see
Limits). Compiled by `Lumen.toLuauBytecode` and run by native Luau, all 259
match.

```sh
lune run tests/corpus/run                                 # Lumen
lune run tests/corpus/run --loader dist/LumenLite.luau    # LumenLite
lune run tests/corpus/run --loader dist/LumenLuau.luau    # LumenLuau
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
  `debug` are replaced by script-aware versions. If the environment table
  holds the built-ins itself, they are swapped inside that table, so that
  `_G.getfenv` or walking the table finds the right ones. A script that
  reaches the built-ins some other way (through `__index` and a computed
  name, say) gets the real ones, which describe this module.
- On a coroutine that died from an error, `debug.info(co, level, "f")`
  returns nil once nothing else holds that function; native Luau keeps it
  for as long as the coroutine exists. Names, sources and lines are kept.
- Code that native Luau accepts can still be too deeply nested for Lumen to
  load, such as ten nested `(function() ... end)` each followed by hundreds
  of calls `()()...`: building it runs out of Luau stack, and Lumen returns
  nil and "stack overflow".
- Native Luau also refuses a function that needs more than 255 registers,
  which very deeply nested calls, tables or interpolated strings can reach
  (about 125 levels of `f(1, f(1, ...))`). Lumen has no registers and
  accepts them.
- Types are read and thrown away, exactly as when Roblox runs a script: type
  checking only happens in the editor.

## Contributing

Bug reports and pull requests are welcome: see
[CONTRIBUTING.md](CONTRIBUTING.md) for setup, the rules that keep Lumen
correct and fast, and how to add a test. Report security problems privately,
as described in [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).
