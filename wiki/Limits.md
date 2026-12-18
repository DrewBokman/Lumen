# ⚠️ Limits

Lumen aims to behave **exactly** like native Luau. Any difference not listed
here is a bug — please [report it](https://github.com/DrewBokman/Lumen/issues/new/choose).

## Recursion depth

| Runner | Deepest recursion |
|---|---:|
| Native Luau | ~20,000 |
| **Lumen (all modules)** | **~10,000** |
| Yueliang + FiOne | ~6,600 |

Each script call uses two Luau stack frames: the function, and the expression
or statement making the call.

## Error lines in multi-line expressions

A runtime error in an expression spanning several lines can name a line next
to the one native Luau would name.

## Built-ins reached indirectly

When you pass your own environment, `getfenv`, `setfenv`, `error` and `debug`
are replaced by script-aware versions, put in the environment table itself
whether it holds the built-ins or reaches them through `__index`. So
`rawget(getfenv(), "debug")` is not `nil`, as it would be natively. A
**frozen** environment cannot take them: a script reading one of these four
from it with a name made at run time gets the real one, which describes Lumen
rather than the script.

## Execution limits

A limiter cannot interrupt a single built-in call, measures memory only
approximately, and counts calls and loop turns rather than instructions. See
[Stopping Scripts](Stopping-Scripts#what-a-limiter-cant-do).

## `debug.info` on dead coroutines

On a coroutine that died from an error, `debug.info(co, level, "f")` returns
`nil` once nothing else holds that function; native Luau keeps it for as long
as the coroutine exists. Names, sources and lines are kept.

## Extremely deep nesting

Code that native Luau accepts can still be too deeply nested for Lumen to
load — for example ten nested `(function() ... end)` each followed by hundreds
of calls `()()...`. Building it runs out of Luau stack, and Lumen returns
`nil, "stack overflow"`.

## Register limit (LumenLuau only)

A function in Luau bytecode has at most 255 registers. Native Luau refuses a
function that needs more, which very deeply nested calls or tables reach
(about 126 levels of `f(1, f(1, ...))`). LumenLuau compiles to Luau
bytecode, so the limit applies to it, and it allocates registers almost, but
not exactly, as Luau does: a few shapes need more registers in LumenLuau,
so **LumenLuau refuses some scripts that native Luau compiles**.

| Script | Native Luau | Lumen / LumenLite | LumenLuau |
|---|---|---|---|
| Calls or tables nested about 126 deep (`f(1, f(1, ...))`) | ❌ refused | ✅ accepted (no registers) | ❌ refused, as native |
| Comparisons nested more than 127 deep (`(x == (x == ...))`) | ✅ compiled | ✅ accepted | ❌ **refused** |
| An interpolated string with more than 253 `{}` parts | ✅ compiled | ✅ accepted | ❌ **refused** |
| Keyed tables nested exactly 255 deep (`{x = {x = ...}}`) | ✅ compiled | ✅ accepted | ❌ **refused** (254 is fine) |
| Ordinary code, including functions with 250 locals or 1,000 `do local x end` blocks | ✅ | ✅ | ✅ |

The thresholds were found by compiling generated scripts of growing size
with both compilers (Luau's, as shipped in Lune 0.11.2, at `optimizationLevel` 1 and
2). Ordinary scripts are far from them, but generated or obfuscated code can
reach them. When LumenLuau refuses a script, it returns `nil` and Luau's
message (`Out of registers when trying to allocate ...`); Lumen and
LumenLite still load it.

This applies to **LumenLuau and the bytecode it makes** only. Lumen and
LumenLite compile to closures and have no registers. LumenVM has no compiler:
it runs whatever bytecode it is given, so bytecode from Luau's own compiler
is not affected.

## Not the bytes `luau-compile` writes (LumenLuau only)

LumenLuau's bytecode runs the same as `luau-compile`'s, but it is not the same
bytes. It has no fast calls to built-ins (`FASTCALL`), no inlining or loop
unrolling, and its register allocation differs from Luau's in places (see
[Register limit](#register-limit-lumenluau-only)). So:

- `optimizationLevel = 2` compiles as level 1, and `debugLevel = 2` as level 1
  (no local or upvalue names).
- A few deeply nested or very long expressions can run out of registers in
  LumenLuau where native Luau compiles them (see
  [Register limit](#register-limit-lumenluau-only)).
- `pairs` over a table that starts empty and is filled by assignments can go
  in a different order than natively, because Luau sizes such a table from
  the assignments that follow it.

## Classes

Classes are experimental in Luau itself (they need its
`DebugLuauUserDefinedClasses` flags), so they may change.

- A class or an object is a table underneath. A script that uses class
  syntax sees them as Luau does (`type(obj) == "object"`); a script with no
  class syntax that is handed one sees a table.
- LumenLuau compiles class syntax to bytecode that only LumenVM can run:
  Luau has no released bytecode for classes. LumenVM does not run the
  experimental class bytecode (version 100) that Luau's own compiler writes.
- In LumenLuau, comparing an object with a number or string says
  `attempt to compare table < number` where Luau says `object`.

## Values kept alive in registers (LumenVM only)

LumenVM keeps a function's registers in a table, so a value a running
function no longer uses can stay alive until that register is written again
or the function returns. A weak table can therefore hold an entry a little
longer than natively.

## `xpcall` handlers

An `xpcall` handler runs after the failing call has unwound, so
`debug.traceback()` inside it starts at the `xpcall`, not at the error.

## Types

Types are parsed and thrown away, exactly as when Roblox runs a script: type
checking only happens in the editor.

## LumenVM only

- `NATIVECALL` and Luau's experimental class instructions are refused.
- Vector constants need the `vector` library or Roblox's `Vector3`.

---

**Next:** [FAQ](FAQ) · [Contributing](Contributing)
