-- Conformance test: runs each snippet with native Luau and with each Lumen
-- build, and checks that the results match:
--   Lumen      from source
--   Lumen      from bytecode (Lumen.toBytecode, then loaded back)
--   LumenLite  from source
--   LumenLuau  from source and from its Luau bytecode
--   LumenVM    from Luau bytecode (luau.compile at levels 0, 1 and 2)
--   LumenLuau.compile's Luau bytecode, loaded by native Luau and by LumenVM
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/conformance

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local Lumen = require("../dist/lumen/Lumen")
local LumenLite = require("../dist/lumen/LumenLite")
local LumenVM = require("../dist/luau/LumenVM")
local LumenLuau = require("../dist/luau/LumenLuau")

local CASES = require("./cases")

local function env()
	return setmetatable({}, { __index = getfenv() })
end

local function serialize(value, depth)
	depth = depth or 0
	if type(value) == "table" and depth < 3 then
		local keys = {}
		for k in pairs(value) do
			keys[#keys + 1] = k
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		local out = {}
		for _, k in keys do
			out[#out + 1] = tostring(k) .. "=" .. serialize(value[k], depth + 1)
		end
		return "{" .. table.concat(out, ",") .. "}"
	elseif type(value) == "number" then
		return string.format("%.14g", value)
	elseif type(value) == "string" then
		-- Error messages name different chunks; compare only the text after "chunk:line: ".
		return (value:gsub("^[^\n]-:%d+: ", "<location>: "))
	elseif type(value) == "function" then
		return "function"
	end
	return tostring(value)
end

local function run(fn)
	local results = table.pack(pcall(fn))
	local out = {}
	for i = 1, results.n do
		out[i] = serialize(results[i])
	end
	return table.concat(out, " | ")
end

local builds = {
	{ name = "Lumen", mode = "source", module = Lumen, load = function(src) return Lumen(src, env(), "Case") end },
	{ name = "Lumen", mode = "bytecode", load = function(src) return Lumen(assert(Lumen.toBytecode(src, "Case")), env()) end },
	{ name = "LumenLite", mode = "source", module = LumenLite, load = function(src) return LumenLite(src, env(), "Case") end },
	{ name = "LumenLuau", mode = "source", module = LumenLuau, load = function(src) return LumenLuau(src, env(), "Case") end },
	{ name = "LumenLuau", mode = "bytecode", load = function(src) return LumenLuau(assert(LumenLuau.compile(src, "Case")), env(), "Case") end },
}

local anyFailed = false
for _, build in builds do
	build.passed, build.failed = 0, {}
end
for index, src in CASES do
	local expected = run(luau.load(luau.compile(src)))
	for _, build in builds do
		local fn, err = build.load(src)
		local got = if fn then run(fn) else "compile error: " .. tostring(err)
		if got == expected then
			build.passed += 1
		else
			anyFailed = true
			table.insert(build.failed, index)
			print(("FAIL case %d (%s, %s)\n  expected: %s\n  got:      %s"):format(index, build.name, build.mode, expected, got))
		end
	end
end

-- LumenVM runs Luau bytecode: each case is compiled by Luau at every
-- optimization level and compared with native Luau running the same
-- bytecode. Both run from the same line, so that tracebacks reaching this
-- file match.
local vmBuilds = {}
for level = 0, 2 do
	table.insert(vmBuilds, { name = "LumenVM", mode = "Luau -O" .. level, level = level, passed = 0, failed = {} })
end
-- LumenLuau.compile's output, versions 6 and 14, run by native Luau and by LumenVM.
for _, version in { 6, 14 } do
	local mode = if version == 6 then "LumenLuau" else "LumenLuau14"
	table.insert(vmBuilds, { name = "Native Luau", mode = mode, lumen = true, version = version, passed = 0, failed = {} })
	table.insert(vmBuilds, { name = "LumenVM", mode = mode, lumen = true, version = version, vm = true, passed = 0, failed = {} })
end
for index, src in CASES do
	for _, build in vmBuilds do
		local bytecode = if build.lumen
			then assert(LumenLuau.compile(src, "Case", { bytecodeVersion = build.version }))
			else luau.compile(src, { optimizationLevel = build.level })
		local fn, err
		if build.lumen and not build.vm then
			fn = luau.load(bytecode, { debugName = "Case", environment = env() })
		else
			fn, err = LumenVM(bytecode, env(), "Case")
		end
		local outputs = {}
		local expected = if build.lumen then luau.compile(src) else bytecode
		for i, f in { luau.load(expected, { debugName = "Case", environment = env() }), fn or function() return "load error: " .. tostring(err) end } do
			outputs[i] = run(f)
		end
		if outputs[1] == outputs[2] then
			build.passed += 1
		else
			anyFailed = true
			table.insert(build.failed, index)
			print(("FAIL case %d (%s, %s)\n  expected: %s\n  got:      %s"):format(index, build.name, build.mode, outputs[1], outputs[2]))
		end
	end
end
-- For the checks below, which run snippets of source.
table.insert(builds, {
	name = "LumenVM",
	mode = "bytecode",
	module = {
		run = function(src)
			return assert(LumenVM(luau.compile(src)))()
		end,
	},
	vm = true,
	passed = 0,
	failed = {},
})

-- Roblox freezes its library tables (string, table, math, ...) and locks
-- the metatable of a script's environment. Every case runs again in such an
-- environment, in native Luau, in Lumen, LumenLite and LumenLuau from
-- source, and in LumenVM.
local ROBLOX_GLOBALS = {}
local hostGlobals = getmetatable(getfenv()) -- Lune keeps its built-ins behind __index
for _, source in { if hostGlobals then hostGlobals.__index else {}, getfenv() } do
	for name, value in source do
		if type(value) == "table" and name ~= "_G" and name ~= "shared" then
			value = if table.isfrozen(value) then value else table.freeze(table.clone(value))
		end
		ROBLOX_GLOBALS[name] = value
	end
end
table.freeze(ROBLOX_GLOBALS)
local function robloxEnv()
	return setmetatable({}, { __index = ROBLOX_GLOBALS, __metatable = "The metatable is locked" })
end
local robloxBuilds = {
	{ name = "Lumen", module = Lumen, passed = 0, failed = {} },
	{ name = "LumenLite", module = LumenLite, passed = 0, failed = {} },
	{ name = "LumenLuau", module = LumenLuau, passed = 0, failed = {} },
	{
		name = "LumenVM",
		mode = "bytecode",
		module = function(src, environment, chunkName)
			return LumenVM(luau.compile(src), environment, chunkName)
		end,
		passed = 0,
		failed = {},
	},
}
for index, src in CASES do
	local expected = run(luau.load(luau.compile(src), { environment = robloxEnv() }))
	for _, build in robloxBuilds do
		local fn, err = build.module(src, robloxEnv(), "Case")
		local got = if fn then run(fn) else "compile error: " .. tostring(err)
		if got == expected then
			build.passed += 1
		else
			anyFailed = true
			table.insert(build.failed, index)
			print(("FAIL case %d (%s, Roblox-like environment)\n  expected: %s\n  got:      %s"):format(index, build.name, expected, got))
		end
	end
end

-- Scripts loaded without an environment share the default built-ins: one
-- must not be able to change what the next one sees.
local TAMPER = [[
	leaked = true
	local blocked = {}
	local function try(f) blocked[#blocked + 1] = not pcall(f) end
	try(function() getmetatable(getfenv()).__index.print = 1 end)
	try(function() setmetatable(getfenv(), { __index = { print = 1 } }) end)
	try(function() debug.info = 1 end)
	try(function() debug.traceback = 1 end)
	try(function() getfenv(print).print = 1 end)
	print = 1 -- only this script's own table
	for _, ok in blocked do
		if not ok then
			return false
		end
	end
	return true
]]
local CHECK = [[
	return type(print) == "function" and type(getfenv) == "function" and type(debug.info) == "function"
		and type(debug.traceback) == "function" and leaked == nil
]]
for _, build in builds do
	if build.module then
		local _, blocked = pcall(build.module.run, TAMPER)
		local _, intact = pcall(build.module.run, CHECK)
		build.isolated = blocked == true and intact == true
		if not build.isolated then
			anyFailed = true
			print(("FAIL isolation (%s): tampering blocked %s, next script intact %s"):format(build.name, tostring(blocked), tostring(intact)))
		end
	end
end

-- A coroutine that dies from an error keeps its frames for
-- debug.traceback(co), but must still be freed when nothing refers to it,
-- even if its function refers back to it.
local ERRORED_THREADS = [[
	local alive = setmetatable({}, { __mode = "k" })
	local listed = true
	for i = 1, 1000 do
		local co
		co = coroutine.create(function() local _ = co error("x") end)
		coroutine.resume(co)
		alive[co] = true
		listed = listed and debug.traceback(co) ~= ""
	end
	return alive, listed
]]
local threadChecks = {}
for _, build in builds do
	if build.module then
		-- In a coroutine of its own: stale slots of this file's stack must not
		-- keep a thread alive.
		local ok, alive, listed = coroutine.wrap(pcall)(build.module.run, ERRORED_THREADS)
		threadChecks[build] = { alive = if ok then alive else nil, listed = ok and listed == true }
	end
end
for _ = 1, 30 do -- Luau's collectgarbage cannot force a collection: make garbage until one runs
	for i = 1, 200000 do
		local _ = { i }
	end
end
for build, check in threadChecks do
	local left = 0
	for _ in check.alive or {} do
		left += 1
	end
	build.freed = check.alive ~= nil and check.listed and left == 0
	if not build.freed then
		anyFailed = true
		print(("FAIL errored threads (%s): frames listed %s, %d of 1000 threads still alive"):format(build.name, tostring(check.listed), left))
	end
end

-- Native Luau refuses code nested more than 1,000 levels deep; Lumen must
-- refuse exactly the same code, and accept the code one level shallower.
local NESTING = {
	function(n) return "return " .. string.rep("(", n) .. "1" .. string.rep(")", n) end,
	function(n) return string.rep("do ", n) .. string.rep("end ", n) end,
	function(n) return string.rep("if true then ", n) .. string.rep("end ", n) end,
	function(n) return string.rep("local f = function() ", n) .. string.rep("end ", n) end,
	function(n) return "local a = 'x' return a" .. string.rep(" .. a", n) end,
	function(n) return "local a = 1 return a" .. string.rep(" + a", n) end,
	function(n) return "return " .. string.rep("not ", n) .. "1" end,
	function(n) return "local t = {} return t" .. string.rep(".x", n) end,
	function(n) return "return " .. string.rep("if true then 1 else ", n) .. "2" end,
	function(n) return "return if false then 1 " .. string.rep("elseif false then 1 ", n) .. "else 2" end,
	function(n) return "local x = 0 if x == 1 then x = 1 " .. string.rep("elseif x == 2 then x = 1 ", n) .. "end" end,
}
local nestingLimits = {}
for i, make in NESTING do
	local lo, hi = 1, 2000 -- the deepest nesting native Luau accepts
	while lo < hi do
		local mid = (lo + hi + 1) // 2
		if pcall(luau.compile, make(mid)) then
			lo = mid
		else
			hi = mid - 1
		end
	end
	nestingLimits[i] = lo
end
for _, build in builds do
	if build.module and build.module.compile then
		build.nesting = true
		for i, make in NESTING do
			local limit = nestingLimits[i]
			local okAt = build.module.compile(make(limit), "Deep") ~= nil
			local refused, err = build.module.compile(make(limit + 1), "Deep")
			if not okAt or refused ~= nil or not string.find(tostring(err), "Exceeded allowed recursion depth", 1, true) then
				build.nesting = false
				anyFailed = true
				print(("FAIL nesting (%s): shape %d, native limit %d, accepted at limit %s, error past it: %s"):format(build.name, i, limit, tostring(okAt), tostring(err)))
			end
		end
	end
end

-- A function has at most 255 registers. LumenLuau must accept exactly the
-- code native Luau accepts at each register-hungry shape, and refuse the
-- code one level deeper with native's message. Version 6 has no table
-- templates with values (they came in version 7), so there a keyed table
-- with a constant value takes one register more than natively.
local REGISTERS = {
	-- { prefix, repeated, middle, repeated closing (once: not repeated) }
	{ "local x = 1 return ", "(x == ", "x", ")" }, -- folded
	{ "local x = 1 return ", "(x < ", "x", ")" },
	{ "local x = ... return ", "(x == ", "x", ")" },
	{ "local x = ... return ", "(", "x", " == 1)" },
	{ "local x = ... return ", "(1 == ", "x", ")" },
	{ "local x = ... return ", "(", "x", " < x)" },
	{ "local x = ... return ", "not (x == ", "x", ")" },
	{ "local x = ... return ", "-(", "x", " + x)" },
	{ "local x = ... return ", "(", "x", " + x)" },
	{ "local x = ... return ", "(", "x", " - 1)" },
	{ "local x = ... return ", "(1 - ", "x", ")" },
	{ "local x = ... return ", "(x .. ", "x", ")" },
	{ "local x = ... return ", "(", "x", " .. x)" },
	{ "local x = ... return x", " .. x", "", "" },
	{ "local x = ... return x", "[1]", "", "" },
	{ "local x = ... return x", "['a']", "", "" },
	{ "local x = ... return x", ":m()", "", "" },
	{ "local f = ... return ", "f(1, ", "1", ")" },
	{ "local a = ... return `", "{a}", "", "`", once = true },
	{ "local a = 'x' return `", "{a}", "", "`", once = true }, -- folded
	{ "return ", "{", "1", "}" },
	{ "return ", "{x = ", "1", "}", templates = true },
	{ "local f = ... return ", "{y = 1, z = f, x = ", "1", "}", templates = true },
	{ "local v = ... return ", "{x = ", "v", "}" },
}
local registersAsNative = true
for i, shape in REGISTERS do
	local function make(n)
		return shape[1] .. string.rep(shape[2], n) .. shape[3] .. string.rep(shape[4], if shape.once then 1 else n)
	end
	local lo, hi = 1, 1000 -- the most native Luau accepts, at -O1 and -O2
	while lo < hi do
		local mid = (lo + hi + 1) // 2
		if pcall(luau.compile, make(mid), { optimizationLevel = 1 }) and pcall(luau.compile, make(mid), { optimizationLevel = 2 }) then
			lo = mid
		else
			hi = mid - 1
		end
	end
	for _, version in { 6, 14 } do
		local limit = if version == 6 and shape.templates then lo - 1 else lo
		local okAt = LumenLuau.compile(make(limit), "Deep", { bytecodeVersion = version }) ~= nil
		local refused, err = LumenLuau.compile(make(limit + 1), "Deep", { bytecodeVersion = version })
		-- past the limit: refused as natively (or, with no limit up to 1000, accepted)
		local acceptedPast = limit == lo and lo == 1000
		local asNative = if acceptedPast
			then refused ~= nil
			else refused == nil and (string.find(tostring(err), "Out of registers", 1, true) or string.find(tostring(err), "recursion depth", 1, true)) ~= nil
		if not okAt or not asNative then
			registersAsNative = false
			anyFailed = true
			print(("FAIL registers (LumenLuau v%d): shape %d, native limit %d, accepted at %d %s, error past it: %s"):format(version, i, lo, limit, tostring(okAt), tostring(err)))
		end
	end
end

-- Lumen.load and Lumen() return nil and a message for bytecode or protos
-- the compiler cannot use, instead of raising an error.
for _, build in builds do
	if build.module and build.module.fromBytecode then
		local proto = build.module.compile("local a = 1 return a + a + -a, not a", "Bad")
		local function withOp(kind, op)
			local function visit(node)
				if type(node) ~= "table" then
					return false
				elseif node.k == kind then
					node.op = op
					return true
				end
				for _, child in node do
					if visit(child) then
						return true
					end
				end
				return false
			end
			local copy = build.module.compile("local a = 1 return a + a + -a, not a", "Bad")
			visit(copy)
			return copy
		end
		local results = {}
		for _, kind in { "Binary", "Unary" } do
			local bad = withOp(kind, "foo")
			local bytecode = build.module.toBytecode(bad)
			local ok1, fn1, err1 = pcall(build.module.load, bytecode)
			local ok2, fn2, err2 = pcall(build.module.load, bad)
			results[#results + 1] = ok1 and fn1 == nil and string.find(tostring(err1), "unknown operator", 1, true) ~= nil
			results[#results + 1] = ok2 and fn2 == nil and type(err2) == "string"
		end
		-- break and continue moved out of their loop, to the function's top level.
		for _, statement in { "break", "continue" } do
			local outside = build.module.compile("for i = 1, 2 do " .. statement .. " end", "Bad")
			outside.body = outside.body[1].body
			local fn, err = build.module.load(build.module.toBytecode(outside))
			results[#results + 1] = fn == nil and string.find(tostring(err), statement .. " outside a loop", 1, true) ~= nil
		end
		-- ...but kept inside a loop, even in a function nested in one, they load.
		local nested = build.module.toBytecode("while true do local f = function() for i = 1, 2 do continue end end break end return 1")
		results[#results + 1] = build.module.load(nested) ~= nil
		build.loadErrors = proto ~= nil and not table.find(results, false)
		if not build.loadErrors then
			anyFailed = true
			print(("FAIL load errors (%s): an unusable proto or bytecode raised an error or was accepted, or usable bytecode was refused"):format(build.name))
		end
	end
end

print(("%-14s %-9s %s"):format("build", "from", "result"))
for _, build in vmBuilds do
	local failedList = if #build.failed > 0 then "  failed: " .. table.concat(build.failed, ", ") else ""
	print(("%-14s %-9s %d/%d passed%s"):format(build.name, build.mode, build.passed, #CASES, failedList))
end
for _, build in builds do
	local isolation = if build.module == nil then "" elseif build.isolated then ", scripts isolated" else ", NOT isolated"
	local threads = if build.module == nil then "" elseif build.freed then ", threads freed" else ", threads NOT freed"
	local nesting = if build.module == nil or not build.module.compile then "" elseif build.nesting then ", nesting as native" else ", nesting DIFFERS"
	if build.module == LumenLuau and build.mode == "source" then
		nesting ..= if registersAsNative then ", registers as native" else ", registers DIFFER"
	end
	if build.vm then -- its cases are listed above
		print(("%-14s %-9s %s"):format(build.name, build.mode, string.sub(isolation .. threads, 3)))
		continue
	end
	local failedList = if #build.failed > 0 then "  failed: " .. table.concat(build.failed, ", ") else ""
	print(("%-14s %-9s %d/%d passed%s%s%s%s"):format(build.name, build.mode, build.passed, #CASES, isolation, threads, nesting, failedList))
end
for _, build in robloxBuilds do
	local failedList = if #build.failed > 0 then "  failed: " .. table.concat(build.failed, ", ") else ""
	print(("%-14s %-9s %d/%d passed in a Roblox-like environment%s"):format(build.name, build.mode or "source", build.passed, #CASES, failedList))
end
if anyFailed then
	process.exit(1)
end
