# 🔒 Environments and Sandboxing

Every script Lumen loads runs in **its own environment**. Globals it sets
never leak into yours or into another script's.

## The default environment

Call a module without an `env` and the script gets a fresh table whose missing
keys fall back to the Luau standard library and the Roblox globals.

```lua
local a = Lumen("x = 1")
local b = Lumen("return x")
a()
print(b()) --> nil  (each script has its own globals)
```

Behind that fallback is a **frozen table of built-ins behind a locked
metatable**, so one script cannot replace `print` (or anything else) for the
next.

> [!IMPORTANT]
> `_G` and `shared` are shared **on purpose**, as in Roblox. Anything a script
> puts there, other scripts can see.

## Your own environment

Pass a table and the script reads and writes its globals there. This is how
you decide exactly what a script may touch:

```lua
local env = {
	print = print,
	math = math,
	string = string,
	player = somePlayer,
}

local fn, err = Lumen(source, env, "UserScript")
```

Want "everything, plus a few extras"? Use `__index`:

```lua
local env = setmetatable({ player = somePlayer }, { __index = _G })
```

When you pass your own environment, `getfenv`, `setfenv`, `error` and `debug`
are replaced with **script-aware versions**, put in the environment table
itself, whether it holds the built-ins or reaches them through `__index`. So
`_G.getfenv`, `getfenv()[name]` and walking the table all find the
script-aware ones. A frozen environment cannot take them: don't freeze one
that holds or forwards to the real ones.

> [!WARNING]
> If your environment holds or forwards to the real `getfenv` and `setfenv`,
> level 0 works as for a native script: `getfenv(0)` is the environment of the
> thread running the script and `setfenv(0, t)` replaces it. Called from your
> code, that thread is yours. Run such a script in its own coroutine
> (`task.spawn(fn)`), or leave `getfenv` and `setfenv` out. Without an
> environment, level 0 is the script's own.

## Real `getfenv` and `setfenv`

Inside a script, `getfenv` and `setfenv` work on the script's own functions and
stack levels, per function, as in native Luau:

```lua
Lumen([[
	local function f() return marker end
	setfenv(f, { marker = "custom" })
	print(f()) --> custom
]])()
```

With the default environment they **cannot reach the host's environments**.

From the host, use the module's own functions:

```lua
local fn = Lumen(source)
Lumen.setfenv(fn, newEnv)       -- functions it creates afterwards inherit newEnv
local current = Lumen.getfenv(fn)
```

## The script sees its own stack

`debug.traceback`, `debug.info` and `error(message, level)` describe the
script's functions, names and lines — not Lumen's. Scripts that inspect
themselves (and most obfuscators do) behave as they do natively.

```lua
Lumen([[
	local function inner() error("boom", 2) end
	local function outer() inner() end
	outer()
]], nil, "=Demo")()
--> error: Demo:2: boom   (blames outer's line, as native Luau does)
```

## Security checklist

> [!CAUTION]
> Lumen isolates scripts **from each other**; it cannot make a script safe if
> you hand it dangerous things. A script can do anything its environment
> allows.

- ✅ Pass an explicit `env` for code from players or other untrusted sources,
  and put in it **only** what the script needs.
- ✅ Treat bytecode exactly like source code from the same sender — bytecode
  can do anything a script could.
- ✅ Wrap calls in `pcall` (or `task.spawn`) so a runtime error can't break your
  own code.
- ✅ Load untrusted code with a limiter, so an endless loop can't hang the
  server, and a `maxSourceLength`: see [Stopping Scripts](Stopping-Scripts).
- ❌ Don't give untrusted scripts `game`, `require`, `_G`/`shared`, remotes or
  `DataStoreService` unless you mean to.
- ❌ Don't rely on `__index = _G` for untrusted code; it hands over everything.

`tests/isolation.luau` checks these guarantees in four kinds of environment.
Found a way for a script to escape its environment or affect another script?
Please report it privately — see
[SECURITY.md](https://github.com/DrewBokman/Lumen/blob/main/SECURITY.md).

---

**Next:** [Bytecode](Bytecode) · [Limits](Limits)
