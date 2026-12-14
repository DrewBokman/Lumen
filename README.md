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
- **Real Luau bytecode too.** A separate module, `LumenVM.luau`, runs the
  bytecode Luau's own compiler makes (`luau-compile --binary`, Lune's
  `luau.compile`), with the same errors, sandboxing and script-aware
  `debug` functions. See [LumenVM](#lumenvm-luau-bytecode).

## Files

| File | What it is |
|---|---|
| `Lumen.luau` | The full module, with bytecode support. |
| `LumenLite.luau` | The same compiler without the bytecode encoder and decoder (about 500 lines smaller). Use it when you never save or send bytecode. Generated from `Lumen.luau`. |
| `Lumen.min.luau`, `LumenLite.min.luau` | The same two modules minified: no comments or indentation, about a third smaller. Names and line breaks are kept. Generated. |
| `LumenVM.luau` | A separate module that runs real Luau bytecode. See [LumenVM](#lumenvm-luau-bytecode). |
| `tools/build.luau` | Makes `LumenLite.luau` and the minified files from `Lumen.luau` (`lune run tools/build`). |
| `tests/cases.luau` | The test snippets. |
| `tests/conformance.luau` | Checks both builds, the minified files and LumenVM against native Luau on those snippets. |
| `tests/benchmark.luau` | Times both builds and LumenVM against native Luau and other loaders, and rewrites the table below. |
| `tests/fetch-competitors.luau` | Downloads the other loaders for the benchmark into `tests/vendor/` (not committed). |
| `tests/studio-debug-check.luau` | Paste into the Roblox Studio command bar: compares `debug.traceback`, `debug.info` and `error(message, level)` in Lumen with native Luau. |
| `aftman.toml` | The Lune version the tools and tests use. |

Put either module in your game as a ModuleScript. Both have the same API,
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

## LumenVM: Luau bytecode

Lumen's bytecode is its own format. To run **real Luau bytecode**, the
binary output of Luau's compiler, use `LumenVM.luau`. It is a separate
module (it shares no code with Lumen) with the same shape of API:

```lua
local LumenVM = require(path.to.LumenVM)

local fn, err = LumenVM(bytecode)                     -- same shape as loadstring
local fn, err = LumenVM(bytecode, env, "MyScript")    -- your environment and chunk name
if fn then fn() else warn(err) end

LumenVM.setfenv(fn, newEnv)
local current = LumenVM.getfenv(fn)
```

Roblox scripts cannot compile to Luau bytecode themselves, so it comes from
outside the game: `luau-compile --binary script.luau` from the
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

**When to use it.** It loads faster than Lumen (no parsing: Luau's own
compiler did that), and it is the choice when what you have is Luau
bytecode. Lumen runs most code faster: its closures are built from the
syntax tree, which says more than registers do. See the LumenVM column in
[Benchmarks](#benchmarks).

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
   (for that, see [LumenVM](#lumenvm-luau-bytecode)).
4. **Compiler**: the syntax tree to a tree of Luau closures. Common shapes
   (`x + 1`, `t[i]`, `s = s + v`, `print(x)`, `{ x = a, y = b }`, ...) get
   specialised closures that read locals straight from the frame.

Running a script just calls those closures.

## Benchmarks

<!-- benchmark:start -->
|  | Native | **Lumen** | **LumenLite** | **LumenVM** (Luau bytecode) | Adonis (Yueliang + FiOne) | LuauVM | vLuau |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Compile a 1,050-line script | 3.7 | 20 (14 from bytecode) | 21 | 8.0 (4.5 from bytecode) | 62 | 1,365 | 888 |
| Closures and method calls | 18 | 209 | 207 | 249 | 1,105 | 1,384 | 1,243 |
| Recursive fib(24) | 4.8 | 57 | 58 | 84 | 365 | 484 | 408 |
| Caught errors | 196 | 462 | 465 | 466 | 2,498 | 2,646 | 456 |
| Tight arithmetic loop | 39 | 245 | 245 | 367 | 1,247 | 2,278 | 2,238 |
| Strings | 27 | 65 | 66 | 101 | 229 | 416 | 396 |
| Tables | 25 | 159 | 154 | 203 | 580 | 858 | 842 |
| Module-level table used in a function | 9.3 | 146 | 149 | 94 | 1,009 | 1,389 | 1,260 |
| Large code: compile `Lumen.luau` (5,423 lines of modern Luau) | 13 | 48 | 48 | 28 | can't parse | 3,504 | 2,589 |
| Large code: that `Lumen.luau` compiling the 1,050-line script | 17 | 181 | 183 | 180 | – | 686 | failed |
| Large code: that `Lumen.luau` running fib(18) | 3.2 | 47 | 47 | 60 | – | 221 | failed |
| Cost to `require` the module (time, memory allocated) | – | 16 ms, ~979 KB | 13 ms, ~485 KB | 7.3 ms, ~437 KB | 18 ms, ~-152 KB | 322 ms, ~25 MB | 341 ms, ~30 MB |
| Tests passed (out of 103) | – | 103 | 103 | 103 | 75 | 89 | 90 |
| Deepest recursion | 19,994 | 9,991 | 9,991 | 9,991 | 6,662 | 6,663 | 19,993 |

_Generated by `lune run tests/benchmark` on 2026-12-13. Interpreted (native code generation off), as Roblox runs ordinary scripts. Times in milliseconds, lower is better: best of 3 runs, or of 5 for compiling. Tests are the snippets in `tests/cases.luau`, compared with native Luau. No script or loader here can turn off Luau's fast built-ins for the others (see the top of `tests/benchmark.luau`)._
<!-- benchmark:end -->

Both builds share the same compiler, so they run at the same speed;
LumenLite is just smaller. LumenVM's compile time is Luau's own compiler
(native code) plus loading the bytecode; the figure in brackets is loading
alone. LuauVM and vLuau run the real Luau compiler,
transpiled to Luau (LuauCeption), with the Fiu bytecode interpreter.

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
Lumen          source    103/103 passed, scripts isolated, threads freed, nesting as native
Lumen          bytecode  103/103 passed
LumenLite      source    103/103 passed, scripts isolated, threads freed, nesting as native
Lumen.min      source    103/103 passed, scripts isolated, threads freed, nesting as native
LumenLite.min  source    103/103 passed, scripts isolated, threads freed, nesting as native
LumenVM        bytecode  scripts isolated, threads freed
Lumen          source    103/103 passed in a Roblox-like environment
LumenLite      source    103/103 passed in a Roblox-like environment
LumenVM        bytecode  103/103 passed in a Roblox-like environment
```

LumenVM runs each snippet compiled by Luau at every optimization level and
compares it with native Luau running the same bytecode.

"Scripts isolated" means a script loaded without an environment could not
change what the next one sees. "Threads freed" means coroutines that died
from an error are garbage collected. "Nesting as native" means code nested
just within native Luau's limit compiles and code just past it is refused.
The Roblox-like environment has frozen library tables and a locked
metatable, as Roblox gives scripts; behaviour that needs Roblox itself
(`task`, events, instances) is not covered, and
`tests/studio-debug-check.luau` checks the `debug` functions there by hand.

Only `Lumen.luau` is edited by hand. After changing it, run
`lune run tools/build` to regenerate `LumenLite.luau` and the minified
files: lines between `--#if FULL` and `--#end` are left out of LumenLite.
GitHub Actions runs the tests on every push and pull request, and fails if
the generated files are out of date.

Lumen is also checked against real obfuscated scripts: 259 samples from
[terrorlua/obfuscator-samples](https://github.com/terrorlua/obfuscator-samples),
spread over 15 obfuscators and their versions. Each runs sandboxed in native
Luau and in Lumen, and the library calls it makes, its output, its return
values and its error are compared. 258 match exactly, in Lumen and in
LumenLite. The other one recurses deeper than Lumen allows (see Limits).

```sh
lune run tests/corpus/run                            # Lumen
lune run tests/corpus/run --loader LumenLite.luau    # LumenLite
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
