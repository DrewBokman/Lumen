# 🧭 Choosing a Module

Lumen ships as four modules. All four pass every test and behave the same:
errors name the script's lines, each script gets its own environment, and
`getfenv`, `setfenv`, `debug.traceback`, `debug.info` and
`error(message, level)` describe the script's own functions.

> [!TIP]
> **If you're not sure, use Lumen.**

## At a glance

| Module | File | What it does | Use it when |
|---|---|---|---|
| 🌟 **Lumen** | `dist/lumen/Lumen.luau` | Compiles source to a tree of Luau closures and runs it. Can save a script as Lumen bytecode and load it back. | **The default.** You run scripts from source, or compile on one side and load on the other. Fastest at running code. |
| 🪶 **LumenLite** | `dist/lumen/LumenLite.luau` | Lumen without Lumen bytecode, ~550 lines smaller. | You only ever run from source and want the smaller module. |
| 🧱 **LumenLuau** | `dist/luau/LumenLuau.luau` | Compiles source to **real Luau bytecode** and runs it with LumenVM. | You need Luau's own bytecode format, or you load many saved scripts and each load must be quick. |
| ⚙️ **LumenVM** | `dist/luau/LumenVM.luau` | Runs **real Luau bytecode** from LumenLuau or Luau's own compiler. | You already have Luau bytecode and only need to run it. Smallest and quickest to `require`. |

## Decision guide

```mermaid
flowchart TD
    A([Start]) --> B{Do you already have<br/>Luau bytecode?}
    B -- Yes --> VM[⚙️ LumenVM]
    B -- No --> C{Do you need real<br/>Luau bytecode?}
    C -- Yes --> LL[🧱 LumenLuau]
    C -- No --> D{Many saved scripts,<br/>each loaded often,<br/>run briefly?}
    D -- Yes --> LL
    D -- No --> E{Ever compile on one side<br/>and load on the other?}
    E -- Yes --> L[🌟 Lumen]
    E -- No --> F{Want the smallest<br/>source-only module?}
    F -- Yes --> LT[🪶 LumenLite]
    F -- No --> L
```

## Two engines

- **Lumen and LumenLite** turn the syntax tree into a tree of Luau closures.
  Each closure knows a whole expression or statement:
  `s = s + i % 7 * 2` becomes *one* closure that reads and writes locals
  directly.
- **LumenLuau and LumenVM** run Luau bytecode. LumenVM turns each instruction
  into a closure the first time its function runs, and groups straight runs
  and loops. Bytecode spells the same statement out as several instructions
  passing values through registers, kept in a table — which is why it runs
  about **1.5× slower** than Lumen.

## Two bytecode formats

| | Lumen bytecode | Luau bytecode |
|---|---|---|
| Made by | `Lumen.toBytecode` | `LumenLuau.compile`, `luau-compile`, Lune |
| Read by | Lumen only | LumenVM, LumenLuau, native Luau, other Luau tools |
| Size (1,050-line script) | **36 KB** | 52 KB |
| Load time | 13 ms | **5.3 ms** (~2.5× faster) |
| What it is | Lumen's syntax tree, saved | Luau's own compiler format |

> [!NOTE]
> Bytecode changes how long a script takes to *get ready*, never how fast it
> *runs*. Lumen runs a script at the same speed whether it compiled the
> source or loaded Lumen bytecode, and so does LumenLuau.

## How they compare

A 1,050-line script, then 14 workloads (milliseconds; every figure is from
the full table on [Performance](Performance), one run; one machine,
interpreted, as Roblox runs scripts; timings vary by about 10% between
runs):

| | Lumen, from source | Lumen, via Lumen bytecode | LumenLuau, from source | LumenLuau, via Luau bytecode |
|---|---:|---:|---:|---:|
| Compile and load in one step | **23** | – | 45 | – |
| Compile to bytecode (once, e.g. on the server) | – | 28 | – | 39 |
| Load that bytecode (each time it is used) | – | 13 | – | **5.3** |
| Bytecode size | – | **36 KB** | – | 52 KB |
| Memory each loaded copy keeps | 1,351 KB; 1,415 once run | not measured | 757 KB; 2,170 once run | not measured |
| Running speed | **fastest** | **fastest** (same) | ~1.5× slower | ~1.5× slower (same) |

## In practice

| Your situation | Pick |
|---|---|
| Compile once, run once | `Lumen(source)` — making bytecode then loading it takes longer than compiling directly. |
| Compile on the server, load on clients | **Lumen** bytecode: saves about 40% of each load (13 ms vs 23) and keeps Lumen's running speed. |
| Many saved scripts, each loaded often and run briefly | **LumenLuau**: its bytecode loads about 2.5× faster, and a loaded copy keeps half the memory until it runs, which can outweigh slower running. |
| Code that runs for a long time | **Lumen**: its 1.5× lead (about 2× on caught errors and iteration) keeps growing. |
| Scripts that must not run into Luau's register limit | **Lumen**: it has no registers. LumenLuau refuses a few extreme scripts native Luau compiles ([Limits](Limits#register-limit-lumenluau-only)). |
| You need real Luau bytecode | **LumenLuau** to make it, **LumenVM** to run it. |

---

**Next:** [API Reference](API-Reference) · [Performance](Performance)
