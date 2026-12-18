-- Luau bytecode benchmark: runners of real Luau bytecode, side by side.
--
-- Every runner gets the same bytecode: LumenLuau's (Luau bytecode version
-- 6). Lune's own compiler writes version 14, which Fiu cannot read, so
-- LumenVM on that bytecode is a column of its own, for reference.
--
--   Native            Luau's own VM (luau.load), interpreted
--   LumenVM           dist/luau/LumenVM.luau
--   Fiu               the Luau bytecode interpreter in LuauVM and vLuau
--                     (tests/vendor, from `lune run tests/fetch-competitors`)
--   LumenVM, -O2      LumenVM on Luau's own -O2 bytecode (inlining on)
--
-- Compiling to bytecode is timed too, each runner with the compiler it is
-- used with: native Luau's for Native and LumenVM -O2, LumenLuau's for
-- LumenVM, and for Fiu the faster, on each script, of the two compilers it
-- ships with (vLuau's LuauCeption and LuauVM's); both are reported.
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/bytecode-benchmark [--json path]
-- Prints a Markdown table; --json also writes the numbers to a file.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")

local CASES = require("./cases")
local WORKLOADS = require("./workloads")

local jsonAt = table.find(process.args, "--json")
local JSON_PATH = jsonAt and process.args[jsonAt + 1]

-- The globals scripts get, copied by name.
local GLOBALS = {
	assert = assert, error = error, getmetatable = getmetatable, ipairs = ipairs,
	next = next, pairs = pairs, pcall = pcall, print = print, rawequal = rawequal,
	rawget = rawget, rawlen = rawlen, rawset = rawset, select = select,
	setmetatable = setmetatable, tonumber = tonumber, tostring = tostring,
	type = type, typeof = typeof, unpack = unpack, xpcall = xpcall,
	gcinfo = gcinfo, newproxy = newproxy, collectgarbage = collectgarbage,
	getfenv = getfenv, setfenv = setfenv, _VERSION = _VERSION,
	math = math, string = string, table = table, coroutine = coroutine,
	os = os, debug = debug, utf8 = utf8, bit32 = bit32, buffer = buffer,
	vector = vector, warn = warn,
}
GLOBALS._G = GLOBALS

local function env()
	return setmetatable({}, { __index = GLOBALS })
end

-- Modules load as Roblox runs scripts: compiled at -O2, interpreted.
local function loadModule(path)
	return luau.load(luau.compile(fs.readFile(path), { optimizationLevel = 2 }), {
		debugName = path,
		codegenEnabled = false,
	})()
end

local LumenLuau = loadModule("dist/luau/LumenLuau.luau")
local LumenVM = loadModule("dist/luau/LumenVM.luau")

local function compileV6(src)
	return LumenLuau.compile(src, "Bench")
end

local runners = {
	{
		name = "Native",
		load = function(bytecode)
			return luau.load(bytecode, { debugName = "Bench", environment = env(), codegenEnabled = false })
		end,
	},
	{
		name = "LumenVM",
		load = function(bytecode)
			return LumenVM(bytecode, env(), "Bench")
		end,
	},
}

runners[1].compiler = function(src)
	return luau.compile(src, { optimizationLevel = 1 })
end
runners[2].compiler = compileV6

local FIU = "tests/vendor/vluau/Fiu.luau"
local CEPTION = "tests/vendor/vluau/Ception.luau"
local LUAUVM_COMPILER = "tests/vendor/luauvm/Compiler.luau"
local otherCompiler
if fs.isFile(FIU) then
	local Fiu = loadModule(FIU)
	local Ception = loadModule(CEPTION)
	table.insert(runners, {
		name = "Fiu",
		load = function(bytecode)
			return (Fiu.luau_load(bytecode, env()))
		end,
		compiler = function(src)
			return (Ception.luau_compile(src))
		end,
	})
	if fs.isFile(LUAUVM_COMPILER) then
		local Compiler = loadModule(LUAUVM_COMPILER)
		otherCompiler = function(src)
			return (Compiler.luau_compile(src))
		end
	end
else
	print("Fiu not downloaded: run `lune run tests/fetch-competitors` first. Its column is left out.")
end

-- Not the same bytecode as the others: Luau's own compiler at -O2.
table.insert(runners, {
	name = "LumenVM, -O2",
	reference = true,
	compile = function(src)
		return luau.compile(src, { optimizationLevel = 2 })
	end,
	load = function(bytecode)
		return LumenVM(bytecode, env(), "Bench")
	end,
})
runners[#runners].compiler = runners[#runners].compile

--------------------------------------------------------------------------------
-- Scripts
--------------------------------------------------------------------------------

local parts = {}
for i = 1, 150 do
	parts[i] = string.format(
		[[
local function f%d(a, b, c)
	local t = { a, b, c, x = %d, y = "str%d" }
	if a > b then t.z = a * 2 elseif b > c then t.z = b - c else t.z = c end
	for i = 1, 10 do t[#t + 1] = i * a end
	while a > 0 do a = a - 1 end
	return t, function() return t.x + a end
end
]],
		i,
		i,
		i
	)
end
local BIG = table.concat(parts)
local BIG_LINES = select(2, BIG:gsub("\n", ""))

local LARGE_SOURCE = fs.readFile("dist/lumen/Lumen.luau")
local LARGE_LINES = select(2, LARGE_SOURCE:gsub("\n", "")) + 1
local GUEST_PROGRAM = [[
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
return fib(18)
]]

local RECURSION = [[
local function d(n) if n == 0 then return 0 end return 1 + d(n - 1) end
local lo, hi = 1, 400000
while lo < hi do
	local mid = (lo + hi + 1) // 2
	if pcall(d, mid) then lo = mid else hi = mid - 1 end
end
return lo
]]

local function best(fn, reps)
	local fastest = math.huge
	for _ = 1, reps do
		local start = os.clock()
		fn()
		fastest = math.min(fastest, os.clock() - start)
	end
	return fastest * 1000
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
		return (value:gsub("^[^\n]-:%d+: ", "<location>: "))
	elseif type(value) == "function" then
		return "function"
	end
	return tostring(value)
end

local function runAll(fn)
	local results = table.pack(pcall(fn))
	local out = {}
	for i = 1, results.n do
		out[i] = serialize(results[i])
	end
	return table.concat(out, " | ")
end

--------------------------------------------------------------------------------
-- Measure
--------------------------------------------------------------------------------

local function load(runner, src)
	local bytecode = (runner.compile or compileV6)(src)
	local ok, fn = pcall(runner.load, bytecode)
	return if ok and type(fn) == "function" then fn else nil
end

local expectedWork = {}
for index, workload in WORKLOADS do
	expectedWork[index] = luau.load(luau.compile(workload[2], { optimizationLevel = 2 }), { environment = env(), codegenEnabled = false })()
end

local bigBytecode = compileV6(BIG)
local largeBytecode = compileV6(LARGE_SOURCE)

local luauvmCompile
if otherCompiler then
	luauvmCompile = {
		best(function()
			otherCompiler(BIG)
		end, 3),
		best(function()
			otherCompiler(LARGE_SOURCE)
		end, 3),
	}
end

for _, runner in runners do
	local started = os.clock()
	-- Compiling source to bytecode, with this runner's compiler.
	runner.compileMs = best(function()
		runner.compiler(BIG)
	end, 5)
	runner.largeCompileMs = best(function()
		runner.compiler(LARGE_SOURCE)
	end, 3)

	local bytecode = if runner.compile then runner.compile(BIG) else bigBytecode
	runner.loadMs = best(function()
		runner.load(bytecode)
	end, 5)

	runner.work = {}
	for index, workload in WORKLOADS do
		local fn = load(runner, workload[2])
		if not fn then
			runner.work[index] = "can't load"
		else
			local ok, result
			local ms = best(function()
				ok, result = pcall(fn)
			end, 3)
			runner.work[index] = if not ok then "error" elseif result ~= expectedWork[index] then "wrong result" else ms
		end
	end

	-- Large code: Lumen.luau as bytecode, then that copy of Lumen at work.
	local large = if runner.compile then runner.compile(LARGE_SOURCE) else largeBytecode
	local ok, fn = pcall(runner.load, large)
	if not ok or type(fn) ~= "function" then
		runner.largeLoadMs, runner.guestCompileMs, runner.guestRunMs = "can't load", "–", "–"
	else
		runner.largeLoadMs = best(function()
			runner.load(large)
		end, 3)
		local okRun, guest = pcall(fn)
		if not okRun or guest == nil then
			runner.guestCompileMs, runner.guestRunMs = "failed", "failed"
		else
			runner.guestCompileMs = best(function()
				guest(BIG, env())
			end, 3)
			local program = guest(GUEST_PROGRAM, env())
			local result
			runner.guestRunMs = best(function()
				result = program()
			end, 3)
			if result ~= 2584 then
				runner.guestRunMs = "wrong result"
			end
		end
	end

	local deep = load(runner, RECURSION)
	local okDepth, depth = false, nil
	if deep then
		okDepth, depth = pcall(deep)
	end
	runner.depth = if okDepth then depth else nil

	-- Correctness: the test cases, as this runner's bytecode, against native
	-- Luau running its own compiler's output.
	runner.passed = 0
	for _, src in CASES do
		local expected = runAll(luau.load(luau.compile(src), { environment = env(), codegenEnabled = false }))
		local fn2 = load(runner, src)
		if fn2 and runAll(fn2) == expected then
			runner.passed += 1
		end
	end
	print(("Measured %s in %.1f s"):format(runner.name, os.clock() - started))
end

--------------------------------------------------------------------------------
-- Table
--------------------------------------------------------------------------------

local function commas(n)
	local s = tostring(math.floor(n + 0.5))
	repeat
		local count
		s, count = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
	until count == 0
	return s
end

local function ms(value)
	if type(value) ~= "number" then
		return value or "–"
	end
	return if value < 1 then string.format("%.2f", value) elseif value < 10 then string.format("%.1f", value) else commas(value)
end

local rows = {}
local function row(label, group, cell, extra)
	local cells = {}
	for i, runner in runners do
		cells[i] = cell(runner)
	end
	table.insert(rows, { label = label, group = group, cells = cells, fiuCompilers = extra })
end

-- Fiu's cell is the faster of its two compilers.
local function compileRow(label, field, index)
	local both
	row(label, "Compiling", function(r)
		if r.name == "Fiu" and luauvmCompile then
			both = { vLuau = r[field], LuauVM = luauvmCompile[index] }
			return math.min(r[field], luauvmCompile[index])
		end
		return r[field]
	end)
	rows[#rows].fiuCompilers = both
end
compileRow(("Compile a %s-line script to bytecode"):format(commas(BIG_LINES)), "compileMs", 1)
compileRow(("Compile `Lumen.luau` (%s lines) to bytecode"):format(commas(LARGE_LINES)), "largeCompileMs", 2)

row(("Load the bytecode of a %s-line script"):format(commas(BIG_LINES)), "Loading", function(r)
	return r.loadMs
end)
row(("Load the bytecode of `Lumen.luau` (%s lines)"):format(commas(LARGE_LINES)), "Loading", function(r)
	return r.largeLoadMs
end)
for index, workload in WORKLOADS do
	row(workload[1], "Running", function(r)
		return r.work[index]
	end)
end
row(("That `Lumen.luau` compiling the %s-line script"):format(commas(BIG_LINES)), "Large code", function(r)
	return r.guestCompileMs
end)
row("That `Lumen.luau` running fib(18)", "Large code", function(r)
	return r.guestRunMs
end)
row(("Lumen's own test snippets passed (out of %d)"):format(#CASES), "Behaviour", function(r)
	return r.passed
end)
row("Deepest recursion", "Behaviour", function(r)
	return if r.depth then commas(r.depth) else "–"
end)

local header = { "|  |" }
local rule = { "| --- |" }
for _, runner in runners do
	table.insert(header, (if runner.reference then " _" .. runner.name .. "_ |" else " **" .. runner.name .. "** |"))
	table.insert(rule, " ---: |")
end
local lines = { table.concat(header), table.concat(rule) }
for _, r in rows do
	local cells = {}
	for i, value in r.cells do
		cells[i] = if type(value) == "number" and r.group ~= "Behaviour" then ms(value) else tostring(value)
	end
	table.insert(lines, "| " .. r.label .. " | " .. table.concat(cells, " | ") .. " |")
end
print("\n" .. table.concat(lines, "\n"))
print(("\n_Times in milliseconds, best of 3 (5 for loading), interpreted. Every column but the last runs the same Luau bytecode (version 6, from LumenLuau). Compiling uses each runner's own compiler: native Luau's, LumenLuau's, and for Fiu the faster of LuauVM's and vLuau's. Tests are the snippets in `tests/cases.luau`: Lumen's own tests, which emphasise what it was built to match, so they favour LumenVM._"))
for _, r in rows do
	if r.fiuCompilers then
		print(("%s, Fiu's compilers: LuauVM %s ms, vLuau %s ms"):format(r.label, ms(r.fiuCompilers.LuauVM), ms(r.fiuCompilers.vLuau)))
	end
end

if JSON_PATH then
	local names = {}
	for i, runner in runners do
		names[i] = { name = runner.name, reference = runner.reference == true }
	end
	fs.writeFile(JSON_PATH, serde.encode("json", { runners = names, rows = rows, date = os.date("%Y-%m-%d") }, true))
	print("Wrote " .. JSON_PATH)
end
