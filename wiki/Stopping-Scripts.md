# ⏱️ Stopping Scripts

Every module can stop a script that runs too long, uses too much memory, or
that you cancel, and can refuse source or bytecode that is too large to load.

**Jump to:** [Limiters](#limiters) · [What stops](#what-stops-and-how) · [Cancelling](#cancelling) · [Sharing](#one-limiter-many-scripts) · [Compile limits](#compile-limits) · [Cost](#cost) · [What it can't do](#what-a-limiter-cant-do)

---

## Limiters

Make a limiter and pass it in the options, which go after the chunk name (or
in its place):

```lua
local Lumen = require(path.to.Lumen)

local limiter = Lumen.newLimiter({
	steps = 1e7,       -- checks allowed: one per function call and one per loop turn
	timeout = 2,       -- seconds, from the script's first check
	memoryKB = 65536,  -- how far the Luau heap may grow while it runs (approximate)
	checkEvery = 256,  -- checks between looks at the clock, the heap and onCheck
	onCheck = nil,     -- function(limiter): return a value to stop with it
})

local fn, err = Lumen(source, env, "MyScript", { limiter = limiter })
local ok, result = pcall(fn)
if not ok then
	warn(limiter:status(), result) --> steps   Script exhausted its execution budget
end
```

Every field is optional: `Lumen.newLimiter()` makes one you can only cancel.
A bad field raises at once (`bad argument #1 to 'newLimiter' (steps must be a
positive integer)`), and so does an unknown one.

| Field | Meaning |
|---|---|
| `steps` | How many checks the script may pass. A check runs at the start of every script function and every turn of every loop. |
| `timeout` | Seconds of `os.clock()`, counted from the script's first check after the limiter was made or reset. Time spent yielded counts. |
| `memoryKB` | How far `gcinfo()` may grow above what it was at that first check. |
| `checkEvery` | How many checks pass between looks at the clock, the heap and `onCheck` (1 to 65536, default 256). Lower stops sooner after a limit is passed, and costs a little more. |
| `onCheck` | `function(limiter)`, called at those looks. Return anything but `nil` or `false` to stop the script with that value; in Roblox, read `Stats` here, say. |

| Method | |
|---|---|
| `limiter:cancel(reason?)` | Stop the script at its next check, for good. |
| `limiter:status()` | `nil`, `"steps"`, `"timeout"`, `"memory"`, `"check"` or `"cancelled"`. |
| `limiter:stepsUsed()` | Checks passed so far. |
| `limiter:reset()` | Refill `steps`, restart the clock, retake the memory baseline, and let a script stopped by one of those run again. Does nothing after `cancel`. |

`Lumen.newLimiter`, `LumenLite.newLimiter`, `LumenLuau.newLimiter` and
`LumenVM.newLimiter` all make the same thing: a limiter from any of them works
with all of them. Limiters are frozen; a script never sees one.

## What stops, and how

| Stop | Error value | `status()` |
|---|---|---|
| Too many steps | `"Script exhausted its execution budget"` | `"steps"` |
| Too long | `"Script timeout: exhausted allowed execution time"` | `"timeout"` |
| Too much memory | `"not enough memory"` | `"memory"` |
| `onCheck` returned a value | that value, as it is | `"check"` |
| `cancel(reason)` | `reason`, or `"Script cancelled"` | `"cancelled"` |

The errors carry no position, and a script can raise the same strings itself:
check `limiter:status()`, not the message.

**A script cannot get past a stop.** It is stopped:

- in every kind of loop (`while`, `repeat`, numeric and generic `for`,
  `continue`), and in recursion;
- inside callbacks a built-in calls: a `table.sort` comparator, a
  `string.gsub` function, `__index`, `__tostring`, `__call`, `__iter`;
- inside coroutines, including `coroutine.wrap`.

`pcall` or `xpcall` in the script catch a stop, but the next check stops the
script again. A script function that catches it and returns normally to your
code raises it there. Script functions your code calls later (a callback the
script registered) raise it too, until you `reset()`.

## Cancelling

`cancel` works whenever your code runs: from a function the script calls,
from another script or task while the script is yielded, or from `onCheck`.

```lua
local limiter = Lumen.newLimiter()
local fn = Lumen(source, env, "Plugin", { limiter = limiter })
task.spawn(fn)

-- later, when the player leaves:
limiter:cancel("Player left")
```

A script that never yields and never calls your code can only be stopped by
`steps`, `timeout`, `memoryKB` or `onCheck`, which is what they are for.

## One limiter, many scripts

One limiter can govern any number of loads, in any of the modules, from one
budget, as long as they run one at a time:

```lua
local limiter = Lumen.newLimiter({ steps = 1e6 })
local a = Lumen(sourceA, env, "A", { limiter = limiter })
local b = LumenVM(bytecodeB, env, "B", { limiter = limiter })
```

Give each script its own limiter to budget them apart.

## Compile limits

Two options refuse input before any work is done on it:

| Option | Where | Refuses |
|---|---|---|
| `maxSourceLength` | `compile`, `loadstring` / calling the module | source longer than that many bytes |
| `maxBytecodeLength` | `load`, `loadstring`, `fromBytecode`, `LumenVM` | bytecode longer than that many bytes |

```lua
local fn, err = Lumen(source, env, { chunkName = "=Chat", maxSourceLength = 10000 })
--> nil, "Chat: source is longer than the limit of 10000 bytes"
```

An unknown option is refused (`nil, "unknown option limitter"`) rather than
ignored, so a misspelt `limiter` cannot run a script without limits.

## Cost

Without a limiter, the modules make exactly the code they made before limits
existed: unlimited scripts run as fast as ever. With one, every function call
and loop turn costs one more small call: about 15 to 25% on code that calls
functions, up to about 60% on the tightest arithmetic loops.

## What a limiter can't do

- **Interrupt one built-in call.** A long `string.rep`, `table.concat`,
  `table.sort` without a comparator, a pattern that backtracks a lot, or a
  host function that blocks, runs to its end first.
- **Measure memory exactly.** `gcinfo()` is the whole Luau heap: anything
  else allocating meanwhile counts, and a collection can hide growth for a
  while. Use a `checkEvery` of 64 or less for memory.
- **Count instructions.** A step is a call or a loop turn, whatever it does,
  and the modules count slightly differently.
- **Follow a loader you hand the script.** Something in the environment that
  loads code (another Lumen, `require`) does not pass your limiter on.
- **Cross Actors.** A limiter cannot be shared in Parallel Luau.

See also [SECURITY.md](https://github.com/DrewBokman/Lumen/blob/main/SECURITY.md#what-limits-cannot-do).

---

**Next:** [Environments and Sandboxing](Environments-and-Sandboxing) · [API Reference](API-Reference)
