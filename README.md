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
  sets never leak into yours.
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
  (Luraph, MoonSec, IronBrew, Prometheus, PSU and others): 257 behave
  exactly as in native Luau. See [Tests](#tests).
- **Bytecode.** Compile on the server, send the string to a client and load
  it there without parsing again.

## Files

| File | What it is |
|---|---|
| `Lumen.luau` | The full module, with bytecode support. |
| `LumenLite.luau` | The same compiler without the bytecode encoder and decoder (about 500 lines smaller). Use it when you never save or send bytecode. |
| `Lumen.min.luau`, `LumenLite.min.luau` | The same two modules minified: no comments or indentation, about a third smaller. Names and line breaks are kept. |
| `tools/minify.luau` | Makes the minified files (`lune run tools/minify`). |
| `tests/cases.luau` | The test snippets. |
| `tests/conformance.luau` | Checks both builds, and the minified files, against native Luau on those snippets. |
| `tests/benchmark.luau` | Times both builds against native Luau and other loaders, and rewrites the table below. |
| `tests/fetch-competitors.luau` | Downloads the other loaders for the benchmark into `tests/vendor/` (not committed). |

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

## How it works

1. **Lexer**: source text to tokens.
2. **Parser**: tokens to a syntax tree. It also resolves every name to a
   local, an upvalue or a global.
3. **Bytecode** (optional): the resolved syntax tree to a compact binary
   string, and back.
4. **Compiler**: the syntax tree to a tree of Luau closures. Common shapes
   (`x + 1`, `t[i]`, `s = s + v`, `print(x)`, `{ x = a, y = b }`, ...) get
   specialised closures that read locals straight from the frame.

Running a script just calls those closures.

## Benchmarks

<!-- benchmark:start -->
|  | Native | **Lumen** | **LumenLite** | Adonis (Yueliang + FiOne) | LuauVM | vLuau |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Compile a 1,050-line script | 3.6 | 20 (12 from bytecode) | 19 | 67 | 1,354 | 908 |
| Closures and method calls | 18 | 218 | 223 | 1,236 | 1,397 | 1,283 |
| Recursive fib(24) | 4.5 | 71 | 63 | 412 | 483 | 446 |
| Tight arithmetic loop | 36 | 246 | 245 | 1,231 | 2,349 | 2,273 |
| Strings | 40 | 64 | 63 | 243 | 407 | 421 |
| Tables | 34 | 156 | 155 | 593 | 889 | 846 |
| Module-level table used in a function | 9.2 | 157 | 158 | 1,119 | 1,474 | 1,308 |
| Large code: compile `Lumen.luau` (4,837 lines of modern Luau) | 11 | 41 | 42 | can't parse | 3,252 | 2,309 |
| Large code: that `Lumen.luau` compiling the 1,050-line script | 20 | 183 | 176 | – | 690 | failed |
| Large code: that `Lumen.luau` running fib(18) | 3.6 | 79 | 79 | – | 369 | failed |
| Cost to `require` the module (time, memory allocated) | – | 13 ms, ~896 KB | 11 ms, ~444 KB | 10 ms, ~-13 KB | 280 ms, ~25 MB | 283 ms, ~23 MB |
| Tests passed (out of 99) | – | 99 | 99 | 74 | 87 | 88 |
| Deepest recursion | 19,994 | 9,991 | 9,991 | 6,662 | 6,663 | 19,993 |

_Generated by `lune run tests/benchmark` on 2026-12-13. Interpreted (native code generation off), as Roblox runs ordinary scripts. Times in milliseconds, lower is better: best of 3 runs, or of 5 for compiling. Tests are the snippets in `tests/cases.luau`, compared with native Luau._
<!-- benchmark:end -->

Both builds share the same compiler, so they run at the same speed;
LumenLite is just smaller. LuauVM and vLuau run the real Luau compiler,
transpiled to Luau (LuauCeption), with the Fiu bytecode interpreter.

To regenerate the table, from the repository root with
[Lune](https://github.com/lune-org/lune):

```sh
lune run tests/fetch-competitors path/to/LuauVM.rbxm   # once; the path is optional
lune run tests/benchmark                               # updates the table above
lune run tests/benchmark --native                      # with native code generation; prints only
```

## Tests

```sh
lune run tests/conformance
```

```
build          from      result
Lumen          source    99/99 passed
Lumen          bytecode  99/99 passed
LumenLite      source    99/99 passed
Lumen.min      source    99/99 passed
LumenLite.min  source    99/99 passed
```

Lumen is also checked against real obfuscated scripts: 259 samples from
[terrorlua/obfuscator-samples](https://github.com/terrorlua/obfuscator-samples),
spread over 15 obfuscators and their versions. Each runs sandboxed in native
Luau and in Lumen, and the library calls it makes, its output, its return
values and its error are compared. 257 match exactly. Of the other two, one
never finishes in native Luau either, and one recurses deeper than Lumen
allows (see Limits).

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
- Types are read and thrown away, exactly as when Roblox runs a script: type
  checking only happens in the editor.

## License

MIT. See [LICENSE](LICENSE).
