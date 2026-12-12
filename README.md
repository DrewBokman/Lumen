# Loadstring

A Luau compiler and runner written in Luau, for Roblox. It is a readable,
faster replacement for Yueliang + FiOne (the `loadstring` that admin systems
such as Adonis ship with), and it understands modern Luau syntax.

```lua
local Loadstring = require(path.to.Loadstring)

local fn, err = Loadstring("print('hi')")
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
| `Loadstring.luau` | The full module, with bytecode support. |
| `LoadstringNoBytecode.luau` | The same compiler without the bytecode encoder and decoder (about 500 lines smaller). |
| `tests/conformance.luau` | Checks the results of 55 snippets against native Luau. |

Put either module in your game as a ModuleScript.

## Usage

```lua
local Loadstring = require(path.to.Loadstring)

-- Same shape as the built-in loadstring:
local fn, err = Loadstring("print('hi')")

-- With your own environment and a name used in error messages:
local fn, err = Loadstring(source, { print = print, game = game }, "MyScript")

-- Parse once, run many times with different environments:
local proto, err = Loadstring.compile(source, "MyScript")
local a = Loadstring.load(proto, envA)
local b = Loadstring.load(proto, envB)

-- Compile, load and run in one call (throws on a syntax error):
local result = Loadstring.run(source, env)

-- Bytecode: compile on the server, run on a client (Loadstring.luau only).
local bytecode = Loadstring.toBytecode(source, "ClientCode") -- server
remote:FireClient(player, bytecode)
local fn, err = Loadstring(bytecode, env)                     -- client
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

Interpreted (as normal Roblox scripts run), on Lune 0.11.2 with native
code generation off. Times in milliseconds, lower is better.

| | Native | Yueliang + FiOne | **Loadstring** | LuauCeption + Fiu |
|---|---|---|---|---|
| Compile a 1,050-line script | 3.5 | 64 | **18** (11 from bytecode) | 858 – 1,278 |
| Closures and method calls | 17 | 1,146 | **210** | 1,206 – 1,320 |
| Recursive fib(24) | 4.8 | 417 | **69** | 418 – 474 |
| Arithmetic loop, 2M iterations | 36 | 1,263 | **241** | 2,372 – 2,387 |
| Strings | 33 | 250 | **61** | 402 – 406 |
| Tables, 200k records | 39 | 667 | **159** | 839 – 905 |
| Module-level table in a function | 9 | 1,090 | **158** | 1,289 – 1,409 |
| Module `require` cost | – | 15 ms | 9 ms | ~270 ms, ~24 MB |

## Tests

With [Lune](https://github.com/lune-org/lune) installed, from the repository
root:

```sh
lune run tests/conformance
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
