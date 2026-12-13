-- Conformance test: runs each snippet with native Luau and with each Lumen
-- build, and checks that the results match:
--   Lumen      from source
--   Lumen      from bytecode (Lumen.toBytecode, then loaded back)
--   LumenLite  from source
--   Lumen.min and LumenLite.min, the minified files, from source
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/conformance

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local Lumen = require("../Lumen")
local LumenLite = require("../LumenLite")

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
}

-- The minified files (made by `lune run tools/build`) are tested too.
for _, name in { "Lumen", "LumenLite" } do
	local file = name .. ".min.luau"
	if fs.isFile(file) then
		local module = luau.load(luau.compile(fs.readFile(file), { optimizationLevel = 2 }), { debugName = name .. ".min" })()
		table.insert(builds, { name = name .. ".min", mode = "source", module = module, load = function(src) return module(src, env(), "Case") end })
	end
end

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

print(("%-14s %-9s %s"):format("build", "from", "result"))
for _, build in builds do
	local failedList = if #build.failed > 0 then "  failed: " .. table.concat(build.failed, ", ") else ""
	local isolation = if build.module == nil then "" elseif build.isolated then ", scripts isolated" else ", NOT isolated"
	print(("%-14s %-9s %d/%d passed%s%s"):format(build.name, build.mode, build.passed, #CASES, isolation, failedList))
end
if anyFailed then
	process.exit(1)
end
