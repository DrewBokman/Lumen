-- Benchmark: compares Lumen, LumenLite and LumenVM with native Luau and, when they
-- have been downloaded, with other Luau-in-Luau loaders. Then rewrites the
-- table in README.md between the "benchmark:start" and "benchmark:end"
-- markers.
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/fetch-competitors [path/to/LuauVM.rbxm]   -- once, optional
--   lune run tests/benchmark               -- interpreted; updates README.md
--   lune run tests/benchmark --native      -- native code generation; prints only
--   lune run tests/benchmark --no-readme   -- interpreted; prints only
--
-- Roblox runs ordinary scripts interpreted, while Lune compiles modules to
-- native code by default. So this script loads every module itself, with
-- native code generation off unless --native is given.
--
-- Calling getfenv() in Luau marks the environment it returns as unsafe, which
-- turns off fast built-in calls (type, select, math.*, ...) for every function
-- using that environment. In Roblox each script has its own environment, but
-- in Lune chunks share one. So this script never calls getfenv() itself, it
-- runs the test cases (some of which do) only after every timing, and it
-- gives modules that name getfenv or setfenv their own environment: Luau
-- turns off those optimizations for such a script anyway when compiling it.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local CASES = require("./cases")

local NATIVE_CODEGEN = table.find(process.args, "--native") ~= nil
local WRITE_README = not NATIVE_CODEGEN and table.find(process.args, "--no-readme") == nil
local VENDOR = "tests/vendor"

--------------------------------------------------------------------------------
-- Loading modules with native code generation off
--------------------------------------------------------------------------------

local cache = {}
local loadFile

-- The globals scripts and isolated modules get, copied by name.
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

local function dirname(path)
	return path:match("^(.*)/[^/]*$") or "."
end

-- A require that resolves "./x" and "@self/x" the way Luau does.
local function makeRequire(file)
	local isInit = file:match("/init%.luau$") ~= nil
	local here = dirname(file)
	return function(path)
		if path:sub(1, 6) == "@lune/" then
			return require(path)
		end
		local base
		if path:sub(1, 6) == "@self/" then
			base = here .. "/" .. path:sub(7)
		elseif path:sub(1, 2) == "./" then
			base = (if isInit then dirname(here) else here) .. "/" .. path:sub(3)
		else
			error("unsupported require: " .. path)
		end
		for _, candidate in { base .. ".luau", base .. "/init.luau" } do
			if fs.isFile(candidate) then
				return loadFile(candidate)
			end
		end
		error("cannot find module " .. base)
	end
end

loadFile = function(file)
	if cache[file] == nil then
		-- `require` arrives as the chunk's argument, prepended on line 1 so
		-- line numbers stay put. No custom environment: that would turn off
		-- Luau's fast built-ins, which Roblox scripts keep.
		local source = "local require = ...; " .. fs.readFile(file)
		local namesFenv = string.find(source, "%f[%w_]getfenv%f[^%w_]") or string.find(source, "%f[%w_]setfenv%f[^%w_]")
		local chunk = luau.load(luau.compile(source, { optimizationLevel = 2 }), {
			debugName = file,
			codegenEnabled = NATIVE_CODEGEN,
			environment = if namesFenv then env() else nil,
		})
		cache[file] = chunk(makeRequire(file))
	end
	return cache[file]
end

--------------------------------------------------------------------------------
-- Loaders
--------------------------------------------------------------------------------

local loaders, missing = {}, {}

local function addLoader(name, file, makeLoad)
	if file and not fs.isFile(file) then
		table.insert(missing, name)
		return
	end
	local module, requireMs, heapKb
	if file then
		local startHeap, start = collectgarbage("count"), os.clock()
		module = loadFile(file)
		requireMs = (os.clock() - start) * 1000
		heapKb = collectgarbage("count") - startHeap
	end
	table.insert(loaders, { name = name, module = module, load = makeLoad(module), requireMs = requireMs, heapKb = heapKb })
end

addLoader("Native", nil, function()
	return function(src)
		return luau.load(luau.compile(src, { optimizationLevel = 2 }), { codegenEnabled = NATIVE_CODEGEN })
	end
end)
addLoader("Lumen", "dist/lumen/Lumen.luau", function(Lumen)
	return function(src)
		return Lumen(src, env(), "Bench")
	end
end)
addLoader("LumenLuau", "dist/luau/LumenLuau.luau", function(LumenLuau)
	return function(src)
		return LumenLuau(src, env(), "Bench")
	end
end)
addLoader("LumenLite", "dist/lumen/LumenLite.luau", function(LumenLite)
	return function(src)
		return LumenLite(src, env(), "Bench")
	end
end)
-- LumenVM runs Luau bytecode: compiling is Luau's compiler (native code),
-- then loading the bytecode. The table shows both, and the second alone.
addLoader("LumenVM", "dist/luau/LumenVM.luau", function(LumenVM)
	return function(src)
		return LumenVM(luau.compile(src, { optimizationLevel = 2 }), env(), "Bench")
	end
end)
addLoader("Adonis", VENDOR .. "/adonis/Loadstring.luau", function(Adonis)
	return function(src)
		return Adonis(src, env())
	end
end)
addLoader("LuauVM", VENDOR .. "/luauvm/init.luau", function(LuauVM)
	return function(src)
		return LuauVM(src)
	end
end)
addLoader("vLuau", VENDOR .. "/vluau/init.luau", function(vLuau)
	return function(src)
		return vLuau(src, env(), "Bench")
	end
end)

-- Loaders that compile to a bytecode string and load it back: how.
local BYTECODE = {
	Native = {
		save = function(_, src)
			return luau.compile(src, { optimizationLevel = 2 })
		end,
		load = function(_, bytecode)
			return luau.load(bytecode, { codegenEnabled = NATIVE_CODEGEN })
		end,
	},
	Lumen = {
		save = function(module, src)
			return module.toBytecode(src)
		end,
		load = function(module, bytecode)
			return module(bytecode, env())
		end,
	},
	LumenLuau = {
		save = function(module, src)
			return module.compile(src)
		end,
		load = function(module, bytecode)
			return module.load(bytecode, env())
		end,
	},
	LumenVM = {
		save = function(_, src)
			return luau.compile(src, { optimizationLevel = 2 })
		end,
		load = function(module, bytecode)
			return module(bytecode, env())
		end,
	},
}

-- Compiles `src`; returns the function, or nil if it does not compile.
local function compile(loader, src)
	local ok, fn = pcall(loader.load, src)
	return if ok and type(fn) == "function" then fn else nil
end

--------------------------------------------------------------------------------
-- Workloads
--------------------------------------------------------------------------------

local WORKLOADS = {
	{ "Closures and method calls", [[
		local Obj = {} Obj.__index = Obj
		function Obj.new(v) return setmetatable({ v = v }, Obj) end
		function Obj:add(n) self.v = self.v + n return self end
		local o = Obj.new(0)
		for i = 1, 300000 do o:add(1) end
		local fs = {}
		for i = 1, 50000 do fs[i] = function() return i end end
		local s = 0
		for i = 1, #fs do s = s + fs[i]() end
		return o.v + s
	]] },
	{ "Recursive fib(24)", [[
		local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
		return fib(24)
	]] },
	{ "Caught errors", [[
		local function nearby() error("x") end
		local function deep(n) if n == 0 then local t = nil return t.x end return deep(n - 1) + 1 end
		local caught = 0
		for i = 1, 5000 do
			if not pcall(nearby) then caught = caught + 1 end
			if not pcall(deep, 20) then caught = caught + 1 end
		end
		return caught
	]] },
	{ "Tight arithmetic loop", [[
		local s = 0
		for i = 1, 2000000 do s = s + i % 7 * 2 end
		return s
	]] },
	{ "Strings", [[
		local parts = {}
		for i = 1, 100000 do parts[#parts + 1] = tostring(i) .. "," end
		local s = table.concat(parts)
		local n = 0
		for w in string.gmatch(s, "%d+") do n = n + 1 end
		return n
	]] },
	{ "Tables", [[
		local t = {}
		for i = 1, 200000 do t[i] = { x = i, y = i * 2 } end
		local s = 0
		for i = 1, #t do s = s + t[i].x + t[i].y end
		for _, v in ipairs(t) do s = s + v.x end
		return s
	]] },
	{ "Module-level table used in a function", [[
		local Config = { rate = 3, bonus = 1 }
		local function score(i) return i * Config.rate + Config.bonus end
		local total = 0
		for i = 1, 300000 do total = total + score(i) end
		return total
	]] },
	{ "Inheritance and method dispatch", [[
		local Base = {} Base.__index = Base
		function Base.new(x) return setmetatable({ x = x }, Base) end
		function Base:get() return self.x end
		local Derived = setmetatable({}, { __index = Base }) Derived.__index = Derived
		function Derived.new(x) local o = Base.new(x) return setmetatable(o, Derived) end
		function Derived:twice() return self:get() * 2 end
		local objects = {}
		for i = 1, 100 do objects[i] = if i % 2 == 0 then Derived.new(i) else Base.new(i) end
		local s = 0
		for round = 1, 2000 do
			for i = 1, 100 do
				local o = objects[i]
				s = s + (if o.twice then o:twice() else o:get())
			end
		end
		return s
	]] },
	{ "Sort with a script comparator", [[
		local t = {}
		for i = 1, 60000 do t[i] = (i * 7919) % 100003 end
		table.sort(t, function(a, b) return a > b end)
		return t[1] - t[#t]
	]] },
	{ "Coroutines (resume and yield)", [[
		local producer = coroutine.wrap(function()
			for i = 1, 100000 do coroutine.yield(i) end
		end)
		local s = 0
		for _ = 1, 100000 do s = s + producer() end
		return s
	]] },
	{ "Varargs and select", [[
		local function sum(...)
			local s = 0
			for i = 1, select("#", ...) do s = s + (select(i, ...)) end
			return s
		end
		local function pass(...) return sum(...) end
		local total = 0
		for i = 1, 50000 do total = total + pass(i, 2, 3, 4, 5) end
		return total
	]] },
	{ "Iteration (pairs, ipairs, next)", [[
		local dict, list = {}, {}
		for i = 1, 20000 do dict["k" .. i] = i list[i] = i end
		local s = 0
		for _ = 1, 10 do
			for _, v in pairs(dict) do s = s + v end
			for _, v in ipairs(list) do s = s + v end
			for _, v in next, list do s = s + v end
		end
		return s
	]] },
	{ "Floating-point math", [[
		local x, y, vx, vy = 0.5, 0.25, 0.01, -0.02
		local e = 0
		for i = 1, 300000 do
			local d = math.sqrt(x * x + y * y) + 0.001
			vx = vx - x / (d * d * d) * 0.0001
			vy = vy - y / (d * d * d) * 0.0001
			x, y = x + vx, y + vy
			e = e + 0.5 * (vx * vx + vy * vy)
		end
		return math.floor(e * 1000)
	]] },
	{ "String methods", [[
		local n = 0
		for i = 1, 40000 do
			local s = string.format("item-%05d:%s", i, if i % 2 == 0 then "even" else "odd")
			if s:find("even", 1, true) then n = n + #s:upper() end
			n = n + #s:sub(6, 10) + (s:match("%d+") and 1 or 0)
		end
		return n
	]] },
}

-- Cold start: compile, load and run a short script once, as a game does with
-- a one-off command.
local COLD = [[
local Players = {}
for i = 1, 8 do Players[i] = { name = "p" .. i, score = i * 10 } end
local function best(list)
	local top = list[1]
	for _, p in ipairs(list) do if p.score > top.score then top = p end end
	return top
end
local function describe(p) return string.format("%s:%d", p.name, p.score) end
local out = {}
for i, p in ipairs(Players) do out[i] = describe(p) end
return describe(best(Players)) .. " " .. table.concat(out, ",")
]]

-- A 1,050-line Lua 5.1 script (every loader can parse it), for compile time.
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

local RECURSION = [[
local function d(n) if n == 0 then return 0 end return 1 + d(n - 1) end
local lo, hi = 1, 200000
while lo < hi do
	local mid = math.floor((lo + hi + 1) / 2)
	if pcall(d, mid) then lo = mid else hi = mid - 1 end
end
return lo
]]

-- Large, real code: Lumen's own source, about 3,400 lines of modern Luau
-- (types, closures, metatables, string handling). Each loader compiles it;
-- then the copy running inside the loader compiles and runs scripts itself.
local LARGE_SOURCE = fs.readFile("src/Lumen.luau")
local LARGE_LINES = select(2, LARGE_SOURCE:gsub("\n", "")) + 1
local GUEST_PROGRAM = [[
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
return fib(18)
]]
local GUEST_RESULT = 2584

local function best(fn, reps)
	local fastest = math.huge
	for _ = 1, reps do
		local start = os.clock()
		fn()
		fastest = math.min(fastest, os.clock() - start)
	end
	return fastest * 1000
end

-- Serialises results for comparison. Error messages name different chunks,
-- so only the text after "chunk:line: " is compared.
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

print(("Mode: %s"):format(if NATIVE_CODEGEN then "native code generation" else "interpreted"))
if #missing > 0 then
	print("Not downloaded (see tests/fetch-competitors.luau): " .. table.concat(missing, ", "))
end

local native = loaders[1]
local expectedWork = {}

for _, loader in loaders do
	local started = os.clock()
	loader.compileMs = best(function()
		compile(loader, BIG)
	end, 5)
	local bytecodeWays = BYTECODE[loader.name]
	if bytecodeWays then
		local bytecode = bytecodeWays.save(loader.module, BIG)
		loader.bytecodeKb = #bytecode / 1024
		loader.bytecodeMs = best(function()
			bytecodeWays.load(loader.module, bytecode)
		end, 5)
		loader.saveMs = best(function()
			bytecodeWays.save(loader.module, BIG)
		end, 5)
	end

	-- Cold start.
	loader.coldMs = best(function()
		local fn = compile(loader, COLD)
		if fn then
			fn()
		end
	end, 5)

	loader.work = {}
	for index, workload in WORKLOADS do
		local fn = compile(loader, workload[2])
		if fn then
			local result
			loader.work[index] = best(function()
				result = fn()
			end, 3)
			if loader == native then
				expectedWork[index] = result
			elseif result ~= expectedWork[index] then
				loader.work[index] = "wrong result"
			end
		end
	end

	-- Large code: compile Lumen.luau, then use the loaded copy.
	local large = compile(loader, LARGE_SOURCE)
	if not large then
		loader.largeCompileMs, loader.guestCompileMs, loader.guestRunMs = "can't parse", "–", "–"
	else
		loader.largeCompileMs = best(function()
			compile(loader, LARGE_SOURCE)
		end, 3)
		local ok, guest = pcall(large)
		if not ok or guest == nil then
			loader.guestCompileMs, loader.guestRunMs = "failed", "failed"
		else
			loader.guestCompileMs = best(function()
				guest(BIG, env())
			end, 3)
			local program = guest(GUEST_PROGRAM, env())
			local result
			loader.guestRunMs = best(function()
				result = program()
			end, 3)
			if result ~= GUEST_RESULT then
				loader.guestRunMs = "wrong result"
			end
		end
	end

	local fn = compile(loader, RECURSION)
	local ok, depth = false, nil
	if fn then
		ok, depth = pcall(fn)
	end
	loader.depth = if ok then depth else nil
	print(("Measured %s in %.1f s"):format(loader.name, os.clock() - started))
end

-- The test cases last: some call getfenv (see the top of this file).
local expected = {}
for i, src in CASES do
	-- Compiled as tests/conformance does (no inlining), so that cases about
	-- stack traces and function names have their functions on the stack.
	expected[i] = runAll(luau.load(luau.compile(src)))
end
for _, loader in loaders do
	loader.passed = 0
	if loader ~= native then
		for i, src in CASES do
			local fn
			if loader.name == "LumenVM" then
				-- The same bytecode as `expected`: inlining changes tracebacks.
				fn = loader.module(luau.compile(src), env(), "Bench")
			else
				fn = compile(loader, src)
			end
			if fn and runAll(fn) == expected[i] then
				loader.passed += 1
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Report
--------------------------------------------------------------------------------

local function commas(n)
	local s = tostring(math.floor(n + 0.5))
	local formatted
	repeat
		s, formatted = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
	until formatted == 0
	return s
end

local function ms(value)
	if type(value) ~= "number" then
		return value or "–"
	end
	return if value < 1 then string.format("%.2f", value) elseif value < 10 then string.format("%.1f", value) else commas(value)
end

local function size(kb)
	return if kb >= 1024 then string.format("~%.0f MB", kb / 1024) else string.format("~%.0f KB", kb)
end

local TITLES = {
	Native = "Native",
	Lumen = "**Lumen**",
	LumenLite = "**LumenLite**",
	LumenLuau = "**LumenLuau**",
	LumenVM = "**LumenVM** (Luau bytecode)",
	Adonis = "Adonis (Yueliang + FiOne)",
	LuauVM = "LuauVM",
	vLuau = "vLuau",
}

local header, align = { "" }, { "---" }
for _, loader in loaders do
	header[#header + 1] = TITLES[loader.name]
	align[#align + 1] = "---:"
end
local rows = {
	"| " .. table.concat(header, " | ") .. " |",
	"| " .. table.concat(align, " | ") .. " |",
}
local function row(label, cell)
	local cells = { label }
	for _, loader in loaders do
		cells[#cells + 1] = cell(loader)
	end
	rows[#rows + 1] = "| " .. table.concat(cells, " | ") .. " |"
end

row(("Compile a %s-line script"):format(commas(BIG_LINES)), function(loader)
	return ms(loader.compileMs)
end)
row("That script: compile it to bytecode", function(loader)
	return ms(loader.saveMs)
end)
row("That script: bytecode size", function(loader)
	return if loader.bytecodeKb then string.format("%.0f KB", loader.bytecodeKb) else "–"
end)
row("That script: load it from bytecode", function(loader)
	return ms(loader.bytecodeMs)
end)
row("Cold start: compile and run a 15-line script once", function(loader)
	return ms(loader.coldMs)
end)
for index, workload in WORKLOADS do
	row(workload[1], function(loader)
		return ms(loader.work[index])
	end)
end
row(("Large code: compile `Lumen.luau` (%s lines of modern Luau)"):format(commas(LARGE_LINES)), function(loader)
	return ms(loader.largeCompileMs)
end)
row(("Large code: that `Lumen.luau` compiling the %s-line script"):format(commas(BIG_LINES)), function(loader)
	return ms(loader.guestCompileMs)
end)
row("Large code: that `Lumen.luau` running fib(18)", function(loader)
	return ms(loader.guestRunMs)
end)
row("Cost to `require` the module (time, memory allocated)", function(loader)
	return if loader.requireMs then ("%s ms, %s"):format(ms(loader.requireMs), size(loader.heapKb)) else "–"
end)
row(("Tests passed (out of %d)"):format(#CASES), function(loader)
	return if loader == native then "–" else tostring(loader.passed)
end)
row("Deepest recursion", function(loader)
	return if loader.depth then commas(loader.depth) else "failed"
end)

local notes = {
	("_Generated by `lune run tests/benchmark` on %s. %s Times in milliseconds, lower is better: best of 3 runs, or of 5 for compiling. Tests are the snippets in `tests/cases.luau`, compared with native Luau. No script or loader here can turn off Luau's fast built-ins for the others (see the top of `tests/benchmark.luau`)._"):format(
		os.date("%Y-%m-%d"),
		if NATIVE_CODEGEN
			then "With native code generation (like `--!native`)."
			else "Interpreted (native code generation off), as Roblox runs ordinary scripts."
	),
}
if #missing > 0 then
	table.insert(
		notes,
		("_Not included in this run: %s. Download them with `lune run tests/fetch-competitors`._"):format(table.concat(missing, ", "))
	)
end

local tableText = table.concat(rows, "\n") .. "\n\n" .. table.concat(notes, "\n\n")
print("\n" .. tableText)

if WRITE_README then
	local readme = fs.readFile("README.md")
	local startMarker, endMarker = "<!-- benchmark:start -->", "<!-- benchmark:end -->"
	local a = readme:find(startMarker, 1, true)
	local b = readme:find(endMarker, 1, true)
	if a and b and a < b then
		readme = readme:sub(1, a + #startMarker - 1) .. "\n" .. tableText .. "\n" .. readme:sub(b)
		fs.writeFile("README.md", readme)
		print("\nUpdated the table in README.md.")
	else
		print("\nREADME.md has no benchmark:start / benchmark:end markers; not updated.")
	end
end
