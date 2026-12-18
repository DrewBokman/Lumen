-- Benchmark: compares Lumen, LumenLite and LumenVM with native Luau and, when they
-- have been downloaded, with other Luau-in-Luau loaders, on time and on
-- memory. Then rewrites the tables in README.md between the "benchmark:start"
-- and "benchmark:end" markers, and between "memory:start" and "memory:end".
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/fetch-competitors [path/to/LuauVM.rbxm]   -- once, optional
--   lune run tests/benchmark               -- interpreted; updates README.md
--   lune run tests/benchmark --native      -- native code generation; prints only
--   lune run tests/benchmark --no-readme   -- interpreted; prints only
--   lune run tests/benchmark --no-memory   -- skips the memory measurements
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
-- Internal: `--memory-probe <loader>` measures one loader's memory in a
-- process of its own and prints the results (see Memory below).
local probeAt = table.find(process.args, "--memory-probe")
local PROBE = probeAt and process.args[probeAt + 1]
local partAt = table.find(process.args, "--part")
local PROBE_PART = partAt and process.args[partAt + 1]
local workAt = table.find(process.args, "--workloads")
local PROBE_WORK = workAt and process.args[workAt + 1]

--------------------------------------------------------------------------------
-- Loading modules with native code generation off
--------------------------------------------------------------------------------

local cache = {}
local bytecodeCache = {}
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
local function makeRequire(file, modules)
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
				return loadFile(candidate, modules)
			end
		end
		error("cannot find module " .. base)
	end
end

-- Compiles a file once; `loadFile` loads it from that bytecode. With a
-- `modules` table of its own, a file and what it requires are loaded afresh
-- from bytecode compiled earlier (the memory measurements use this).
local function compileFile(file)
	if bytecodeCache[file] == nil then
		-- `require` arrives as the chunk's argument, prepended on line 1 so
		-- line numbers stay put.
		local source = "local require = ...; " .. fs.readFile(file)
		local namesFenv = string.find(source, "%f[%w_]getfenv%f[^%w_]") or string.find(source, "%f[%w_]setfenv%f[^%w_]")
		bytecodeCache[file] = { luau.compile(source, { optimizationLevel = 2 }), namesFenv }
	end
	return bytecodeCache[file]
end

loadFile = function(file, modules)
	modules = modules or cache
	if modules[file] == nil then
		local compiled = compileFile(file)
		-- No custom environment: that would turn off Luau's fast built-ins,
		-- which Roblox scripts keep.
		local chunk = luau.load(compiled[1], {
			debugName = file,
			codegenEnabled = NATIVE_CODEGEN,
			environment = if compiled[2] then env() else nil,
		})
		modules[file] = chunk(makeRequire(file, modules))
	end
	return modules[file]
end

--------------------------------------------------------------------------------
-- Loaders
--------------------------------------------------------------------------------

local loaders, missing = {}, {}

local function addLoader(name, file, makeLoad)
	if PROBE and name ~= PROBE then
		return
	end
	if file and not fs.isFile(file) then
		table.insert(missing, name)
		return
	end
	if PROBE then
		-- The memory probe requires the module itself, when it measures.
		table.insert(loaders, { name = name, file = file, makeLoad = makeLoad })
		return
	end
	-- The time includes compiling the module with Luau's compiler, as a
	-- require in Roblox does. Its memory is measured later (see Memory).
	local module, requireMs
	if file then
		local start = os.clock()
		module = loadFile(file)
		requireMs = (os.clock() - start) * 1000
	end
	table.insert(loaders, { name = name, file = file, module = module, load = makeLoad(module), makeLoad = makeLoad, requireMs = requireMs })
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

local WORKLOADS = require("./workloads")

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
local LARGE_SOURCE = fs.readFile("dist/lumen/Lumen.luau")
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
-- Memory: what a module and a loaded script keep, what they allocate, and how
-- much garbage the workloads make. tests/memory.luau says how each is
-- measured and how precise it is. Each loader is measured in fresh processes
-- (`--memory-probe`), MEMORY_ROUNDS of them, so that nothing else is in its
-- heap.
--------------------------------------------------------------------------------

local Memory = require("./memory")
local serde = require("@lune/serde")
local MEASURE_MEMORY = table.find(process.args, "--no-memory") == nil
local MEMORY_ROUNDS = 5
local MEMORY_COPIES = 10

-- The 1,050-line script, then a call of each of its 150 functions, so that
-- running it once runs every function in it.
local calls = {}
for i = 1, 150 do
	calls[i] = ("f%d(3, 2, 1)"):format(i)
end
local MEMORY_SCRIPT = BIG .. table.concat(calls, "\n") .. "\n"
local MEMORY_BYTECODE = luau.compile(MEMORY_SCRIPT, { optimizationLevel = 2 })

-- Loads MEMORY_SCRIPT. Native Luau and LumenVM load bytecode compiled
-- beforehand, so Luau's compiler is not counted for them.
local function memoryLoad(loader)
	if loader.name == "Native" then
		return luau.load(MEMORY_BYTECODE, { codegenEnabled = NATIVE_CODEGEN })
	elseif loader.name == "LumenVM" then
		return loader.module(MEMORY_BYTECODE, env(), "Bench")
	end
	return compile(loader, MEMORY_SCRIPT)
end

-- Each measurement runs in a function of its own: see tests/memory.luau.
local hold = Memory.hold

-- The module's first require in the process, as in a game. (A second copy
-- of a module in the same process can let go of memory the first holds,
-- which would be counted against it.)
local function moduleHeld(loader)
	local base = Memory.live()
	hold.module = loadFile(loader.file)
	return Memory.live() - base
end

local function loadCopies(loader)
	hold.copies = {}
	for k = 1, MEMORY_COPIES do
		hold.copies[k] = memoryLoad(loader)
	end
end

local function runCopies()
	for k = 1, MEMORY_COPIES do
		hold.copies[k]()
	end
end

local function scriptHeld(loader)
	local base = Memory.live()
	loadCopies(loader)
	local loaded = Memory.live()
	runCopies()
	local ran = Memory.live()
	hold.copies = nil
	return (loaded - base) / MEMORY_COPIES, (ran - base) / MEMORY_COPIES
end

local function moduleAllocated(loader)
	return (Memory.allocated(function()
		hold.module = loadFile(loader.file)
	end))
end

local function scriptAllocated(loader)
	local loadKb = Memory.allocated(function()
		hold.script = memoryLoad(loader)
	end)
	local runKb = Memory.allocated(function()
		hold.script()
	end)
	hold.script = nil
	return loadKb, runKb
end

-- Garbage made by one run of a workload, and the best of 3 times with
-- collections deferred; or nil and the KB it is known to exceed, if it made
-- too much to measure.
local function workloadDeferred(loader, source)
	hold.work = compile(loader, source)
	local fastest, made, most = math.huge, nil, 0
	for _ = 1, 3 do
		local kb, other = Memory.allocated(function()
			hold.work()
		end)
		if kb then
			made = kb
			fastest = math.min(fastest, other)
		else
			most = math.max(most, other)
		end
	end
	hold.work = nil
	if made then
		return made, fastest * 1000
	end
	return nil, most
end

local function workloadNormal(loader, source)
	hold.work = compile(loader, source)
	local ms = best(function()
		hold.work()
	end, 3)
	hold.work = nil
	return ms
end

-- Compiles every file beside a loader's module (with Luau's compiler, into
-- `bytecodeCache`), so that compiling and the bytecode strings are not counted.
local function precompile(dir)
	for _, name in fs.readDir(dir) do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			precompile(path)
		elseif path:match("%.luau$") then
			compileFile(path)
		end
	end
end

local function runProbe(loader)
	local out = {}
	if loader.file then
		precompile(dirname(loader.file))
	end
	if PROBE_PART == "module-held" then
		Memory.deferCollections(false)
		out.moduleHeldKb = moduleHeld(loader)
		return out
	elseif PROBE_PART == "module-allocated" then
		Memory.deferCollections(true)
		out.moduleAllocKb = moduleAllocated(loader) or false
		return out
	end
	if loader.file then
		loader.module = loadFile(loader.file)
	end
	loader.load = loader.makeLoad(loader.module)
	local warm = memoryLoad(loader)
	if warm then
		-- Once, so that anything a first load or run sets up is already there.
		warm()
	end
	warm = nil
	Memory.deferCollections(false)
	out.scriptHeldKb, out.scriptRunHeldKb = scriptHeld(loader)
	Memory.deferCollections(true)
	local loadKb, runKb = scriptAllocated(loader)
	out.scriptAllocKb, out.scriptRunAllocKb = loadKb or false, runKb or false
	if PROBE_WORK then
		out.work = {}
		for index in PROBE_WORK:gmatch("%d+") do
			local made, ms = workloadDeferred(loader, WORKLOADS[tonumber(index)][2])
			out.work[index] = { garbageKb = made or false, deferredMs = if made then ms else nil }
		end
		Memory.deferCollections(false)
		for index in PROBE_WORK:gmatch("%d+") do
			out.work[index].normalMs = workloadNormal(loader, WORKLOADS[tonumber(index)][2])
		end
	end
	Memory.deferCollections(false)
	return out
end

if PROBE then
	print("MEMORY " .. serde.encode("json", runProbe(loaders[1])))
	process.exit(0)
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

-- Memory, each loader in fresh processes (see Memory above).
local commonWork = {}
for index in WORKLOADS do
	local everyone = true
	for _, loader in loaders do
		if type(loader.work[index]) ~= "number" then
			everyone = false
		end
	end
	if everyone then
		table.insert(commonWork, index)
	end
end

if MEASURE_MEMORY then
	for _, loader in loaders do
		local started = os.clock()
		loader.memory = {}
		local runs = {}
		for round = 1, MEMORY_ROUNDS do
			for _, part in { "module-held", "module-allocated", "script" } do
				if part == "script" or loader.file then
					table.insert(runs, { part = part, workloads = round == 1 and part == "script" })
				end
			end
		end
		for _, run in runs do
			local args = { "run", "tests/benchmark", "--memory-probe", loader.name, "--part", run.part }
			if NATIVE_CODEGEN then
				table.insert(args, "--native")
			end
			if run.workloads then
				-- The workloads take long: once, in the first round.
				table.insert(args, "--workloads")
				table.insert(args, table.concat(commonWork, ","))
			end
			local result = process.exec("lune", args)
			local json = result.ok and result.stdout:match("MEMORY (%b{})")
			if not json then
				error(("memory probe for %s failed:\n%s%s"):format(loader.name, result.stdout, result.stderr))
			end
			local out = serde.decode("json", json)
			for key, value in out do
				if key ~= "work" then
					loader.memory[key] = loader.memory[key] or {}
					table.insert(loader.memory[key], value)
				end
			end
			if out.work then
				-- Workloads that made more garbage than can be measured (a
				-- cycle finished while they ran, so more than about 250 MB)
				-- are left out of the sum and of the share of time.
				local garbageKb, deferredMs, normalMs = 0, 0, 0
				loader.unmeasured = 0
				for _, w in out.work do
					if w.garbageKb then
						garbageKb += w.garbageKb
						deferredMs += w.deferredMs
						normalMs += w.normalMs
					else
						loader.unmeasured += 1
					end
				end
				loader.garbageMb = garbageKb / 1024
				loader.gcShare = if normalMs > 0 then math.max(0, 1 - deferredMs / normalMs) else nil
			end
		end
		print(("Measured memory for %s in %.1f s"):format(loader.name, os.clock() - started))
	end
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
row("Time to `require` the module", function(loader)
	return if loader.requireMs then ms(loader.requireMs) else "–"
end)
row(("Lumen's own test snippets passed (out of %d; they favour Lumen)"):format(#CASES), function(loader)
	return if loader == native then "–" else tostring(loader.passed)
end)
row("Deepest recursion", function(loader)
	return if loader.depth then commas(loader.depth) else "failed"
end)

local notes = {
	("_Generated by `lune run tests/benchmark` on %s. %s Times in milliseconds, lower is better: best of 3 runs, or of 5 for compiling. Tests are the snippets in `tests/cases.luau`, compared with native Luau: Lumen's own tests, written alongside it, so they emphasise what it was built to match (error messages, tracebacks, `getfenv` and `setfenv`, iteration order) and favour it; they are not a neutral measure of correctness. No script or loader here can turn off Luau's fast built-ins for the others (see the top of `tests/benchmark.luau`)._"):format(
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

-- The memory table.
local memoryText
if MEASURE_MEMORY then
	local function size(kb)
		return if math.abs(kb) < 10 then string.format("%.1f", kb) else commas(kb)
	end
	-- The median, and the lowest and highest of the rounds.
	local function spread(loader, key, scale)
		local list = {}
		for _, value in (loader.memory and loader.memory[key]) or {} do
			if value then
				table.insert(list, value / (scale or 1))
			end
		end
		if #list == 0 then
			return if loader.memory and loader.memory[key] then "too much to measure" else "–"
		end
		local mid, low, high = Memory.median(list)
		if size(low) == size(high) then
			return size(mid)
		end
		return ("%s (%s–%s)"):format(size(mid), size(low), size(high))
	end
	local memoryRows = { rows[1], rows[2] }
	local function memoryRow(label, cell)
		local cells = { label }
		for _, loader in loaders do
			cells[#cells + 1] = cell(loader)
		end
		memoryRows[#memoryRows + 1] = "| " .. table.concat(cells, " | ") .. " |"
	end
	memoryRow("Module: memory it keeps after `require` (KB)", function(loader)
		return spread(loader, "moduleHeldKb")
	end)
	memoryRow("Module: memory allocated by `require` (KB)", function(loader)
		return spread(loader, "moduleAllocKb")
	end)
	memoryRow(("Loaded script (the %s-line one): memory each copy keeps, loaded (KB)"):format(commas(BIG_LINES)), function(loader)
		return spread(loader, "scriptHeldKb")
	end)
	memoryRow("Loaded script: memory each copy keeps after running once (KB)", function(loader)
		return spread(loader, "scriptRunHeldKb")
	end)
	memoryRow("Loaded script: memory allocated loading it (KB)", function(loader)
		return spread(loader, "scriptAllocKb")
	end)
	memoryRow("Loaded script: memory allocated running it once (KB)", function(loader)
		return spread(loader, "scriptRunAllocKb")
	end)
	memoryRow(("Workloads: garbage made, one run of each of the %d every loader completes (MB)"):format(#commonWork), function(loader)
		if not loader.garbageMb then
			return "–"
		end
		if loader.unmeasured > 0 then
			return ("%s for %d of them; %d made too much to measure"):format(commas(loader.garbageMb), #commonWork - loader.unmeasured, loader.unmeasured)
		end
		return commas(loader.garbageMb)
	end)
	memoryRow("Workloads: share of their time spent collecting garbage (estimate)", function(loader)
		if not loader.gcShare then
			return "–"
		end
		local share = string.format("%.0f%%", loader.gcShare * 100)
		return if loader.unmeasured > 0 then ("%s (of those %d)"):format(share, #commonWork - loader.unmeasured) else share
	end)
	memoryText = table.concat(memoryRows, "\n")
		.. "\n\n"
		.. ("_Generated by `lune run tests/benchmark` on %s, in the same run as the table above. Each loader is measured in fresh Lune processes, one per figure and round; median of %d rounds, with the lowest and highest in brackets where they differ (most figures are the same in every round). Memory a module keeps and allocates is its first `require` in the process, not counting Luau's compiler. The loaded script is the %s-line one plus a call of each of its 150 functions, %d copies held at once; Native Luau and LumenVM load it from bytecode compiled beforehand. \"Keeps\" is live memory once garbage is collected: repeated measurements agree within a few KB (per copy, a tenth of that). \"Allocated\" is every object made, garbage included, exact to the byte when no collection runs in between, which the measurement checks. Garbage and the share of time collecting it come from one run of each workload (best of 3 for times), in the first round only; timings vary by several percent, so read the share as ±5 points. A workload that made more garbage than fits between two collections (about 250 MB) cannot be measured. Luau cannot force a collection: `tests/memory.luau` explains how each figure is worked out._"):format(
			os.date("%Y-%m-%d"),
			MEMORY_ROUNDS,
			commas(BIG_LINES),
			MEMORY_COPIES
		)
	print("\n" .. memoryText)
end

local function replaceBetween(text, name, body)
	local startMarker, endMarker = "<!-- " .. name .. ":start -->", "<!-- " .. name .. ":end -->"
	local a = text:find(startMarker, 1, true)
	local b = text:find(endMarker, 1, true)
	if a and b and a < b then
		return text:sub(1, a + #startMarker - 1) .. "\n" .. body .. "\n" .. text:sub(b), true
	end
	print(("\nREADME.md has no %s:start / %s:end markers; that table is not updated."):format(name, name))
	return text, false
end

if WRITE_README then
	local readme = fs.readFile("README.md")
	readme = replaceBetween(readme, "benchmark", tableText)
	if memoryText then
		readme = replaceBetween(readme, "memory", memoryText)
	end
	fs.writeFile("README.md", readme)
	print("\nUpdated README.md.")
end
