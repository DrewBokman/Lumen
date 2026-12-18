<div align="center">

# ✨ Lumen

**A fast `loadstring` for Roblox — Luau compilers and runners written in Luau.**

[![Tests](https://github.com/DrewBokman/Lumen/actions/workflows/test.yml/badge.svg)](https://github.com/DrewBokman/Lumen/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/DrewBokman/Lumen?label=release&color=f5b301)](https://github.com/DrewBokman/Lumen/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/DrewBokman/Lumen/blob/main/LICENSE)
![Luau](https://img.shields.io/badge/written%20in-Luau-00a2ff)
![Lumen's own test snippets passed](https://img.shields.io/badge/own%20test%20snippets-126%2F126-brightgreen)

[**Getting Started**](Getting-Started) · [**Features**](Features) · [**Choosing a Module**](Choosing-a-Module) · [**API Reference**](API-Reference) · [**Performance**](Performance) · [**FAQ**](FAQ)

</div>

---

Lumen is a readable, much faster replacement for **Yueliang + FiOne**, the
`loadstring` that admin systems such as Adonis ship with. It understands
modern Luau syntax, and scripts behave as they do in native Luau — errors and
tracebacks included.

```lua
local Lumen = require(path.to.Lumen)

local fn, err = Lumen("print('hi')")
if fn then fn() else warn(err) end
```

## Why Lumen?

| Feature | What you get |
|---|---|
| ⚡ **Fast to compile** | About **2.8×** faster than Yueliang, and **36–54×** faster than loaders built on the real Luau compiler transpiled to Luau. |
| 🏎️ **Fast to run** | About **5×** faster than FiOne overall: scripts become closures, not bytecode decoded by an interpreter loop. LumenVM runs Luau bytecode about **4.5×** faster than Fiu. |
| 🪶 **Small in memory** | A required Lumen keeps about **0.5 MB**; loaders built on the transpiled Luau compiler keep about 23 MB. |
| 🧩 **Modern Luau** | Compound assignment, `continue`, if-expressions, `//`, string interpolation, types, attributes, generalized iteration, `0b`/`_` literals, `\x` `\u{}` `\z` escapes. |
| 🎯 **Useful errors** | `[string "MyScript"]:12: attempt to index nil with 'x'` — the same shape native `loadstring` gives, down to the exact line. |
| ⏱️ **Stoppable** | Limiters stop a script by steps, time or memory, or when you cancel it, in every module. A script's own `pcall` can't keep it running. |
| 🔒 **Sandboxed globals** | Each script gets its own environment. Built-ins are frozen behind a locked metatable, so one script cannot tamper with the next. |
| 🪞 **Real `getfenv` / `setfenv`** | Work on the script's own functions and stack levels, per function, as in native Luau. |
| 🔍 **Sees its own stack** | `debug.traceback`, `debug.info` and `error(msg, level)` describe the script's functions, not Lumen's. |
| 🛡️ **Battle-tested** | 258 of 259 samples from 15 obfuscators (Luraph, MoonSec, IronBrew, Prometheus, PSU, …) behave exactly as in native Luau. |

## The four modules

Each is **one ModuleScript with no dependencies**. Take it from
[`dist/`](https://github.com/DrewBokman/Lumen/tree/main/dist) or grab the
`.rbxm` from the [releases page](https://github.com/DrewBokman/Lumen/releases).

| Module | In one line |
|---|---|
| 🌟 **Lumen** | The default. Compiles source to closures; can save and load Lumen bytecode. Fastest at running code. |
| 🪶 **LumenLite** | Lumen without bytecode support — about 550 lines smaller, same speed. |
| 🧱 **LumenLuau** | Compiles source to **real Luau bytecode** and runs it with LumenVM. |
| ⚙️ **LumenVM** | Runs real Luau bytecode only. No compiler inside — the smallest and quickest to `require`. |

> [!TIP]
> Not sure which one you need? **Use Lumen.** See [Choosing a Module](Choosing-a-Module) for the details.

## Where to next?

- 🚀 **New here?** → [Getting Started](Getting-Started)
- ✅ **What can it do?** → [Features](Features), the complete list
- 📖 **Looking up a function?** → [API Reference](API-Reference)
- 🔒 **Running untrusted code?** → [Environments and Sandboxing](Environments-and-Sandboxing)
- ⏱️ **Need to stop or time out a script?** → [Stopping Scripts](Stopping-Scripts)
- 📦 **Sending code from server to client?** → [Bytecode](Bytecode)
- 📊 **Want the numbers?** → [Performance](Performance)
- 🆚 **Weighing it against LuauCompila or Ouro?** → [Comparison](Comparison)
- 🛠️ **Curious about the internals?** → [How It Works](How-It-Works)
- ⚠️ **Hit something odd?** → [Limits](Limits) and [FAQ](FAQ)
- 🤝 **Want to help?** → [Contributing](Contributing)
