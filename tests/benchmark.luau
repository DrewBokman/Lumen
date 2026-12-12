-- Benchmark: compile and run times for native Luau, Lumen and LumenLite.
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/benchmark            -- interpreted, like normal Roblox scripts
--   lune run tests/benchmark --native   -- with native code generation, like --!native
--
-- Lune compiles required modules to native code by default, so this script
-- loads Lumen and LumenLite itself with native code generation off.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local NATIVE_CODEGEN = table.find(process.args, "--native") ~= nil

local function loadModule(path)
	local bytecode = luau.compile(fs.readFile(path), { optimizationLevel = 2 })
	return luau.load(bytecode, { debugName = path, codegenEnabled = NATIVE_CODEGEN })()
end

local Lumen = loadModule("Lumen.luau")
local LumenLite = loadModule("LumenLite.luau")

local function env()
	return setmetatable({}, { __index = getfenv() })
end

local WORKLOADS = {
	{ "closures and methods", [[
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
	{ "recursive fib(24)", [[
		local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
		return fib(24)
	]] },
	{ "arithmetic loop", [[
		local s = 0
		for i = 1, 2000000 do s = s + i % 7 * 2 end
		return s
	]] },
	{ "strings", [[
		local parts = {}
		for i = 1, 100000 do parts[#parts + 1] = tostring(i) .. "," end
		local s = table.concat(parts)
		local n = 0
		for w in string.gmatch(s, "%d+") do n = n + 1 end
		return n
	]] },
	{ "tables", [[
		local t = {}
		for i = 1, 200000 do t[i] = { x = i, y = i * 2 } end
		local s = 0
		for i = 1, #t do s = s + t[i].x + t[i].y end
		for _, v in ipairs(t) do s = s + v.x end
		return s
	]] },
	{ "module table in a function", [[
		local Config = { rate = 3, bonus = 1 }
		local function score(i) return i * Config.rate + Config.bonus end
		local total = 0
		for i = 1, 300000 do total = total + score(i) end
		return total
	]] },
}

-- A 1,050-line script for measuring compile time.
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

local function best(fn, reps)
	local fastest = math.huge
	for _ = 1, reps do
		local start = os.clock()
		fn()
		fastest = math.min(fastest, os.clock() - start)
	end
	return fastest * 1000
end

local loaders = {
	{ "native", function(src) return luau.load(luau.compile(src, { optimizationLevel = 2 }), { codegenEnabled = NATIVE_CODEGEN }) end },
	{ "Lumen", function(src) return assert(Lumen(src, env(), "Bench")) end },
	{ "LumenLite", function(src) return assert(LumenLite(src, env(), "Bench")) end },
}

print(("Mode: %s\n"):format(if NATIVE_CODEGEN then "native code generation" else "interpreted"))

print(("Compile a %d-line script (ms, best of 5)"):format(select(2, BIG:gsub("\n", ""))))
for _, loader in loaders do
	print(("  %-24s %8.2f"):format(loader[1], best(function() loader[2](BIG) end, 5)))
end
local bytecode = Lumen.toBytecode(BIG)
print(("  %-24s %8.2f   (%d bytes of bytecode)"):format("Lumen from bytecode", best(function() Lumen(bytecode, env()) end, 5), #bytecode))

local header = { ("\n%-28s"):format("Run time (ms, best of 3)") }
for _, loader in loaders do
	header[#header + 1] = ("%10s"):format(loader[1])
end
print(table.concat(header))
for _, workload in WORKLOADS do
	local row, results = { ("%-28s"):format(workload[1]) }, {}
	for _, loader in loaders do
		local fn = loader[2](workload[2])
		local result
		row[#row + 1] = ("%10.1f"):format(best(function() result = fn() end, 3))
		results[#results + 1] = tostring(result)
	end
	for i = 2, #results do
		if results[i] ~= results[1] then
			row[#row + 1] = "  MISMATCH: " .. table.concat(results, ", ")
			break
		end
	end
	print(table.concat(row))
end
