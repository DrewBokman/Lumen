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
are replaced by script-aware versions — including inside the environment table
itself. A script that reaches the built-ins some *other* way (through
`__index` and a computed name, say) gets the real ones, which describe Lumen
rather than the script.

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

Native Luau refuses a function that needs more than 255 registers, which very
deeply nested calls, tables or interpolated strings can reach (about 125
levels of `f(1, f(1, ...))`).

| | Lumen / LumenLite | LumenLuau |
|---|---|---|
| > 255 registers | ✅ accepted (no registers) | ❌ refused, as native Luau |

So a script that loads in Lumen can fail to compile in LumenLuau.

## Types

Types are parsed and thrown away, exactly as when Roblox runs a script: type
checking only happens in the editor.

## LumenVM only

- `NATIVECALL` and the experimental class instructions are refused.
- Vector constants need the `vector` library or Roblox's `Vector3`.

---

**Next:** [FAQ](FAQ) · [Contributing](Contributing)
