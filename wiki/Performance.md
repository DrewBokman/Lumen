# 📊 Performance

Lumen is fast at both jobs that matter: **getting a script ready** and
**running it**, and small in memory. Each chart below answers one question,
and the full numbers are at the end of the page.

| ⚡ Compiling | 🏎️ Running | 🪶 Memory | 🎯 Lumen's own tests |
|:---:|:---:|:---:|:---:|
| **2.8×** faster than Yueliang | **5.0×** faster than FiOne overall | **0.5 MB** kept by a required Lumen | **126 / 126** snippets |
| **36–54×** faster than the Luau compiler transpiled to Luau | **2.7–11×** per workload | 23 MB for loaders on the transpiled compiler | Adonis 83 · LuauVM 106 · vLuau 108 |

> [!NOTE]
> Every figure on this page comes from **one run** of `tests/benchmark`
> (2026-12-17, the code of v2.2.0), on one machine, **interpreted** (native
> code generation off), as Roblox runs ordinary scripts: times are the best
> of 3 runs (5 for compiling) within that run. Between two whole runs,
> figures moved by 3% at the median and up to about 30% for times of a few
> milliseconds, so gaps of 10% or less do not rank two loaders. Lower is
> better unless a chart says otherwise. The test snippets are Lumen's own,
> written to match what it was built for (error messages, tracebacks,
> `getfenv`), so they favour it; see [Comparison](Comparison#behaviour-snippets)
> for Luau's own conformance suite. See
> [How these were measured](#how-these-were-measured).

---

## How long does compiling take?

![Bar chart: milliseconds to compile a 1,050-line script. Native Luau 3.6, LumenVM 9.0, Lumen 23, LumenLite 25, LumenLuau 45, Adonis 65. vLuau 828 and LuauVM 1,253 are off the scale.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/compile.svg)

- **Lumen compiles 2.8× faster than Adonis**, which is the loader it replaces.
- **LumenVM's bar is mostly Luau's own compiler.** It loads bytecode that
  native Luau compiled, so only the loading is LumenVM's.
- vLuau and LuauVM run the *real* Luau compiler, transpiled to Luau. They
  are correct but **36× and 54× slower** than Lumen.

## How fast does code run?

![Bar chart: total milliseconds to run 12 workloads. Native Luau 510, Lumen 2,266, LumenLite 2,306, LumenVM 3,198, LumenLuau 3,413, Adonis 11,425, vLuau 12,466, LuauVM 15,267.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/runtime-total.svg)

Over the 12 workloads every loader completes, **Lumen takes 5.0× less time
than Adonis** and 5.5× less than vLuau (6.7× less than LuauVM).
LumenLuau and LumenVM run Luau bytecode, which spends more time moving values
between registers, so they are 1.4–1.5× behind Lumen (Lumen and LumenLite,
which run the same code, differ by 2%: noise).

### Per workload, against Adonis

![Bar chart: how many times faster Lumen runs than Adonis per workload, from 11× on caught errors down to 2.7× on coroutines.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/speedup-adonis.svg)

The biggest gains come where an interpreter loop hurts most: function calls,
recursion, caught errors and upvalue access. Lumen does those with a single
closure, while FiOne decodes and dispatches each instruction. Strings and
coroutines gain the least, because most of their time is spent in Luau's own
built-in functions.

### Per workload, against native Luau

![Bar chart: Lumen's time divided by native Luau's, from 1.2× on caught errors to 15.8× on sorting with a script comparator.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/vs-native.svg)

No Luau-in-Luau loader can match native Luau, and this chart shows the
remaining gap:

- **Close to native (1.2–2.7×)**: caught errors, coroutines, strings,
  iteration and string methods. These are dominated by built-in functions,
  which Lumen calls directly.
- **Furthest (10–16×)**: recursion, sorting with a script comparator, and
  module-level tables. These are many small script calls, each paying for a
  new frame table and two Luau stack frames (see
  [How It Works §5](How-It-Works#5-calls-entry-points-and-stack-depth)).

## Compile now, or load bytecode later?

![Bar chart: getting the script ready. Lumen from source 23 ms, Lumen loading Lumen bytecode 13 ms, LumenLuau from source 45 ms, LumenLuau loading Luau bytecode 5.3 ms, Adonis from source 65 ms.](https://raw.githubusercontent.com/DrewBokman/Lumen/main/wiki/images/ready.svg)

| If you… | Use | Why |
|---|---|---|
| compile and run once | `Lumen(source)` | making and then loading bytecode costs more than compiling directly |
| compile on the server and load on many clients | Lumen bytecode | saves about 40% of each load, and keeps Lumen's running speed |
| load many saved scripts that each run briefly | LumenLuau + Luau bytecode | loads **2.5× faster**, and keeps half the memory until it runs, because functions are prepared only when first called |
| run code for a long time | Lumen | its running speed lead keeps adding up |

More detail on the formats: [Bytecode](Bytecode).

---

## Against LuauCompila and Ouro

Running speed, as a slowdown against the stock Luau VM over 222 workloads
(lower is better). These come from LuauCompila's own benchmark, a separate
measurement on another machine, from a **single round**: gaps of about 5% or
less, such as Lumen against LuauCompila's VM interpreted, are within noise.

|  | Interpreted | Native code generation |
|---|---:|---:|
| LuauCompila BakedVM | 7.54× | 7.61× |
| **Lumen** | 8.17× | 9.59× |
| LuauCompila VM | 8.42× | 8.97× |
| **LumenVM** | 10.98× | 12.15× |
| Ouro | 25.08× | 18.30× |

Compile speed, size, compatibility and recursion depth are on the
[Comparison](Comparison) page.

## Memory

Source size says nothing about memory use, so the benchmark also measures
it, in the same run as the times above: what each module keeps once
required, what a loaded script keeps before and after it runs, what each
allocates on the way, and how much garbage the workloads make.

|  | Native | **Lumen** | **LumenLuau** | **LumenLite** | **LumenVM** (Luau bytecode) | Adonis (Yueliang + FiOne) | LuauVM | vLuau |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Module: memory it keeps after `require` (KB) | – | 483 (482–483) | 394 (392–396) | 441 (440–442) | 179 (178–182) | 258 (257–259) | 23,038 (23,035–23,040) | 23,732 (23,731–23,735) |
| Module: memory allocated by `require` (KB) | – | 545 | 460 | 489 | 227 | 308 | 23,363 | 24,028 |
| Loaded script (the 1,050-line one): memory each copy keeps, loaded (KB) | 140 | 1,351 | 757 | 1,351 | 757 | 3,090 | 3,377 | 2,671 (2,670–2,671) |
| Loaded script: memory each copy keeps after running once (KB) | 140 | 1,415 (1,415–1,416) | 2,170 | 1,415 (1,415–1,416) | 2,172 | 3,090 | 3,377 | 2,671 |
| Loaded script: memory allocated loading it (KB) | 148 | 5,975 | 10,519 | 5,975 | 1,645 | 9,021 | 103,970 | 63,044 |
| Loaded script: memory allocated running it once (KB) | 81 | 236 | 4,593 | 236 | 4,554 | 349 | 525 | 506 |
| Workloads: garbage made, one run of each of the 12 every loader completes (MB) | 43 | 323 | 431 | 323 | 389 | 823 for 10 of them; 2 made too much to measure | 924 for 10 of them; 2 made too much to measure | 789 for 10 of them; 2 made too much to measure |
| Workloads: share of their time spent collecting garbage (estimate) | 2% | 6% | 3% | 3% | 4% | 3% (of those 10) | 3% (of those 10) | 1% (of those 10) |

_Generated by `lune run tests/benchmark` on 2026-12-17, in the same run as the table above. Each loader is measured in fresh Lune processes, one per figure and round; median of 5 rounds, with the lowest and highest in brackets where they differ (most figures are the same in every round). Memory a module keeps and allocates is its first `require` in the process, not counting Luau's compiler. The loaded script is the 1,050-line one plus a call of each of its 150 functions, 10 copies held at once; Native Luau and LumenVM load it from bytecode compiled beforehand. "Keeps" is live memory once garbage is collected: repeated measurements agree within a few KB (per copy, a tenth of that). "Allocated" is every object made, garbage included, exact to the byte when no collection runs in between, which the measurement checks. Garbage and the share of time collecting it come from one run of each workload (best of 3 for times), in the first round only; timings vary by several percent, so read the share as ±5 points. A workload that made more garbage than fits between two collections (about 250 MB) cannot be measured. Luau cannot force a collection: `tests/memory.luau` explains how each figure is worked out._

What the numbers say:

- **Modules.** A required Lumen keeps about 0.5 MB and LumenVM 0.2 MB.
  LuauVM and vLuau carry the transpiled Luau compiler and keep about 23 MB
  each.
- **Loaded scripts.** Lumen turns the 1,050-line script into a tree of
  closures that keeps 1.35 MB, about 10 times native Luau's 140 KB of
  bytecode and functions. LumenVM keeps 0.76 MB while the script waits, and
  2.2 MB once every function has run, because it builds a function's
  closures on its first call. Adonis keeps 3.1 MB, LuauVM 3.4 MB, vLuau
  2.7 MB.
- **Garbage.** Over the 12 workloads, Lumen makes about 7.5 times the
  garbage native Luau does (323 MB against 43 MB) and LumenVM about 9 times;
  the other loaders make more than twice Lumen's on the workloads that can
  be measured, and two workloads each make too much to measure. Collecting
  it takes a few percent of the running time in every loader; Lumen and
  LumenLite, which run the same code, read 6% and 3%, which shows the
  estimate's noise.

### How memory is measured

Luau lets a script read the size of its heap (`collectgarbage("count")`),
but not force a full collection or count what it allocates, so
`tests/memory.luau` works both out from that one number:

- **Live memory** ("keeps"): it makes garbage of a known size until two
  collection cycles have finished (a weak table shows each one) and the
  sweep after them has freed everything it will, and repeats cycles until
  two in a row give the same figure (a deep stack can take several cycles
  to shrink). Repeated measurements agree within a few KB; per loaded copy,
  where 10 copies are measured together, within a few tenths of a KB.
- **Allocation**: it holds a 256 MB buffer, so that the collector stays
  idle for hundreds of megabytes, waits for a sweep to end, and reads the
  heap before and after. It then checks that no cycle finished in between
  and that nothing is being freed, and repeats the measurement if either
  fails. The figure is then exact, except that memory Luau frees without a
  collection (the old array of a table that grew) is not counted.
- **Fresh processes.** Every figure comes from a Lune process of its own,
  so that nothing an earlier measurement left behind is counted, and the
  module figures are each module's first `require`, as in a game. The
  table gives the median of 5 processes, with the range where it differs.
- **Garbage and time collecting it**: one run of each workload, with
  collections deferred (by the buffer) and, separately, best of 3 times
  without. A workload that makes more garbage than fits between two
  collections (about 250 MB) is left out and counted as too much to
  measure, rather than estimated. The share of time is a difference of two
  timings, so it is good to about ±5 points.
- **Not covered**: memory outside the Luau heap (Lune's own, native code),
  and Roblox, whose memory counters cannot be read the same way.

## Other measurements

| | Native | Lumen | LumenLite | LumenLuau | LumenVM | Adonis | LuauVM | vLuau |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Cold start: compile and run a 15-line script once (ms) | 0.05 | **0.23** | 0.24 | 0.69 | 0.38 | 0.69 | 12 | 8.3 |
| Time to `require` the module (ms) | – | 16 | 16 | 16 | **7.3** | 17 | 313 | 332 |
| Memory the module keeps once required (KB) | – | 483 | 441 | 394 | **179** | 258 | 23,038 | 23,732 |
| Deepest recursion (calls) | 19,994 | 9,993 | 9,993 | 9,991 | 9,991 | 6,662 | 6,663 | 19,993 |
| Compile `Lumen.luau` itself, 8,570 lines (ms) | 15 | 104 | 104 | 168 | 38 | can't parse | 4,305 | 3,267 |

Lumen can even run **itself**: the "Large code" rows of the full table load
`Lumen.luau` in each loader, then use it to compile and run code.

---

## The full table

<details>
<summary><b>Every benchmark, every loader (milliseconds)</b></summary>

|  | Native | **Lumen** | **LumenLuau** | **LumenLite** | **LumenVM** (Luau bytecode) | Adonis (Yueliang + FiOne) | LuauVM | vLuau |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Compile a 1,050-line script | 3.6 | 23 | 45 | 25 | 9.0 | 65 | 1,253 | 828 |
| That script: compile it to bytecode | 3.5 | 28 | 39 | – | 3.6 | – | – | – |
| That script: bytecode size | 53 KB | 36 KB | 52 KB | – | 53 KB | – | – | – |
| That script: load it from bytecode | 0.07 | 13 | 5.3 | – | 5.3 | – | – | – |
| Cold start: compile and run a 15-line script once | 0.05 | 0.23 | 0.69 | 0.24 | 0.38 | 0.69 | 12 | 8.3 |
| Closures and method calls | 18 | 175 | 236 | 167 | 232 | 1,124 | 1,334 | 1,232 |
| Recursive fib(24) | 4.7 | 47 | 80 | 51 | 82 | 389 | 467 | 420 |
| Caught errors | 184 | 223 | 468 | 235 | 472 | 2,463 | 2,555 | 449 |
| Tight arithmetic loop | 35 | 233 | 363 | 245 | 370 | 1,158 | 2,157 | 2,164 |
| Strings | 30 | 63 | 103 | 64 | 98 | 225 | 382 | 380 |
| Tables | 30 | 151 | 195 | 153 | 207 | 541 | 825 | 811 |
| Module-level table used in a function | 8.6 | 130 | 228 | 129 | 96 | 1,049 | 1,390 | 1,242 |
| Inheritance and method dispatch | 19 | 119 | 188 | 120 | 191 | – | 1,091 | 958 |
| Sort with a script comparator | 35 | 552 | 692 | 558 | 689 | 2,053 | 2,348 | 1,953 |
| Coroutines (resume and yield) | 64 | 93 | 111 | 96 | 111 | 247 | 298 | 299 |
| Varargs and select | 23 | 168 | 296 | 168 | 280 | 677 | 1,064 | 1,070 |
| Iteration (pairs, ipairs, next) | 33 | 82 | 149 | 85 | 143 | 316 | 539 | 508 |
| Floating-point math | 45 | 349 | 492 | 355 | 418 | 1,183 | 1,908 | 1,938 |
| String methods | 22 | 60 | 106 | 59 | 96 | – | 298 | 302 |
| Large code: compile `Lumen.luau` (8,570 lines of modern Luau) | 15 | 104 | 168 | 104 | 38 | can't parse | 4,305 | 3,267 |
| Large code: that `Lumen.luau` compiling the 1,050-line script | 23 | 202 | 282 | 202 | 253 | – | 1,038 | failed |
| Large code: that `Lumen.luau` running fib(18) | 2.7 | 37 | 62 | 36 | 53 | – | 215 | failed |
| Time to `require` the module | – | 16 | 16 | 16 | 7.3 | 17 | 313 | 332 |
| Lumen's own test snippets passed (out of 126; they favour Lumen) | – | 126 | 126 | 126 | 126 | 83 | 106 | 108 |
| Deepest recursion | 19,994 | 9,993 | 9,991 | 9,993 | 9,991 | 6,662 | 6,663 | 19,993 |

_Generated by `lune run tests/benchmark` on 2026-12-17. Interpreted (native code generation off), as Roblox runs ordinary scripts. Times in milliseconds, lower is better: best of 3 runs, or of 5 for compiling. Tests are the snippets in `tests/cases.luau`, compared with native Luau: Lumen's own tests, written alongside it, so they emphasise what it was built to match (error messages, tracebacks, `getfenv` and `setfenv`, iteration order) and favour it; they are not a neutral measure of correctness. No script or loader here can turn off Luau's fast built-ins for the others (see the top of `tests/benchmark.luau`)._

</details>

### Reading the table

- **Lumen and LumenLite** share a compiler, so they run at the same speed.
  **LumenLuau and LumenVM** share a runtime, so they do too.
- **LumenVM's column** runs bytecode from Luau's own compiler at `-O2`, which
  also inlines small functions. That explains its lead on "Module-level table".
- **vLuau** runs the real Luau compiler, transpiled to Luau
  (LuauCeption), with the Fiu bytecode interpreter. **LuauVM** is built the
  same way.
- **Adonis** (Yueliang + FiOne) fails two workloads and can't parse modern
  Luau.
- **Tests passed** counts Lumen's own snippets, which emphasise what Lumen
  was built to match, so the competitors' counts there understate them on
  ordinary code.

## How these were measured

- `tests/benchmark.luau` runs each loader on the same workloads
  (`tests/workloads.luau`) under Lune, takes the best of 3 runs (5 for
  compiling), measures memory, and rewrites the README tables. This page's
  tables are copied from one such run.
- Native code generation is off, as for ordinary Roblox scripts. Run with
  `--native` to see it on.
- The harness never calls `getfenv()`, because doing so would slow every
  chunk that shares its environment. No loader can turn off Luau's fast
  built-ins for the others.
- Timings vary between runs: comparing two whole runs on the same machine,
  figures moved by 3% at the median, 9% at the 90th percentile, and up to
  about 30% for times of a few milliseconds. Gaps of 10% or less between two
  loaders are within that noise.
- Memory is measured as described in [How memory is measured](#how-memory-is-measured).

```sh
lune run tests/fetch-competitors path/to/LuauVM.rbxm   # once; the path is optional
lune run tests/benchmark                               # updates the README table
lune run tests/benchmark --native                      # with native codegen; prints only
lune run tests/bytecode-benchmark                      # Luau bytecode runners only
python docs/charts.py                                  # redraws the charts on this page
```

---

**Next:** [How It Works](How-It-Works) · [Choosing a Module](Choosing-a-Module)
