-- Environment isolation test: a script must not reach the loader's
-- internals, change what other scripts or the host see, or tell it runs in a
-- loader where native Luau would not let it. Every engine, in four
-- environments: the default one (none given), a table that forwards to the
-- host's globals, a Roblox-like locked one, and a frozen one. Checks:
--   I1  getfenv().debug and getfenv().error are the script's debug and
--       error, and debug.info names the script, never the module
--   I2  setfenv on built-ins, stand-ins and level 0 cannot reach other
--       scripts; the next script still sees intact built-ins
--   I3  no function in the modules reads a global (static), and the modules
--       still work with every global of their environment replaced (dynamic)
--   I4  the modules and limiters are frozen
--   I5  setfenv(fn, env) gives the script stand-ins in `env`
--   I6  stack levels seen from callbacks (sort, gsub, __index, __tostring,
--       __call, __iter, xpcall handlers, coroutines) never give a module
--       function or the module's environment
--   I7  the shared library tables and string metatable cannot be changed
--   I8  a script under a limiter cannot reach it
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/isolation

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local Lumen = require("../dist/lumen/Lumen")
local LumenLite = require("../dist/lumen/LumenLite")
local LumenLuau = require("../dist/luau/LumenLuau")
local LumenVM = require("../dist/luau/LumenVM")

local CASES = require("./cases")

local MODULE_FILES = {
	"dist/lumen/Lumen.luau",
	"dist/lumen/LumenLite.luau",
	"dist/luau/LumenVM.luau",
	"dist/luau/LumenLuau.luau",
}

local failures, checks = 0, 0
local function check(ok, message)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL  " .. message)
	end
end

local ENGINES = {
	{ name = "Lumen", module = Lumen, load = function(src, env, chunkName, options)
		return Lumen(src, env, chunkName, options)
	end },
	{ name = "LumenLite", module = LumenLite, load = function(src, env, chunkName, options)
		return LumenLite(src, env, chunkName, options)
	end },
	{ name = "LumenLuau", module = LumenLuau, load = function(src, env, chunkName, options)
		return LumenLuau(src, env, chunkName, options)
	end },
	{ name = "LumenVM", module = LumenVM, load = function(src, env, chunkName, options)
		return LumenVM(luau.compile(src), env, chunkName, options)
	end },
}

-- Whether `fn` is one of the modules' own functions. (A Lumen script's own
-- functions are closures the module made too: those are the script's.)
local function isModuleFunction(fn)
	if type(fn) ~= "function" then
		return false
	end
	local source = debug.info(fn, "s")
	if source == nil or string.find(source, "/dist/", 1, true) == nil then
		return false
	end
	for _, M in { Lumen, LumenLite, LumenVM, LumenLuau } do
		if pcall(M.getfenv, fn) then
			return false
		end
	end
	return true
end

-- The environments a host might give a script.
local hostMeta = getmetatable(getfenv())
local HOST_GLOBALS = {}
for _, source in { if hostMeta then hostMeta.__index else {}, getfenv() } do
	for name, value in source do
		if type(value) == "table" and name ~= "_G" and name ~= "shared" and not table.isfrozen(value) then
			value = table.freeze(table.clone(value))
		end
		HOST_GLOBALS[name] = value
	end
end
table.freeze(HOST_GLOBALS)

local ENVIRONMENTS = {
	{ name = "default", make = function()
		return nil
	end },
	-- (Forwarding to a table of its own, not to this file's environment:
	-- Lune gives the modules that same environment, and a script given a
	-- forwarding environment can reach what it forwards to.)
	{ name = "forwarding", make = function()
		return setmetatable({}, { __index = table.clone(HOST_GLOBALS) })
	end },
	{ name = "Roblox-like", make = function()
		return setmetatable({}, { __index = HOST_GLOBALS, __metatable = "The metatable is locked" })
	end },
	{ name = "frozen", make = function()
		return table.freeze(table.clone(HOST_GLOBALS))
	end },
}

local MODULE_ENVS = {}
for _, M in { Lumen, LumenLite, LumenLuau, LumenVM } do
	MODULE_ENVS[getfenv(M.loadstring)] = true
end

--------------------------------------------------------------------------------
-- I1: what getfenv() and debug.info show.

local I1 = [[
	local function where() return debug.info(1, "s") end
	local function self() return debug.info(1, "f") end
	local key = "de" .. "bug"
	-- A frozen environment cannot take the stand-ins: a key made at run time
	-- reads the real debug there (see SECURITY.md).
	local dynamic = getfenv()[key] == debug or table.isfrozen(getfenv())
	return getfenv().debug == debug and dynamic, getfenv().error == error, where(), self() == self,
		getfenv().debug.info(1, "s"), getfenv().debug.info(1, "f")
]]
for _, engine in ENGINES do
	for _, environment in ENVIRONMENTS do
		local label = `{engine.name}, {environment.name}`
		local fn = engine.load(I1, environment.make(), "=Probe")
		local ok, sameDebug, sameError, source, selfFound, viaEnv, fnViaEnv = pcall(fn)
		check(ok, `I1 {label}: {sameDebug}`)
		check(sameDebug == true and sameError == true, `I1 {label}: getfenv().debug/error are not the script's`)
		check(source == "Probe" and viaEnv == "Probe", `I1 {label}: debug.info(1, "s") gave {source} and {viaEnv}`)
		check(selfFound == true, `I1 {label}: debug.info(1, "f") is not the function itself`)
		check(not isModuleFunction(fnViaEnv), `I1 {label}: debug.info(1, "f") gave a module function`)
	end
end

--------------------------------------------------------------------------------
-- I2: setfenv cannot reach other scripts; I7: shared tables are frozen.

local TAMPER = [[
	local allowed = {}
	local function try(name, f)
		if pcall(f) then
			allowed[#allowed + 1] = name
		end
	end
	try("setfenv(print)", function() setfenv(print, { print = 1 }) end)
	try("setfenv(traceback)", function() setfenv(debug.traceback, { print = 1 }) end)
	try("setfenv(getfenv)", function() setfenv(getfenv, { print = 1 }) end)
	try("setfenv(setfenv)", function() setfenv(setfenv, { print = 1 }) end)
	try("setfenv(error)", function() setfenv(error, { print = 1 }) end)
	try("setfenv(debug.info)", function() setfenv(debug.info, { print = 1 }) end)
	try("string.x", function() string.x = 1 end)
	try("table.x", function() table.x = 1 end)
	try("math.x", function() math.x = 1 end)
	try("coroutine.x", function() coroutine.x = 1 end)
	try("debug.x", function() debug.x = 1 end)
	try("string metatable", function() getmetatable("").__index.x = 1 end)
	try("rawset string metatable", function() rawset(getmetatable(""), "x", 1) end)
	-- Allowed, and only the script's own: its environment.
	rawset(getfenv(), "print", 1)
	getfenv(1).leaked2 = true
	return table.concat(allowed, ", ")
]]
local CHECK = [[
	return type(print) == "function" and type(getfenv) == "function" and type(setfenv) == "function"
		and type(debug.info) == "function" and type(debug.traceback) == "function"
		and type(error) == "function" and leaked2 == nil and string.x == nil
		and ("x"):upper() == "X"
]]
for _, engine in ENGINES do
	for _, environment in ENVIRONMENTS do
		if environment.name ~= "frozen" then
			local label = `{engine.name}, {environment.name}`
			local fn = engine.load(TAMPER, environment.make(), "=Tamper")
			local ok, allowed = coroutine.wrap(pcall)(fn)
			check(ok and allowed == "", `I2 {label}: allowed {allowed}`)
			local after = engine.load(CHECK, nil, "=Check")
			local ok2, intact = pcall(after)
			check(ok2 and intact == true, `I2 {label}: the next script saw changed built-ins`)
		end
	end
end
check(string.x == nil and print ~= 1 and rawget(getfenv(), "leaked2") == nil, "I2: the host saw a change")

-- Level 0. Without an environment it is the script's own. With one that
-- reaches the real getfenv and setfenv, level 0 is the thread's
-- environment, as for a native function: in a coroutine of its own, the
-- script changes only that coroutine's.
for _, engine in ENGINES do
	local fn = engine.load("return pcall(setfenv, 0, { x = 1 }), getfenv(0) == getfenv()", nil, "=Zero")
	local refused, same = fn()
	check(refused == false and same == true, `I2 {engine.name}: level 0 in the default environment`)

	local hostEnv = getfenv(0)
	fn = engine.load("setfenv(0, { marker = 1 }) return getfenv(0).marker", setmetatable({}, { __index = table.clone(HOST_GLOBALS) }), "=Zero")
	local marker = coroutine.wrap(fn)()
	check(marker == 1 and getfenv(0) == hostEnv and rawget(hostEnv, "marker") == nil, `I2 {engine.name}: level 0 in a coroutine reached the host thread`)
end

--------------------------------------------------------------------------------
-- I3 (static): no function in the modules reads a global, so changing the
-- environment the modules were loaded in cannot change them. LumenLuau runs
-- its VM inside `local LumenVM = (function() ... end)()`: the inside of that
-- runs once as it loads, so counts as the top level here.

for _, file in MODULE_FILES do
	local proto = assert(Lumen.compile(fs.readFile(file), "=" .. file))
	local wrapper = nil
	for _, statement in proto.body do
		if statement.k == "Local" and #statement.exprs == 1 then
			local call = statement.exprs[1]
			if call.k == "Call" and call.fn.k == "Paren" and call.fn.inner.k == "Function" then
				wrapper = call.fn.inner
			end
		end
	end
	local seen = {}
	local function walk(node, inFunction)
		if type(node) ~= "table" then
			return
		end
		if inFunction and node.k == "Global" and type(node.name) == "string" then
			seen[node.name] = (seen[node.name] or 0) + 1
		end
		local nested = inFunction or (node.k == "Function" and node ~= proto and node ~= wrapper)
		for key, child in node do
			if key ~= "var" and type(child) == "table" then
				walk(child, nested)
			end
		end
	end
	walk(proto, false)
	local names = {}
	for name, count in seen do
		table.insert(names, `{name} ({count})`)
	end
	table.sort(names)
	check(#names == 0, `I3 {file}: functions read the globals {table.concat(names, ", ")}`)
end

-- I3 (dynamic): with every global of the modules' environment replaced by
-- a function that raises, every case still runs as before. Only locals are
-- used while the globals are replaced: this file shares that environment.
do
	local pcall, pack, freeze, rawset, next = pcall, table.pack, table.freeze, rawset, next
	local compile = luau.compile
	local expected = {}
	local loaders = {}
	for i, engine in ENGINES do
		loaders[i] = engine.load
		local results = {}
		for index, src in CASES do
			local fn = engine.load(src, nil, "=Case")
			results[index] = if fn then pack(pcall(fn)) else false
		end
		expected[i] = results
	end

	local moduleEnv = getfenv(Lumen.loadstring)
	local saved = {}
	local names = {}
	for _, source in { if getmetatable(moduleEnv) then getmetatable(moduleEnv).__index else {}, moduleEnv } do
		for name in source do
			names[name] = true
		end
	end
	local function poison()
		error("a module read a global", 0)
	end
	for name in names do
		saved[name] = rawget(moduleEnv, name)
	end
	for name in names do
		rawset(moduleEnv, name, poison)
	end
	local got = {}
	local okAll = pcall(function()
		for i, load in loaders do
			local results = {}
			for index, src in CASES do
				-- LumenVM gets bytecode compiled before the globals changed.
				local fn = if i == 4 then LumenVM(compile(src), nil, "=Case") else load(src, nil, "=Case")
				results[index] = if fn then pack(pcall(fn)) else false
			end
			got[i] = results
		end
	end)
	for name in names do
		rawset(moduleEnv, name, saved[name])
	end
	local _ = freeze, next
	check(okAll, "I3: loading failed with the globals replaced")

	local function same(a, b)
		if a == false or b == false then
			return a == b
		end
		if a.n ~= b.n then
			return false
		end
		for k = 1, a.n do
			local x, y = a[k], b[k]
			if type(x) ~= type(y) then
				return false
			elseif type(x) == "number" then
				if not (x == y or (x ~= x and y ~= y)) then
					return false
				end
			elseif type(x) == "string" then
				if x ~= y then
					return false
				end
			end
		end
		return true
	end
	for i, engine in ENGINES do
		local matched = 0
		for index in CASES do
			if got[i] and same(expected[i][index], got[i][index]) then
				matched += 1
			end
		end
		check(matched == #CASES, `I3 {engine.name}: {matched}/{#CASES} cases unchanged with the globals replaced`)
	end
end

--------------------------------------------------------------------------------
-- I4: the modules and limiters are frozen.

for _, engine in ENGINES do
	check(table.isfrozen(engine.module), `I4 {engine.name}: module not frozen`)
	check(table.isfrozen(engine.module.newLimiter()), `I4 {engine.name}: limiter not frozen`)
end

--------------------------------------------------------------------------------
-- I5: setfenv(fn, env) gives the script the stand-ins in `env`.

for _, engine in ENGINES do
	local fn = engine.load("return function() return debug.info(1, 's'), getfenv() end", nil, "=Five")
	local inner = fn()
	local env = { getfenv = getfenv, debug = debug, error = error, setfenv = setfenv }
	engine.module.setfenv(inner, env)
	local source, seen = inner()
	check(rawget(env, "getfenv") ~= getfenv and rawget(env, "setfenv") ~= setfenv, `I5 {engine.name}: real getfenv/setfenv left in a script's environment`)
	check(rawget(env, "debug") ~= debug and rawget(env, "error") ~= error, `I5 {engine.name}: real debug/error left in a script's environment`)
	check(source == "Five" and seen == env, `I5 {engine.name}: script did not see its new environment`)
end

--------------------------------------------------------------------------------
-- I6 and I8: stack levels from every kind of callback, with and without a
-- limiter, never give a module function or the module's environment.

local LEVELS = [[
	local found = {}
	local function look(tag)
		for level = 1, 12 do
			local ok, fn = pcall(debug.info, level, "f")
			if ok and fn ~= nil then
				found[#found + 1] = fn
			end
			local ok2, env = pcall(getfenv, level)
			if ok2 then
				found[#found + 1] = env
			end
		end
		return false
	end
	table.sort({ 3, 1, 2 }, function(a, b) look("sort") return a < b end)
	string.gsub("ab", ".", function() look("gsub") end)
	local t = setmetatable({}, {
		__index = function() look("index") end,
		__tostring = function() look("tostring") return "t" end,
		__call = function() look("call") end,
		__iter = function() look("iter") return next, {} end,
	})
	local _ = t.x
	tostring(t)
	t()
	for _ in t do end
	xpcall(error, function() look("handler") end, "x")
	coroutine.wrap(function() look("wrap") end)()
	coroutine.resume(coroutine.create(function() look("create") end))
	pcall(function() look("pcall") end)
	return found
]]
for _, engine in ENGINES do
	for _, environment in ENVIRONMENTS do
		for _, limited in { false, true } do
			local label = `{engine.name}, {environment.name}{if limited then ", limited" else ""}`
			local options = if limited then { limiter = engine.module.newLimiter({ steps = 1e9 }) } else nil
			local fn = engine.load(LEVELS, environment.make(), "=Levels", options)
			local ok, found = pcall(fn)
			check(ok and type(found) == "table", `I6 {label}: {found}`)
			if ok and type(found) == "table" then
				local functions, environments = 0, 0
				for _, value in found do
					if isModuleFunction(value) then
						functions += 1
					elseif MODULE_ENVS[value] then
						environments += 1
					end
				end
				check(functions == 0, `I6 {label}: {functions} module functions seen`)
				-- With an environment that reaches the real getfenv, the level
				-- of a built-in (table.sort) gives the thread's environment, as
				-- in native Luau. In Lune that is also the modules' environment.
				check(environments == 0 or environment.name ~= "default", `I6 {label}: the modules' environment seen {environments} times`)
			end
		end
	end
end

print(`{checks - failures}/{checks} checks passed`)
if failures > 0 then
	error(`{failures} isolation checks failed`, 0)
end
print("all passed")
