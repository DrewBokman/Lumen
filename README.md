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
  `MyScript:12: attempt to index nil with 'x'`, down to the line of the
  operator, call or index that failed. That also holds inside the script's
  own `pcall`, in callbacks and for scripts loaded from bytecode.
- **Sandboxed globals.** Each script gets its own environment; globals it
  sets never leak into yours.
- **Real `getfenv`/`setfenv`.** They work on the script's own functions and
  stack levels, per function, as in native Luau. With the default
  environment they cannot reach the host's environments.
- **Bytecode.** Compile on the server, send the string to a client and load
  it there without parsing again.

## Files

| File | What it is |
|---|---|
| `Lumen.luau` | The full module, with bytecode support. |
| `LumenLite.luau` | The same compiler without the bytecode encoder and decoder (about 500 lines smaller). Use it when you never save or send bytecode. |
| `tests/cases.luau` | The test snippets. |
| `tests/conformance.luau` | Checks both builds against native Luau on those snippets. |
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
| Compile a 1,050-line script | 3.4 | 18 (11 from bytecode) | 18 | 63 | 1,254 | 835 |
| Closures and method calls | 17 | 197 | 202 | 1,127 | 1,302 | 1,162 |
| Recursive fib(24) | 4.4 | 59 | 59 | 384 | 452 | 393 |
| Tight arithmetic loop | 35 | 229 | 227 | 1,148 | 2,079 | 2,111 |
| Strings | 30 | 58 | 58 | 222 | 368 | 375 |
| Tables | 32 | 139 | 140 | 546 | 800 | 802 |
| Module-level table used in a function | 8.6 | 146 | 147 | 1,021 | 1,310 | 1,219 |
| Large code: compile `Lumen.luau` (4,364 lines of modern Luau) | 9.6 | 34 | 34 | can't parse | 2,732 | 1,948 |
| Large code: that `Lumen.luau` compiling the 1,050-line script | 18 | 160 | 160 | – | 617 | failed |
| Large code: that `Lumen.luau` running fib(18) | 3.4 | 61 | 62 | – | 327 | failed |
| Cost to `require` the module (time, memory allocated) | – | 11 ms, ~827 KB | 9.3 ms, ~404 KB | 9.5 ms, ~35 KB | 257 ms, ~25 MB | 257 ms, ~23 MB |
| Tests passed (out of 89) | – | 89 | 89 | 72 | 84 | 83 |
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
build      from      result
Lumen      source    89/89 passed
Lumen      bytecode  89/89 passed
LumenLite  source    89/89 passed
```

## Limits

- Recursion goes about 10,000 calls deep (Yueliang + FiOne: about 6,600),
  against about 20,000 in native Luau: each script call uses two Luau stack
  frames, the function and the expression or statement making the call.
- A runtime error in an expression spanning several lines can name a line
  next to the one native Luau would name.
- Types are read and thrown away, exactly as when Roblox runs a script: type
  checking only happens in the editor.

## License

MIT. See [LICENSE](LICENSE).
