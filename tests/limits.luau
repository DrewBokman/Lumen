-- Execution and compile limits test: every engine, with a limiter from
-- newLimiter, must stop a script that runs too many steps or too long,
-- uses too much memory, or that the host cancels; wherever the script is
-- (any loop shape, deep in calls, inside a callback a built-in made, in a
-- coroutine) and however it tries to carry on (pcall, returning normally to
-- the host). Checks:
--   loop shapes     every kind of loop and recursion is stopped
--   swallowing      pcall inside the script does not get past a stop
--   step count      a budget of exactly the steps a script takes runs it;
--                   one fewer stops it
--   timeout, memory, onCheck, cancel, reset, yield
--   sharing         one limiter governs loads in every engine together
--   fidelity        a limiter that never stops changes no result of the
--                   conformance cases
--   integrity       limiters and the modules are frozen; bad options refused
--   compile limits  maxSourceLength, maxBytecodeLength, closure limit,
--                   very long blocks
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/limits

local luau = require("@lune/luau")
local Lumen = require("../dist/lumen/Lumen")
local LumenLite = require("../dist/lumen/LumenLite")
local LumenLuau = require("../dist/luau/LumenLuau")
local LumenVM = require("../dist/luau/LumenVM")

local CASES = require("./cases")

local STEPS = "Script exhausted its execution budget"
local TIMEOUT = "Script timeout: exhausted allowed execution time"
local MEMORY = "not enough memory"

local failures, checks = 0, 0
local function check(ok, message)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL  " .. message)
	end
end

-- Every engine, as a host would load source with options.
local ENGINES = {
	{ name = "Lumen", module = Lumen, load = function(src, env, options)
		return Lumen(src, env, "=test", options)
	end },
	{ name = "Lumen bytecode", module = Lumen, load = function(src, env, options)
		return Lumen(assert(Lumen.toBytecode(src, "=test")), env, nil, options)
	end },
	{ name = "LumenLite", module = LumenLite, load = function(src, env, options)
		return LumenLite(src, env, "=test", options)
	end },
	{ name = "LumenLuau", module = LumenLuau, load = function(src, env, options)
		return LumenLuau(src, env, "=test", options)
	end },
	{ name = "LumenVM", module = LumenVM, load = function(src, env, options)
		return LumenVM(luau.compile(src, { optimizationLevel = 2 }), env, "=test", options)
	end },
}

-- An environment that reads the standard globals and `extra`.
local function envWith(extra)
	local env = setmetatable({}, { __index = getfenv() })
	for k, v in extra or {} do
		env[k] = v
	end
	return env
end

-- Loads `src` with `limiter` and calls it: pcall's results.
local function runLimited(engine, src, limiter, env)
	local fn, err = engine.load(src, env, { limiter = limiter })
	if not fn then
		return false, "load failed: " .. tostring(err)
	end
	return pcall(fn)
end

--------------------------------------------------------------------------------
-- Loop shapes and swallowing: each runs forever without a limit.

local FOREVER = {
	"while true do end",
	"repeat until false",
	"while true do continue end",
	"repeat local x = 1 continue until false",
	"for i = 1, math.huge do end",
	"for i = 1e15, 1, -1 do end",
	"for i = 1, math.huge do local f = function() return i end end",
	"for _ in function() return 1 end do end",
	"for _ in next, setmetatable({}, { __index = function() return 1 end }) do end local t = {} t[1] = t while true do end",
	"local t = setmetatable({}, { __iter = function() return function() return 1 end end }) for _ in t do end",
	"local n = 0 while n >= 0 do n += 1 end",
	"local function f(n) if n > 100 then return end f(n + 1) end while true do f(0) end",
	"local function f() pcall(f) pcall(f) end f()",
	"local function f() local ok = pcall(f) return f() end f()",
	"while true do pcall(function() while true do end end) end",
	"while true do pcall(error, 'x') end",
	"local ok = pcall(function() while true do end end) return 'escaped'",
	"local ok = xpcall(function() while true do end end, function(e) return e end) return 'escaped'",
	"table.sort({3, 2, 1, 5, 4}, function(a, b) while true do end end)",
	"local t = setmetatable({}, { __index = function() while true do end end }) return t.x",
	"return (string.gsub('abc', '.', function() while true do end end))",
	"local co = coroutine.wrap(function() while true do end end) co()",
	"local co = coroutine.create(function() while true do end end) local ok = coroutine.resume(co) while true do end",
	"while true do coroutine.wrap(function() for i = 1, 10 do coroutine.yield() end end)() end",
	"local s = 'x' while true do s = s:sub(1, 1) end",
}

for _, engine in ENGINES do
	for _, src in FOREVER do
		local limiter = engine.module.newLimiter({ steps = 20000 })
		local ok, err = runLimited(engine, src, limiter)
		check(not ok, `{engine.name}: not stopped: {src}`)
		check(limiter:status() == "steps", `{engine.name}: status {limiter:status()} for {src}`)
		-- coroutine.wrap adds a position (and in Lune a traceback) to any
		-- string error that passes through it.
		check(err == STEPS or (type(err) == "string" and string.find(err, STEPS, 1, true) ~= nil and string.find(src, "wrap", 1, true) ~= nil), `{engine.name}: message {err} for {src}`)
		check(limiter:stepsUsed() == 20000, `{engine.name}: {limiter:stepsUsed()} steps used for {src}`)
	end
end

-- A script function the host calls after a stop stops again.
for _, engine in ENGINES do
	local limiter = engine.module.newLimiter({ steps = 1000 })
	local fn = engine.load("local function cb() return 1 end callback = cb while true do end", nil, { limiter = limiter })
	local env = engine.module.getfenv(fn)
	check(not pcall(fn), engine.name .. ": loop not stopped")
	local ok, err = pcall(env.callback)
	check(not ok and err == STEPS, `{engine.name}: callback after stop gave {ok} {err}`)
end

--------------------------------------------------------------------------------
-- Step count: steps used is the same on every run, a budget of exactly that
-- many runs the script, and one fewer stops it at the last check.

local COUNTED = {
	"local s = 0 for i = 1, 1000 do s += i end return s",
	"local function f(n) if n == 0 then return 0 end return n + f(n - 1) end return f(100)",
	"local t = {} for i = 1, 50 do t[i] = i end local n = 0 for _, v in t do n += v end while n > 0 do n -= 100 end return n",
	"return 1",
}

for _, engine in ENGINES do
	for _, src in COUNTED do
		local probe = engine.module.newLimiter({ steps = 1e9 })
		local ok, expected = runLimited(engine, src, probe)
		check(ok, `{engine.name}: counted script failed: {expected}`)
		local used = probe:stepsUsed()
		check(used >= 1, `{engine.name}: {used} steps for {src}`)

		for _, every in { 1, 7, 256 } do
			local exact = engine.module.newLimiter({ steps = used, checkEvery = every })
			local ok2, value = runLimited(engine, src, exact)
			check(ok2 and value == expected, `{engine.name}: exact budget {used} (every {every}) gave {ok2} {value} for {src}`)
			check(exact:stepsUsed() == used, `{engine.name}: exact budget used {exact:stepsUsed()} of {used}`)

			if used > 1 then
				local short = engine.module.newLimiter({ steps = used - 1, checkEvery = every })
				local ok3, err = runLimited(engine, src, short)
				check(not ok3 and err == STEPS, `{engine.name}: budget {used - 1} (every {every}) gave {ok3} {err} for {src}`)
				check(short:stepsUsed() == used - 1, `{engine.name}: short budget used {short:stepsUsed()}`)
			end
		end
	end
end

-- A loop's steps grow with its turns, in every engine.
for _, engine in ENGINES do
	local function stepsFor(n)
		local limiter = engine.module.newLimiter()
		runLimited(engine, `local s = 0 for i = 1, {n} do s += i end`, limiter)
		return limiter:stepsUsed()
	end
	local a, b = stepsFor(1000), stepsFor(2000)
	check(b - a >= 1000, `{engine.name}: 1000 more turns took {b - a} more steps`)
end

--------------------------------------------------------------------------------
-- Timeout, memory, onCheck.

for _, engine in ENGINES do
	local limiter = engine.module.newLimiter({ timeout = 0.05 })
	local start = os.clock()
	local ok, err = runLimited(engine, "while true do end", limiter)
	local took = os.clock() - start
	check(not ok and err == TIMEOUT and limiter:status() == "timeout", `{engine.name}: timeout gave {ok} {err}`)
	check(took < 1, `{engine.name}: timeout of 0.05s took {took}s`)

	-- The clock starts at the first check, not when the limiter is made.
	local late = engine.module.newLimiter({ timeout = 0.2 })
	local wait = os.clock() + 0.3
	repeat until os.clock() > wait
	local fn = engine.load("local s = 0 for i = 1, 1000 do s += i end return s", nil, { limiter = late })
	check(select(2, pcall(fn)) == 500500, engine.name .. ": timeout counted from before the first check")

	local heavy = engine.module.newLimiter({ memoryKB = 4096, checkEvery = 16 })
	ok, err = runLimited(engine, "local t = {} while true do t[#t + 1] = table.create(64, 1) end", heavy)
	check(not ok and err == MEMORY and heavy:status() == "memory", `{engine.name}: memory gave {ok} {err} {heavy:status()}`)

	local calls = 0
	local stopValue = { "a table, passed through as it is" }
	local watched
	watched = engine.module.newLimiter({
		checkEvery = 100,
		onCheck = function(l)
			calls += 1
			check(l == watched, engine.name .. ": onCheck not given its limiter")
			return if calls == 5 then stopValue else nil
		end,
	})
	ok, err = runLimited(engine, "while true do end", watched)
	check(not ok and rawequal(err, stopValue) and watched:status() == "check", `{engine.name}: onCheck stop gave {ok} {err}`)
	check(calls == 5, `{engine.name}: onCheck called {calls} times`)
end

--------------------------------------------------------------------------------
-- Cancel and reset.

for _, engine in ENGINES do
	local limiter = engine.module.newLimiter()
	local env = envWith({
		stopper = function()
			limiter:cancel("host says stop")
		end,
	})
	local fn = engine.load("local n = 0 while true do n += 1 if n == 50 then stopper() end end", env, { limiter = limiter })
	local ok, err = pcall(fn)
	check(not ok and err == "host says stop" and limiter:status() == "cancelled", `{engine.name}: cancel gave {ok} {err}`)
	-- Cancelling is for good: reset does not undo it, and nothing runs.
	limiter:reset()
	ok, err = pcall(fn)
	check(not ok and err == "host says stop" and limiter:status() == "cancelled", `{engine.name}: reset undid a cancel`)

	-- Cancelled before it starts: the first check stops it.
	local early = engine.module.newLimiter()
	early:cancel()
	ok, err = runLimited(engine, "return 1", early)
	check(not ok and err == "Script cancelled", `{engine.name}: cancel before start gave {ok} {err}`)

	-- reset() refills a spent budget.
	local budget = engine.module.newLimiter({ steps = 500 })
	local looping = engine.load("local s = 0 for i = 1, 300 do s += i end return s", nil, { limiter = budget })
	check(select(2, pcall(looping)) == 45150, engine.name .. ": first run within budget failed")
	check(not pcall(looping) and budget:status() == "steps", engine.name .. ": second run not stopped")
	budget:reset()
	check(budget:status() == nil and budget:stepsUsed() == 0, engine.name .. ": reset did not clear the stop")
	check(select(2, pcall(looping)) == 45150, engine.name .. ": run after reset failed")
end

--------------------------------------------------------------------------------
-- Yielding: a script suspended in a coroutine stops when it resumes.

for _, engine in ENGINES do
	local limiter = engine.module.newLimiter()
	local fn = engine.load("while true do coroutine.yield(1) end", nil, { limiter = limiter })
	local co = coroutine.create(fn)
	check(select(2, coroutine.resume(co)) == 1, engine.name .. ": did not yield")
	check(select(2, coroutine.resume(co)) == 1, engine.name .. ": did not yield again")
	limiter:cancel()
	local ok, err = coroutine.resume(co)
	-- Lune's coroutine.resume adds "runtime error: " and a traceback to any
	-- error that ends a coroutine, native code's too.
	check(not ok and string.find(err, "Script cancelled", 1, true) ~= nil and limiter:status() == "cancelled", `{engine.name}: resumed after cancel gave {ok} {err}`)
	check(coroutine.status(co) == "dead", engine.name .. ": coroutine not dead after cancel")
end

--------------------------------------------------------------------------------
-- Sharing: one limiter, loads in every engine, one budget.

do
	local shared = Lumen.newLimiter({ steps = 5000 })
	local fns = {}
	for i, engine in ENGINES do
		fns[i] = engine.load("local s = 0 for i = 1, 400 do s += i end return s", nil, { limiter = shared })
		check(fns[i] ~= nil, engine.name .. ": did not take another engine's limiter")
	end
	local ran = 0
	for _ = 1, 10 do
		for _, fn in fns do
			if pcall(fn) then
				ran += 1
			end
		end
	end
	check(shared:status() == "steps", "shared limiter did not stop")
	check(ran >= 5 and ran < 50, `shared limiter let {ran} runs finish`)
	check(shared:stepsUsed() == 5000, `shared limiter used {shared:stepsUsed()}`)
end

--------------------------------------------------------------------------------
-- Fidelity: a limiter that never stops changes no result.

local function serialize(value, depth)
	depth = depth or 0
	if type(value) == "table" and depth < 3 then
		local keys = {}
		for k in value do
			table.insert(keys, k)
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		local out = {}
		for _, k in keys do
			table.insert(out, tostring(k) .. "=" .. serialize(value[k], depth + 1))
		end
		return "{" .. table.concat(out, ",") .. "}"
	elseif type(value) == "number" then
		return string.format("%.14g", value)
	elseif type(value) == "string" then
		return value
	elseif type(value) == "function" or type(value) == "thread" or type(value) == "table" then
		return type(value)
	end
	return tostring(value)
end

local function results(fn)
	local packed = table.pack(pcall(fn))
	local out = {}
	for i = 1, packed.n do
		out[i] = serialize(packed[i])
	end
	return table.concat(out, " | ")
end

for _, engine in ENGINES do
	local same = 0
	for index, src in CASES do
		local plain = engine.load(src, envWith(), nil)
		local limiter = engine.module.newLimiter({ steps = 1e12, timeout = 1e6, memoryKB = 1e9, checkEvery = 3 })
		local limited = engine.load(src, envWith(), { limiter = limiter })
		if plain and limited then
			local a, b = results(plain), results(limited)
			if a == b then
				same += 1
			else
				check(false, `{engine.name}: case {index} differs with a limiter:\n  {a}\n  {b}`)
			end
		else
			check(plain == nil and limited == nil, `{engine.name}: case {index} loads only one way`)
			same += 1
		end
	end
	check(same == #CASES, `{engine.name}: {same}/{#CASES} cases unchanged`)
	print(`{engine.name}: {same}/{#CASES} cases unchanged with a limiter`)
end

--------------------------------------------------------------------------------
-- Integrity: nothing can change a limiter or a module from outside.

for _, M in { Lumen, LumenLite, LumenLuau, LumenVM } do
	local limiter = M.newLimiter({ steps = 10 })
	check(table.isfrozen(limiter), "limiter not frozen")
	check(not pcall(function()
		(limiter :: any).cancel = nil
	end), "limiter field could be set")
	check(table.isfrozen(getmetatable(limiter)) and table.isfrozen(getmetatable(limiter).__index), "limiter methods not frozen")
	check(tostring(limiter) == "Limiter", "limiter tostring")
	check(not pcall(function()
		(M :: any).loadstring = nil
	end), "module could be changed")
	check(not pcall(limiter.status, {}), "status accepted a table that is not a limiter")

	for _, bad in {
		{ steps = 0 },
		{ steps = 1.5 },
		{ steps = "10" },
		{ timeout = -1 },
		{ timeout = 0 / 0 },
		{ memoryKB = 0 },
		{ checkEvery = 0 },
		{ checkEvery = 70000 },
		{ onCheck = 1 },
		{ step = 10 },
	} do
		check(not pcall(M.newLimiter, bad), "newLimiter accepted a bad option")
	end
	check(not pcall(M.newLimiter, 5), "newLimiter accepted a number")
	check(pcall(M.newLimiter, { steps = math.huge }), "newLimiter refused steps = math.huge")
end

for _, engine in ENGINES do
	local fn, err = engine.load("return 1", nil, { limitter = Lumen.newLimiter() })
	check(fn == nil and err == "unknown option limitter", `{engine.name}: misspelt option gave {fn} {err}`)
	fn, err = engine.load("return 1", nil, { limiter = { steps = 1 } })
	check(fn == nil and type(err) == "string", `{engine.name}: a table that is not a limiter was taken`)
end

--------------------------------------------------------------------------------
-- Compile limits.

for _, M in { Lumen, LumenLite, LumenLuau } do
	local fn, err = M("return 1 + 1", nil, "=x", { maxSourceLength = 5 })
	check(fn == nil and err == "x: source is longer than the limit of 5 bytes", `maxSourceLength gave {err}`)
	fn = M("return 1 + 1", nil, "=x", { maxSourceLength = 12 })
	check(fn ~= nil and fn() == 2, "maxSourceLength refused source of exactly its length")
	fn, err = M("return 1", nil, { chunkName = "=named", maxSourceLength = 1 })
	check(fn == nil and err == "named: source is longer than the limit of 1 bytes", `options in chunkName's place gave {err}`)
	local proto
	proto, err = M.compile("return 1 + 1", "=x", { maxSourceLength = 5 })
	check(proto == nil and type(err) == "string", "compile ignored maxSourceLength")
	check(M("return 1", nil, "=x", { maxSourceLength = 0 }) == nil, "maxSourceLength = 0 taken")
end

do
	local bytecode = assert(Lumen.toBytecode("return 1 + 1"))
	local fn, err = Lumen(bytecode, nil, nil, { maxBytecodeLength = 10 })
	check(fn == nil and err == "bytecode is longer than the limit of 10 bytes", `Lumen maxBytecodeLength gave {err}`)
	check(Lumen.load(bytecode, nil, { maxBytecodeLength = #bytecode }) ~= nil, "Lumen refused bytecode of exactly the limit")
	check(Lumen.fromBytecode(bytecode, { maxBytecodeLength = 10 }) == nil, "fromBytecode ignored maxBytecodeLength")

	local vmBytecode = luau.compile("return 1 + 1")
	fn, err = LumenVM(vmBytecode, nil, "=v", { maxBytecodeLength = 10 })
	check(fn == nil and err == "v: bytecode is longer than the limit of 10 bytes", `LumenVM maxBytecodeLength gave {err}`)
	fn = LumenLuau(vmBytecode, nil, "=v", { maxBytecodeLength = #vmBytecode })
	check(fn ~= nil and fn() == 2, "LumenLuau refused bytecode of exactly the limit")
end

do
	-- More closures in one function than Luau bytecode can number: refused
	-- as Luau's own compiler refuses them.
	local lines = { "local t = {}" }
	for i = 1, 32769 do
		lines[#lines + 1] = `t[{i}] = function() end`
	end
	local fn, err = LumenLuau(table.concat(lines, "\n"), nil, "=many")
	check(fn == nil and err == "many:32770: Exceeded closure limit; simplify the code to compile", `closure limit gave {err}`)

	-- A very long block of straight-line code loads and runs in LumenVM.
	lines = { "local t = {}" }
	for i = 1, 70000 do
		lines[#lines + 1] = `t[{i}] = 'k{i}'`
	end
	lines[#lines + 1] = "return #t"
	local source = table.concat(lines, "\n")
	fn, err = LumenLuau(source, nil, "=long")
	check(fn ~= nil and fn() == 70000, `long block in LumenLuau gave {err}`)
	fn, err = LumenVM(luau.compile(source), nil, "=long")
	check(fn ~= nil and fn() == 70000, `long block in LumenVM gave {err}`)
end

print(`{checks - failures}/{checks} checks passed`)
if failures > 0 then
	error(`{failures} limit checks failed`, 0)
end
print("all passed")
