# 🚀 Getting Started

This page takes you from nothing to running your first script with Lumen in
a couple of minutes.

## 1. Get the module

Pick **one** of these:

| Option | How |
|---|---|
| **Release file** *(easiest)* | Download the `.rbxm` from the [releases page](https://github.com/DrewBokman/Lumen/releases) and drag it into Studio. |
| **Copy the source** | Create a ModuleScript and paste in [`dist/lumen/Lumen.luau`](https://github.com/DrewBokman/Lumen/blob/main/dist/lumen/Lumen.luau). |
| **Rojo / Wally-style setup** | Point your project at the file in `dist/` you want. Each module is self-contained. |

> [!NOTE]
> Every module is a **single ModuleScript with no dependencies**. You never
> need more than one file.

A good place for it is `ServerScriptService` (server only) or
`ReplicatedStorage` (if clients need it too).

## 2. Run a script

```lua
local Lumen = require(game.ServerScriptService.Lumen)

local fn, err = Lumen("print('Hello from Lumen!')")
if fn then
	fn()
else
	warn(err)
end
```

`Lumen(source)` has the same shape as the built-in `loadstring`: it returns a
function, or `nil` and an error message. The full shape is
`Lumen(source, env?, chunkName?, options?)`: the next steps cover each
argument.

## 3. Give it a name

The third argument names the script in error messages:

```lua
local fn, err = Lumen("local x = nil; return x.y", nil, "MyScript")
local ok, message = pcall(fn)
print(message) --> [string "MyScript"]:1: attempt to index nil with 'y'
```

Start the name with `=` to get a bare name: `"=MyScript"` gives
`MyScript:1: ...`.

## 4. Control what the script can see

Pass a table as the second argument and the script's globals live there:

```lua
local env = {
	print = print,
	game = game,
}

local fn = Lumen("greeting = 'hi'; print(greeting)", env)
fn()
print(env.greeting) --> hi
```

With no environment, the script gets a fresh table that falls back to the
Luau standard library and the Roblox globals. Read
[Environments and Sandboxing](Environments-and-Sandboxing) before running code
you didn't write.

## 5. Handle syntax errors

Syntax errors never throw from `Lumen(...)` — they come back as the second
value, in the format native Luau uses:

```lua
local fn, err = Lumen("if true then\n\tprint(1)", nil, "Broken")
print(err)
--> [string "Broken"]:2: 'end' expected (to close 'if' at line 1) near '<eof>'
```

If you'd rather throw, use `Lumen.run`:

```lua
local result = Lumen.run("return 1 + 2") --> 3
```

## 6. Stop a script that runs too long

Pass a limiter in the options (after the chunk name, or in its place). The
script is stopped when it passes a limit, or when you cancel it:

```lua
local limiter = Lumen.newLimiter({ timeout = 2, steps = 1e7 })
local fn, err = Lumen("while true do end", env, "Loop", { limiter = limiter })
local ok, message = pcall(fn)
print(limiter:status(), message) --> timeout  Script timeout: exhausted allowed execution time
```

`limiter:cancel()` stops it from anywhere, for good. Every option, and what a
limiter cannot stop, is on [Stopping Scripts](Stopping-Scripts).

## Quick recipes

<details>
<summary><b>An admin <code>:loadstring</code> command</b></summary>

```lua
local Lumen = require(game.ServerScriptService.Lumen)

local function runCommand(player, source)
	local env = { player = player, print = print, warn = warn, game = game }
	local limiter = Lumen.newLimiter({ timeout = 5 })
	local fn, err = Lumen(source, env, "=" .. player.Name, {
		limiter = limiter,
		maxSourceLength = 50000,
	})
	if not fn then
		return false, err
	end
	return pcall(fn)
end
```
</details>

<details>
<summary><b>Compile once, run many times</b></summary>

```lua
local proto = assert(Lumen.compile(source, "Shared"))

for _, player in game.Players:GetPlayers() do
	local fn = Lumen.load(proto, { player = player, print = print })
	task.spawn(fn)
end
```
</details>

<details>
<summary><b>Cancel a player's scripts when they leave</b></summary>

```lua
local limiters = {}

local function runFor(player, source)
	limiters[player] = limiters[player] or Lumen.newLimiter()
	local fn, err = Lumen(source, { print = print }, "=" .. player.Name, { limiter = limiters[player] })
	if fn then task.spawn(fn) else warn(err) end
end

game.Players.PlayerRemoving:Connect(function(player)
	local limiter = limiters[player]
	if limiter then
		limiter:cancel("Player left") -- every script loaded with it stops at its next check
		limiters[player] = nil
	end
end)
```
</details>

<details>
<summary><b>Compile on the server, run on the client</b></summary>

```lua
-- Server
local bytecode = Lumen.toBytecode(source, "ClientCode")
remote:FireClient(player, bytecode)

-- Client
remote.OnClientEvent:Connect(function(bytecode)
	local fn, err = Lumen(bytecode, env)
	if fn then fn() else warn(err) end
end)
```

See [Bytecode](Bytecode) for when this pays off.
</details>

---

**Next:** [Choosing a Module](Choosing-a-Module) · [API Reference](API-Reference)
