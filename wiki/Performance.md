# 📊 Performance

Lumen is fast at both jobs that matter: **getting a script ready** and
**running it**. Each chart below answers one question, and the full numbers
are at the end of the page.

| ⚡ Compiling | 🏎️ Running | 🎯 Correctness |
|:---:|:---:|:---:|
| **3×** faster than Yueliang | **4.6×** faster than FiOne overall | **103 / 103** conformance tests |
| **45–70×** faster than the Luau compiler transpiled to Luau | **2.8–7.3×** per workload | Adonis 75 · LuauVM 89 · vLuau 90 |

> [!NOTE]
> All times come from one machine, **interpreted** (native code generation
> off), as Roblox runs ordinary scripts. The best of 3 runs (5 for compiling).
> Lower is better unless a chart says otherwise. See
> [How these were measured](#how-these-were-measured).

---

## How long does compiling take?

![Bar chart: milliseconds to compile a 1,050-line script. Native Luau 3.6, LumenVM 7.9, Lumen 20, LumenLite 21, LumenLuau 39, Adonis 66. vLuau 939 and LuauVM 1,369 are off the scale.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/compile.svg)

- **Lumen compiles 3.3× faster than Adonis**, which is the loader it replaces.
- **LumenVM's bar is mostly Luau's own compiler.** It loads bytecode that
  native Luau compiled, so only the loading is LumenVM's.
- LuauVM and vLuau run the *real* Luau compiler, transpiled to Luau. It is
  correct but **45–70× slower** than Lumen.

## How fast does code run?

![Bar chart: total milliseconds to run 12 workloads. Native Luau 474, Lumen 2,581, LumenLite 2,615, LumenVM 3,291, LumenLuau 3,446, Adonis 11,838, vLuau 13,130, LuauVM 16,057.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/runtime-total.svg)

Over the 12 workloads every loader completes, **Lumen takes 4.6× less time
than Adonis** and about 5–6× less than the transpiled-Luau loaders.
LumenLuau and LumenVM run Luau bytecode, which spends more time moving values
between registers, so they are about 1.3× behind Lumen.

### Per workload, against Adonis

![Bar chart: how many times faster Lumen runs than Adonis per workload, from 7.3× on module-level tables down to 2.8× on coroutines.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/speedup-adonis.svg)

The biggest gains come where an interpreter loop hurts most: function calls,
recursion, upvalue access and tight arithmetic. Lumen does those with a single
closure, while FiOne decodes and dispatches each instruction. Coroutines gain
the least, because most of their time is spent in Luau's own `resume` and
`yield`.

### Per workload, against native Luau

![Bar chart: Lumen's time divided by native Luau's, from 1.4× on coroutines to 19.1× on varargs.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/vs-native.svg)

No Luau-in-Luau loader can match native Luau, and this chart shows the
remaining gap:

- **Close to native (1.4–2.7×)**: coroutines, caught errors and strings.
  These are dominated by built-in functions, which Lumen calls directly.
- **Furthest (13–19×)**: varargs, sorting with a script comparator, and
  module-level tables. These are many small script calls, each paying for a
  new frame table and two Luau stack frames (see
  [How It Works §5](How-It-Works#5-calls-entry-points-and-stack-depth)).

## Compile now, or load bytecode later?

![Bar chart: getting the script ready. Lumen from source 20 ms, Lumen loading Lumen bytecode 13 ms, LumenLuau from source 39 ms, LumenLuau loading Luau bytecode 4.4 ms, Adonis from source 66 ms.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/ready.svg)

| If you… | Use | Why |
|---|---|---|
| compile and run once | `Lumen(source)` | making and then loading bytecode costs more than compiling directly |
| compile on the server and load on many clients | Lumen bytecode | saves about a third of each load, and keeps Lumen's running speed |
| load many saved scripts that each run briefly | LumenLuau + Luau bytecode | loads **3× faster**, because functions are prepared only when first called |
| run code for a long time | Lumen | its running speed lead keeps adding up |

More detail on the formats: [Bytecode](Bytecode).

---

## Against LuauCompila and Ouro

[LuauCompila](https://github.com/vantoanvh/LuauCompila) and
[Ouro](https://github.com/kohltastrophe/ouro) are ports of the Luau compiler
with their own virtual machines. These numbers come from LuauCompila's own
benchmark (its `Benchmarks/Run.mjs`, at commit `7bdfafc`, with Ouro at
`2e4090d`), with Lumen added as one more engine, on official Luau 0.750. They
are not produced by `tests/benchmark`, which runs on Lune and cannot load
either project.

Running speed: 222 workloads that every engine passes, as a slowdown against
the stock Luau VM (geometric mean, one round, lower is better). Lumen runs the
source; every other engine runs bytecode that Luau's own compiler made at
`-O2`.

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
| **LumenLuau** + **LumenVM** | 369 KB | 2 |
| LuauCompila compiler + VM | 577 KB | 20 |
| LuauCompila compiler + BakedVM | 10.6 MB | 149 |
| Ouro | 958 KB | 41 |

LuauCompila's BakedVM is the fastest of these and about forty times Lumen's
size. Lumen runs faster than LuauCompila's plain VM when interpreted and
slower with native code generation. LumenLuau's bytecode runs on the stock VM
but is never byte-for-byte what `luau-compile` writes: it has no `-O2`
inlining, register reuse or FASTCALL (see [[Limits]]).

## Other measurements

| | Native | Lumen | LumenLite | LumenLuau | LumenVM | Adonis | LuauVM | vLuau |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Cold start: compile and run a 15-line script once (ms) | 0.05 | **0.19** | 0.27 | 0.63 | 0.37 | 0.71 | 13 | 9.4 |
| Time to `require` the module (ms) | – | 16 | 12 | 16 | **7.1** | 18 | 320 | 339 |
| Deepest recursion (calls) | 19,994 | 9,991 | 9,991 | 9,991 | 9,991 | 6,662 | 6,663 | 19,993 |
| Compile `Lumen.luau` itself, 5,423 lines (ms) | 13 | 47 | 47 | 87 | 27 | can't parse | 3,580 | 2,663 |

Lumen can even run **itself**: the "Large code" rows of the full table load
`Lumen.luau` in each loader, then use it to compile and run code.

---

## The full table

<details>
<summary><b>Every benchmark, every loader (milliseconds)</b></summary>

|  | Native | **Lumen** | **LumenLuau** | **LumenLite** | **LumenVM** (Luau bytecode) | Adonis (Yueliang + FiOne) | LuauVM | vLuau |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Compile a 1,050-line script | 3.6 | 20 | 39 | 21 | 7.9 | 66 | 1,369 | 939 |
| That script: compile it to bytecode | 3.5 | 24 | 35 | – | 3.5 | – | – | – |
| That script: bytecode size | 53 KB | 36 KB | 54 KB | – | 53 KB | – | – | – |
| That script: load it from bytecode | 0.06 | 13 | 4.4 | – | 4.3 | – | – | – |
| Cold start: compile and run a 15-line script once | 0.05 | 0.19 | 0.63 | 0.27 | 0.37 | 0.71 | 13 | 9.4 |
| Closures and method calls | 18 | 191 | 236 | 202 | 232 | 1,159 | 1,510 | 1,303 |
| Recursive fib(24) | 4.8 | 61 | 80 | 57 | 81 | 389 | 500 | 434 |
| Caught errors | 194 | 458 | 464 | 466 | 466 | 2,520 | 2,597 | 481 |
| Tight arithmetic loop | 37 | 245 | 365 | 249 | 367 | 1,276 | 2,242 | 2,248 |
| Strings | 25 | 64 | 102 | 68 | 100 | 251 | 416 | 408 |
| Tables | 24 | 153 | 200 | 156 | 201 | 613 | 863 | 845 |
| Module-level table used in a function | 10 | 142 | 242 | 145 | 95 | 1,039 | 1,411 | 1,270 |
| Inheritance and method dispatch | 21 | 132 | 186 | 134 | 190 | – | 1,122 | 989 |
| Sort with a script comparator | 37 | 554 | 699 | 558 | 737 | 2,040 | 2,445 | 2,092 |
| Coroutines (resume and yield) | 68 | 93 | 112 | 93 | 112 | 259 | 324 | 314 |
| Varargs and select | 8.9 | 170 | 298 | 171 | 302 | 677 | 1,138 | 1,128 |
| Iteration (pairs, ipairs, next) | 9.8 | 95 | 149 | 97 | 150 | 330 | 538 | 559 |
| Floating-point math | 37 | 355 | 499 | 353 | 448 | 1,285 | 2,073 | 2,048 |
| String methods | 23 | 63 | 107 | 62 | 107 | – | 322 | 324 |
| Large code: compile `Lumen.luau` (5,423 lines of modern Luau) | 13 | 47 | 87 | 47 | 27 | can't parse | 3,580 | 2,663 |
| Large code: that `Lumen.luau` compiling the 1,050-line script | 17 | 181 | 238 | 181 | 178 | – | 737 | failed |
| Large code: that `Lumen.luau` running fib(18) | 3.1 | 47 | 62 | 49 | 60 | – | 234 | failed |
| Time to `require` the module | – | 16 | 16 | 12 | 7.1 | 18 | 320 | 339 |
| Tests passed (out of 103) | – | 103 | 103 | 103 | 103 | 75 | 89 | 90 |
| Deepest recursion | 19,994 | 9,991 | 9,991 | 9,991 | 9,991 | 6,662 | 6,663 | 19,993 |

_Generated by `lune run tests/benchmark` on 2026-12-13. Interpreted (native code generation off), as Roblox runs ordinary scripts. Times in milliseconds, lower is better: best of 3 runs, or of 5 for compiling. Tests are the snippets in `tests/cases.luau`, compared with native Luau. No script or loader here can turn off Luau's fast built-ins for the others (see the top of `tests/benchmark.luau`)._

</details>

### Reading the table

- **Lumen and LumenLite** share a compiler, so they run at the same speed.
  **LumenLuau and LumenVM** share a runtime, so they do too.
- **LumenVM's column** runs bytecode from Luau's own compiler at `-O2`, which
  also inlines small functions. That explains its lead on "Module-level table".
- **LuauVM and vLuau** run the real Luau compiler, transpiled to Luau
  (LuauCeption), with the Fiu bytecode interpreter.
- **Adonis** (Yueliang + FiOne) fails two workloads and can't parse modern
  Luau.

## How these were measured

- `tests/benchmark.luau` runs each loader on the same workloads
  (`tests/workloads.luau`) under Lune, takes the best of 3 runs (5 for
  compiling), and rewrites the README table.
- Native code generation is off, as for ordinary Roblox scripts. Run with
  `--native` to see it on.
- The harness never calls `getfenv()`, because doing so would slow every
  chunk that shares its environment. No loader can turn off Luau's fast
  built-ins for the others.
- Timings vary by about 10% between runs.

```sh
lune run tests/fetch-competitors path/to/LuauVM.rbxm   # once; the path is optional
lune run tests/benchmark                               # updates the README table
lune run tests/benchmark --native                      # with native codegen; prints only
lune run tests/bytecode-benchmark                      # Luau bytecode runners only
python docs/charts.py                                  # redraws the charts on this page
```

---

**Next:** [How It Works](How-It-Works) · [Choosing a Module](Choosing-a-Module)
