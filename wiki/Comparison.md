# 🆚 Comparison with other loaders

How Lumen compares with the two other projects that run Luau source inside
Luau: [LuauCompila](https://github.com/vantoanvh/LuauCompila) and
[Ouro](https://github.com/kohltastrophe/ouro). Both are ports of the Luau
compiler with their own virtual machines. LuauCompila ships two: a plain
`VM`, and `BakedVM`, which has a generated handler for each instruction
variant.

For Adonis (Yueliang + FiOne), LuauVM and vLuau, see
[Performance](Performance). The figures on this page come from a different
benchmark (LuauCompila's own, on another machine, described under
[How these were measured](#how-these-were-measured)), so compare them with
each other, not with the milliseconds on the Performance page.

## At a glance

|  | **Lumen** | LuauCompila | Ouro |
|---|---|---|---|
| Running speed, interpreted (× stock Luau) | 8.17× | 7.54× BakedVM, 8.42× VM | 25.08× |
| Running speed, native code generation | 9.59× | 7.61× BakedVM, 8.97× VM | 18.30× |
| Compile speed (× LuauCompila) | 0.79× own bytecode, 1.13× LumenLuau | 1.00× | 2.04× |
| Source size | 267 KB, 1 file | 577 KB with VM, 10.6 MB with BakedVM | 958 KB |
| Luau conformance files passed (of 36) | 33 | 26 | 30 |
| Behaviour snippets identical to stock (Lumen's own tests: they favour it) | 126 / 126 | 108 / 125 | 120 / 125 |
| Bytecode identical to `luau-compile` | 0 / 887 (LumenLuau) | 886 / 887 | 884 / 887 |
| Deepest recursion | ~9,994 | ~9,995 | ~19,997 |
| Runtime errors name the script's lines | yes | no | yes |

Lower is better in the three speed rows. The running-speed rows come from a
single benchmark round: gaps of about 5% or less (Lumen against LuauCompila's
VM, interpreted) are within noise and do not rank the engines; see
[How these were measured](#how-these-were-measured). The behaviour snippets
are Lumen's own tests and emphasise what it was built for (see
[Behaviour snippets](#behaviour-snippets)); Luau's conformance suite is the
neutral check.

"Lumen" in this table is the Lumen module (and LumenLite, which shares its
compiler), except where a row names LumenLuau or LumenVM. Lumen has no
register limit, so it accepts scripts that stock Luau compiles and more
(apart from [extremely deep nesting](Limits#extremely-deep-nesting)).
**LumenLuau does not accept everything stock Luau compiles**: it allocates
registers for expressions as Luau does, but keeps each local's register to
the end of its block, so a function with more than about 250 locals in one
block can exceed Luau's 255-register limit in LumenLuau while stock Luau,
which reuses the registers of locals no longer read, compiles it; see
[Limits](Limits#register-limit-lumenluau-only).

## Which one to use

| If you need… | Use | Why |
|---|---|---|
| A `loadstring` replacement inside Roblox that is small and quick to load | **Lumen** | One 267 KB file that keeps about 0.5 MB once required; level with LuauCompila's plain VM at running code when interpreted (a 3% gap, within noise) and behind it with native code generation; fastest to compile; most Luau conformance files passed (33 of 36). |
| The fastest running speed, whatever the size | LuauCompila with BakedVM | About 8% ahead of Lumen interpreted and 20% ahead with native code generation (one round), for about 10.6 MB of source. |
| Bytecode identical to what `luau-compile` writes | LuauCompila or Ouro | Both match upstream on nearly every script. LumenLuau matches on none. |
| To run Luau bytecode you already have | LuauCompila's VM, or **LumenVM** if size matters | The VM is faster (8.42× against 10.98×, well outside noise); LumenVM is 110 KB against 146 KB. |
| To make Luau bytecode from any script stock Luau compiles | LuauCompila or Ouro | LumenLuau can refuse a function stock Luau compiles: see [Limits](Limits#register-limit-lumenluau-only). |
| Very deep recursion | Ouro | It reaches stock Luau's depth; the others stop near 10,000. |

## Running speed

222 workloads that every engine passes, as a slowdown against the stock Luau
VM (geometric mean, lower is better). Lumen runs the source; every other
engine runs bytecode that Luau's own compiler made at `-O2`. This is a
**single round**, so there is no spread to report: treat gaps of about 5% or
less as ties. Interpreted, that makes Lumen and LuauCompila's VM level
(8.17× against 8.42×); the other gaps are larger.

|  | Interpreted | Native code generation | Workloads passed |
|---|---:|---:|---:|
| LuauCompila BakedVM | 7.54× | 7.61× | 223 / 223 |
| **Lumen** | 8.17× | 9.59× | 223 / 223 |
| LuauCompila VM | 8.42× | 8.97× | 223 / 223 |
| **LumenVM** | 10.98× | 12.15× | 223 / 223 |
| Ouro | 25.08× | 18.30× | 222 / 223 |

By category, interpreted:

| Category | Workloads | LuauCompila VM | BakedVM | Ouro | **Lumen** | **LumenVM** |
|---|---:|---:|---:|---:|---:|---:|
| Calls | 22 | 9.86× | 8.60× | 24.82× | 9.17× | 13.83× |
| Tables | 29 | 7.27× | 6.86× | 18.51× | **6.22×** | 7.93× |
| Loops | 27 | 11.63× | 9.77× | 35.73× | 12.27× | 16.23× |
| Strings | 23 | 4.12× | 3.69× | 11.57× | **3.62×** | 5.22× |
| Arithmetic | 21 | 13.29× | 10.93× | 36.84× | 12.75× | 15.89× |
| Closures | 18 | 11.93× | 10.74× | 29.27× | 13.06× | 15.42× |
| Metatables | 18 | 6.16× | 5.72× | 23.12× | 5.90× | 8.12× |
| Coroutines | 17 | 5.57× | 5.35× | 48.61× | 6.31× | 8.62× |
| Real-world programs | 34 | 9.37× | 8.77× | 24.97× | 9.49× | 12.72× |
| Ouro's own set | 13 | 9.53× | 7.97× | 19.55× | 8.49× | 12.41× |

Lumen leads on tables (9% ahead of BakedVM) and is level on strings and
metatables (gaps of 2–3%, within noise); it trails most on closures and
loops. It is faster than BakedVM on 85 of the 223 workloads, a count that
single-workload noise can move by a few. Lumen gains less from
native code generation than a bytecode loop does, which is why it falls
behind LuauCompila's plain VM in that column.

## Compile speed

Nine inputs, relative to LuauCompila's compiler (geometric mean of three
rounds, lower is better). "Identical" counts scripts whose bytecode equals
`luau-compile`'s at `-O2`, out of the 887 it compiles.

|  | Interpreted | Native code generation | Load and first compile | Identical to `luau-compile` |
|---|---:|---:|---:|---:|
| **Lumen** (own bytecode) | 0.79× | 1.25× | 18 ms | not Luau bytecode |
| LuauCompila | 1.00× | 1.00× | 36 ms | 886 |
| **LumenLuau** | 1.13× | 1.93× | 17 ms | 0 |
| Ouro | 2.04× | 2.99× | 50 ms | 884 (with its flags on) |

LumenLuau's bytecode runs on the stock Luau VM, but it is never
byte-for-byte what `luau-compile` writes: it has no `-O2` inlining, register
reuse or FASTCALL (see [Limits](Limits)). LumenLuau can also **refuse a
script that `luau-compile` accepts**: a function with more than about 250
locals in one block, or (in version 6 bytecode) keyed tables nested exactly
255 deep, need more than Luau's 255 registers in LumenLuau and not in Luau
(see [Limits](Limits#register-limit-lumenluau-only)). The nine inputs
here compile in both. Lumen and LumenLite have no registers, so the limit does
not apply to them, and LumenVM runs whatever bytecode it is given.

## Size

Luau source each project ships:

|  | Size | Files |
|---|---:|---:|
| **Lumen** (compiler and runtime) | 267 KB | 1 |
| **LumenLite** (the same, without Lumen bytecode) | 250 KB | 1 |
| **LumenLuau** + **LumenVM** | 370 KB | 2 |
| LuauCompila compiler + VM | 577 KB | 20 |
| LuauCompila compiler + BakedVM | 10.6 MB | 149 |
| Ouro | 958 KB | 41 |

BakedVM, the only engine clearly ahead of Lumen on speed, is about forty
times Lumen's size.

Source size is not memory use. What Lumen's modules keep in memory once
required and per loaded script, and what they allocate, is measured on the
[Performance](Performance#memory) page, against Adonis, LuauVM and vLuau;
LuauCompila and Ouro have not been measured that way, so this page does not
compare their memory.

## Compatibility with Luau

### Luau's own conformance suite

The 58 test files in the Luau repository, each run in its own process. Only
36 pass on stock Luau from the command line (the rest need C functions that
Luau's own test runner provides), so the counts are out of those 36.

|  | Passed, of 36 |
|---|---:|
| Stock Luau | 36 |
| **Lumen** | 33 |
| Ouro | 30 |
| LuauCompila (either VM) | 26 |

What Lumen fails:

| File | What fails |
|---|---|
| `calls.luau` | A tail call 10,000 levels deep. Luau has no true tail calls either, but allows about 20,000 nested calls; a Lumen call takes two of them, so it stops near 9,994. |
| `basic.luau` | `obj:Foo()` on a userdata that defines only `__namecall`, with no `__index`. Roblox instances define both, so they are not affected. |
| `errors.luau` | A stack overflow inside an `xpcall` error handler is reported differently. |

LuauCompila fails ten: most because its runtime errors name its own source
lines rather than the script's (a limitation its README lists), plus one
file it cannot load and one that times out. Ouro fails six, two of them
because it rejects `if local` and `while local` as shipped.

### Behaviour snippets

The snippets in `tests/cases.luau`, run on each engine and compared with
stock Luau: return values and the full text of error messages.

> [!WARNING]
> These are Lumen's own tests, written alongside it, so they favour it: they
> emphasise what Lumen was built to match (error messages, tracebacks,
> `getfenv` and `setfenv`, iteration order and closures). Read the counts as
> "how closely each engine matches stock Luau on those features", not as
> overall correctness; Luau's own suite above is the neutral measure.

|  | Identical to stock |
|---|---:|
| **Lumen** | 126 / 126 |
| Ouro | 120 / 125 |
| LuauCompila (either VM) | 108 / 125 |

LuauCompila differs on error positions and tracebacks, the order tables are
iterated in, and one result. Ouro differs on iteration order and some error
wording.

### Recursion depth

Non-tail recursion until the stack overflows:

|  | `1 + f()` | `1 + f(a, b, c)` | `1 + self:f(a)` |
|---|---:|---:|---:|
| Stock Luau | 19,994 | 19,994 | 19,994 |
| Ouro | 19,997 | 19,997 | 19,997 |
| LuauCompila (either VM) | 9,995 | 9,994 | 9,995 |
| **Lumen** | 9,994 | 9,992 | 9,994 |
| **LumenVM** | 9,993 | 9,993 | 9,993 |

Lumen, LumenVM and LuauCompila spend two host stack frames on each script
call. Ouro runs every script function inside one interpreter loop, so it
uses none.

## How these were measured

- **Machine and host:** one cloud machine (Intel Xeon 2.1 GHz, 4 threads),
  official Luau 0.750.
- **Versions:** LuauCompila at commit `7bdfafc`, Ouro at `2e4090d`, Lumen at
  `fa0425b` for speed and size, `f061692` for the conformance suite.
- **Speed and compile numbers** come from LuauCompila's own benchmark
  (`Benchmarks/Run.mjs`), with Lumen added as one more engine. The running
  speed figures are from a single round (no median or spread), so
  differences of about 5% or less between engines are within noise and are
  not used to rank them on this page; the ordering was the same across
  runs. Compile speed is the geometric mean of three rounds.
- **Conformance and behaviour** were run with each engine loading the same
  source in the same wrapper, compiled at optimization level 1.
- **Not covered:** anything specific to Roblox (instances, events, the task
  scheduler), which only runs inside Roblox, and how each project sandboxes
  a script from its host.
