# 📊 Performance

Lumen is fast at both jobs that matter: **getting a script ready** and
**running it**. Each chart below answers one question, and the full numbers
are at the end of the page.

| ⚡ Compiling | 🏎️ Running | 🎯 Correctness |
|:---:|:---:|:---:|
| **2.3×** faster than Yueliang | **4.4×** faster than FiOne overall | **126 / 126** conformance tests |
| **24×** faster than the Luau compiler transpiled to Luau | **2.5–8.5×** per workload | Adonis 83 · vLuau 108 |

> [!NOTE]
> All times come from one machine, **interpreted** (native code generation
> off), as Roblox runs ordinary scripts. The best of 3 runs (5 for compiling).
> Lower is better unless a chart says otherwise. See
> [How these were measured](#how-these-were-measured).

---

## How long does compiling take?

![Bar chart: milliseconds to compile a 1,050-line script. Native Luau 5.2, LumenVM 11, Lumen 35, LumenLite 35, LumenLuau 55, Adonis 82. vLuau 841 is off the scale.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/compile.svg)

- **Lumen compiles 2.3× faster than Adonis**, which is the loader it replaces.
- **LumenVM's bar is mostly Luau's own compiler.** It loads bytecode that
  native Luau compiled, so only the loading is LumenVM's.
- vLuau runs the *real* Luau compiler, transpiled to Luau. It is
  correct but **24× slower** than Lumen.

## How fast does code run?

![Bar chart: total milliseconds to run 12 workloads. Native Luau 410, Lumen 2,322, LumenLite 2,371, LumenVM 3,047, LumenLuau 3,326, Adonis 10,122, vLuau 16,071.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/runtime-total.svg)

Over the 12 workloads every loader completes, **Lumen takes 4.4× less time
than Adonis** and about 7× less than vLuau.
LumenLuau and LumenVM run Luau bytecode, which spends more time moving values
between registers, so they are 1.3–1.4× behind Lumen.

### Per workload, against Adonis

![Bar chart: how many times faster Lumen runs than Adonis per workload, from 8.5× on module-level tables down to 2.5× on strings.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/speedup-adonis.svg)

The biggest gains come where an interpreter loop hurts most: function calls,
recursion, caught errors and upvalue access. Lumen does those with a single
closure, while FiOne decodes and dispatches each instruction. Strings and
coroutines gain the least, because most of their time is spent in Luau's own
built-in functions.

### Per workload, against native Luau

![Bar chart: Lumen's time divided by native Luau's, from 1.1× on coroutines to 17.9× on module-level tables.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/vs-native.svg)

No Luau-in-Luau loader can match native Luau, and this chart shows the
remaining gap:

- **Close to native (1.1–2.7×)**: coroutines, strings, iteration and caught errors.
  These are dominated by built-in functions, which Lumen calls directly.
- **Furthest (11–18×)**: recursion, sorting with a script comparator, and
  module-level tables. These are many small script calls, each paying for a
  new frame table and two Luau stack frames (see
  [How It Works §5](How-It-Works#5-calls-entry-points-and-stack-depth)).

## Compile now, or load bytecode later?

![Bar chart: getting the script ready. Lumen from source 35 ms, Lumen loading Lumen bytecode 20 ms, LumenLuau from source 55 ms, LumenLuau loading Luau bytecode 5.0 ms, Adonis from source 82 ms.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/ready.svg)

| If you… | Use | Why |
|---|---|---|
| compile and run once | `Lumen(source)` | making and then loading bytecode costs more than compiling directly |
| compile on the server and load on many clients | Lumen bytecode | saves about 40% of each load, and keeps Lumen's running speed |
| load many saved scripts that each run briefly | LumenLuau + Luau bytecode | loads **4× faster**, because functions are prepared only when first called |
| run code for a long time | Lumen | its running speed lead keeps adding up |

More detail on the formats: [Bytecode](Bytecode).

---

## Against LuauCompila and Ouro

Running speed, as a slowdown against the stock Luau VM over 222 workloads
(lower is better):

|  | Interpreted | Native code generation |
|---|---:|---:|
| LuauCompila BakedVM | 7.54× | 7.61× |
| **Lumen** | 8.17× | 9.59× |
| LuauCompila VM | 8.42× | 8.97× |
| **LumenVM** | 10.98× | 12.15× |
| Ouro | 25.08× | 18.30× |

Compile speed, size, compatibility and recursion depth are on the
[Comparison](Comparison) page.

## Other measurements

| | Native | Lumen | LumenLite | LumenLuau | LumenVM | Adonis | vLuau |
|---|---:|---:|---:|---:|---:|---:|---:|
| Cold start: compile and run a 15-line script once (ms) | 0.07 | **0.34** | 0.85 | 0.93 | 0.53 | 0.85 | 8.5 |
| Time to `require` the module (ms) | – | 30 | 26 | 27 | **12** | 29 | 721 |
| Deepest recursion (calls) | 19,994 | 9,993 | 9,993 | 9,991 | 9,991 | 6,662 | 19,993 |
| Compile `Lumen.luau` itself, 8,570 lines (ms) | 25 | 159 | 156 | 242 | 52 | can't parse | 3,204 |

Lumen can even run **itself**: the "Large code" rows of the full table load
`Lumen.luau` in each loader, then use it to compile and run code.

---

## The full table

<details>
<summary><b>Every benchmark, every loader (milliseconds)</b></summary>

|  | Native | **Lumen** | **LumenLuau** | **LumenLite** | **LumenVM** (Luau bytecode) | Adonis (Yueliang + FiOne) | vLuau |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Compile a 1,050-line script | 5.2 | 35 | 55 | 35 | 11 | 82 | 841 |
| That script: compile it to bytecode | 5.1 | 38 | 49 | – | 5.5 | – | – |
| That script: bytecode size | 53 KB | 36 KB | 52 KB | – | 53 KB | – | – |
| That script: load it from bytecode | 0.08 | 20 | 5.0 | – | 5.1 | – | – |
| Cold start: compile and run a 15-line script once | 0.07 | 0.34 | 0.93 | 0.85 | 0.53 | 0.85 | 8.5 |
| Closures and method calls | 18 | 191 | 256 | 203 | 259 | 1,196 | 1,471 |
| Recursive fib(24) | 5.2 | 57 | 92 | 60 | 92 | 451 | 535 |
| Caught errors | 28 | 75 | 155 | 77 | 154 | 584 | 348 |
| Tight arithmetic loop | 37 | 266 | 350 | 292 | 346 | 1,151 | 2,882 |
| Strings | 53 | 97 | 124 | 86 | 120 | 246 | 539 |
| Tables | 35 | 142 | 186 | 146 | 200 | 519 | 1,078 |
| Module-level table used in a function | 7.3 | 131 | 253 | 136 | 83 | 1,107 | 1,607 |
| Inheritance and method dispatch | 20 | 133 | 217 | 140 | 214 | – | 1,305 |
| Sort with a script comparator | 50 | 663 | 813 | 668 | 821 | 2,408 | 2,426 |
| Coroutines (resume and yield) | 81 | 92 | 115 | 92 | 112 | 250 | 361 |
| Varargs and select | 21 | 181 | 324 | 177 | 300 | 721 | 1,332 |
| Iteration (pairs, ipairs, next) | 37 | 76 | 153 | 81 | 144 | 336 | 669 |
| Floating-point math | 38 | 351 | 505 | 353 | 416 | 1,153 | 2,823 |
| String methods | 30 | 75 | 128 | 73 | 114 | – | 412 |
| Large code: compile `Lumen.luau` (8,570 lines of modern Luau) | 25 | 159 | 242 | 156 | 52 | can't parse | 3,204 |
| Large code: that `Lumen.luau` compiling the 1,050-line script | 32 | 270 | 367 | 254 | 317 | – | failed |
| Large code: that `Lumen.luau` running fib(18) | 3.1 | 40 | 63 | 41 | 68 | – | failed |
| Time to `require` the module | – | 30 | 27 | 26 | 12 | 29 | 721 |
| Tests passed (out of 126) | – | 126 | 126 | 126 | 126 | 83 | 108 |
| Deepest recursion | 19,994 | 9,993 | 9,991 | 9,993 | 9,991 | 6,662 | 19,993 |

_Generated by `lune run tests/benchmark` on 2026-12-17. Interpreted (native code generation off), as Roblox runs ordinary scripts. Times in milliseconds, lower is better: best of 3 runs, or of 5 for compiling. Tests are the snippets in `tests/cases.luau`, compared with native Luau. No script or loader here can turn off Luau's fast built-ins for the others (see the top of `tests/benchmark.luau`)._

_Not included in this run: LuauVM. Download them with `lune run tests/fetch-competitors`._

</details>

### Reading the table

- **Lumen and LumenLite** share a compiler, so they run at the same speed.
  **LumenLuau and LumenVM** share a runtime, so they do too.
- **LumenVM's column** runs bytecode from Luau's own compiler at `-O2`, which
  also inlines small functions. That explains its lead on "Module-level table".
- **vLuau** runs the real Luau compiler, transpiled to Luau
  (LuauCeption), with the Fiu bytecode interpreter. LuauVM is built the
  same way and was not part of this run.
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
