# 🛠️ How It Works

All of Lumen's compilers share the first two steps, then split into two
engines.

```mermaid
flowchart LR
    S[/Source text/] --> LX[1 · Lexer]
    LX -->|tokens| P[2 · Parser]
    P -->|resolved syntax tree| SPLIT{ }

    SPLIT --> LB[3 · Lumen bytecode<br/><i>optional</i>]
    LB --> CC
    SPLIT --> CC[4 · Closure compiler]
    CC --> RUN1([🌟 Lumen / LumenLite<br/>tree of closures])

    SPLIT --> LBC[3 · Luau bytecode compiler]
    LBC -->|Luau bytecode| VM[4 · LumenVM]
    EXT[/luau-compile, Lune/] -.->|Luau bytecode| VM
    VM --> RUN2([🧱 LumenLuau / ⚙️ LumenVM<br/>closures per instruction])
```

## Shared front end

1. **Lexer** — source text to tokens.
2. **Parser** — tokens to a syntax tree. It also resolves every name to a
   *local*, an *upvalue* or a *global*, so nothing has to look names up at
   run time.

## Lumen and LumenLite: the closure compiler

3. **Lumen bytecode** *(optional, not in LumenLite)* — the resolved syntax tree
   to a compact binary string, and back.
4. **Closure compiler** — the syntax tree to a tree of Luau closures. Common
   shapes (`x + 1`, `t[i]`, `s = s + v`, `print(x)`, `{ x = a, y = b }`, …)
   get **specialised closures** that read locals straight from the frame.

Running a script just calls those closures. There is no loop decoding
instructions at run time — that is where most of the speed comes from.

```lua
-- s = s + i % 7 * 2  becomes ONE closure, roughly:
function(frame)
	frame[s] = frame[s] + frame[i] % 7 * 2
end
```

## LumenLuau: real Luau bytecode

3. **Luau bytecode compiler** (`src/LuauBytecode.luau`) — the syntax tree to
   Luau bytecode in one pass, with Luau's register allocation, jumps, upvalue
   capture and closure sharing.
4. **LumenVM** loads it.

## LumenVM: bytecode to closures, lazily

The first time a function is called, each of its instructions becomes a Luau
closure with its operands built in:

```text
ADD 3 1 2   →   function(s) s[8] = s[6] + s[7] return 12 end
```

On top of that:

- common pairs (`NAMECALL` + `CALL`, a constant + a comparison, `t[i].x`)
  become **one** closure;
- straight runs and loops are **grouped** into closures of their own;
- functions that never run are never translated.

Nothing is decoded while the script runs.

## The sandbox

`src/Sandbox.luau` holds the script-aware `getfenv`, `setfenv`, `error` and
`debug` stand-ins. The build includes it in both Lumen and LumenVM, so every
module shares one implementation. See
[Environments and Sandboxing](Environments-and-Sandboxing).

## Repository layout

```text
dist/                the modules, ready to use
  lumen/               Lumen.luau, LumenLite.luau
  luau/                LumenLuau.luau, LumenVM.luau
src/                 the files edited by hand; dist/ is made from them
  Lumen.luau           lexer, parser, closure compiler, Lumen bytecode
  LuauBytecode.luau    syntax tree to Luau bytecode (LumenLuau only)
  LumenVM.luau         the Luau bytecode runner
  Sandbox.luau         getfenv, setfenv, error and debug stand-ins
tools/build.luau     makes dist/ from src/  (lune run tools/build)
tests/               conformance, benchmarks, corpus
aftman.toml          the Lune version the tools and tests use
```

### How `dist/` is built

`lune run tools/build` regenerates every module from `src/`:

- lines between `--#if FULL` and `--#end` are left out of **LumenLite**;
- `--#include Sandbox.luau` in Lumen.luau and LumenVM.luau becomes the
  contents of `src/Sandbox.luau`;
- **LumenLuau** is Lumen.luau's header, lexer and parser, then
  `LuauBytecode.luau`, with LumenVM.luau inside.

---

**Next:** [Limits](Limits) · [Contributing](Contributing)
