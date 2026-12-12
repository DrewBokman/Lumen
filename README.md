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
  `MyScript:12: attempt to index nil with 'x'`. That also holds inside the
  script's own `pcall`, in callbacks and for scripts loaded from bytecode.
- **Sandboxed globals.** Each script gets its own environment; globals it
  sets never leak into yours.
- **Bytecode.** Compile on the server, send the string to a client and load
  it there without parsing again.

## Files

| File | What it is |
|---|---|
| `Lumen.luau` | The full module, with bytecode support. |
| `LumenLite.luau` | The same compiler without the bytecode encoder and decoder (about 500 lines smaller). Use it when you never save or send bytecode. |
| `tests/conformance.luau` | Checks both builds against native Luau on 55 snippets. |
| `tests/benchmark.luau` | Times both builds against native Luau. |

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

Interpreted (as normal Roblox scripts run), on Lune 0.11.2 with native code
generation off. Times in milliseconds, lower is better.

| | Native | Yueliang + FiOne | **Lumen** | **LumenLite** | LuauCeption + Fiu |
|---|---|---|---|---|---|
| Compile a 1,050-line script | 3.6 | 67 | **19** (11 from bytecode) | **18** | 844 – 1,298 |
| Closures and method calls | 18 | 1,155 | **215** | **217** | 1,229 – 1,394 |
| Recursive fib(24) | 4.4 | 411 | **69** | **65** | 437 – 496 |
| Arithmetic loop, 2M iterations | 35 | 1,286 | **246** | **249** | 2,225 – 2,232 |
| Strings | 32 | 243 | **62** | **62** | 390 – 394 |
| Tables, 200k records | 33 | 586 | **146** | **151** | 830 – 845 |
| Module-level table in a function | 8.8 | 1,081 | **160** | **161** | 1,311 – 1,413 |
| Module `require` cost | – | 15 ms | 9 ms | 8 ms | ~270 ms, ~24 MB |

Both builds share the same compiler, so they run at the same speed;
LumenLite is just smaller. "LuauCeption + Fiu" covers LuauVM and vLuau,
which run the real Luau compiler, transpiled to Luau, with the Fiu
interpreter.

## Tests

With [Lune](https://github.com/lune-org/lune) installed, from the repository
root:

```sh
lune run tests/conformance
```

```
build      from      result
Lumen      source    55/55 passed
Lumen      bytecode  55/55 passed
LumenLite  source    55/55 passed
```

```sh
lune run tests/benchmark            # interpreted, like normal Roblox scripts
lune run tests/benchmark --native   # with native code generation
```

```
Mode: interpreted

Compile a 1050-line script (ms, best of 5)
  native                       3.92
  Lumen                       21.34
  LumenLite                   20.24
  Lumen from bytecode         12.29   (33571 bytes of bytecode)

Run time (ms, best of 3)        native     Lumen LumenLite
closures and methods              17.1     215.9     216.5
recursive fib(24)                  4.5      70.4      69.8
arithmetic loop                   35.2     240.1     235.4
strings                           35.6      63.2      61.4
tables                            38.4     149.6     146.7
module table in a function         8.7     176.2     165.2
```

## Limits

- `getfenv`/`setfenv` inside the script see the host's environment, not the
  script's.
- An error reports the line of the innermost statement, call or index that
  failed, so a multi-line expression may report its first line.
- Recursion goes about 4,000 calls deep, fewer than native Luau (about 20,000).
- Types are read and thrown away. Nothing is type-checked.
- Bytecode from an older version of the module is rejected; save it again.

## License

MIT. See [LICENSE](LICENSE).
