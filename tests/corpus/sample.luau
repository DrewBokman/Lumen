-- Runs one sample, sandboxed, and prints one line: "RESULT " and a JSON
-- summary of what it did. tests/corpus/run.luau starts it once per sample
-- and loader, each in its own process.
--
--   lune run tests/corpus/sample <script> <native|dist/lumen/Lumen.luau|dist/lumen/LumenLite.luau> <maxCalls> [tag]
--
-- The tag is ignored: run.luau uses it to find this process to stop it.
--
-- Set LOG=<file> to also write every library call the sample makes, one per
-- line, to compare where native Luau and Lumen first differ.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")

local SCRIPT, LOADER, MAX = process.args[1], process.args[2], tonumber(process.args[3]) or 200000
local source = fs.readFile(SCRIPT)
local native = LOADER == "native"

local Lumen
if not native then
	Lumen = luau.load(luau.compile(fs.readFile(LOADER), { optimizationLevel = 2 }), { debugName = LOADER, codegenEnabled = false })()
end

local format, sub, concat = string.format, string.sub, table.concat
local STOP = {} -- raised once the sample has made MAX library calls
local log = process.env.LOG and {}
local output, counts, total = {}, {}, 0

-- Every library function the sample can reach counts its calls (and logs
-- them with LOG set), and stops the sample after MAX calls in all.
local function wrap(name, f)
	return function(...)
		counts[name] = (counts[name] or 0) + 1
		total += 1
		if log then
			local parts = { name }
			local a, b, c, d = ...
			for _, v in { a or false, b or false, c or false, d or false } do
				parts[#parts + 1] = if type(v) == "string" then format("%q", sub(v, 1, 30)) elseif type(v) == "number" or type(v) == "boolean" then tostring(v) else type(v)
			end
			log[#log + 1] = concat(parts, " ")
		end
		if total >= MAX then
			error(STOP, 0)
		end
		return f(...)
	end
end

local function stub(name)
	return { new = function(...) return { __type = name, ... } end }
end

local function record(...)
	local t = table.pack(...)
	for i = 1, t.n do
		t[i] = tostring(t[i])
	end
	if #output < 200 then
		table.insert(output, concat(t, "\t"))
	end
end

-- Roughly what a Roblox script sees, with nothing that varies between runs.
local env = {
	print = record, warn = record,
	UDim = stub("UDim"), UDim2 = stub("UDim2"), Vector3 = stub("Vector3"),
	Vector2 = stub("Vector2"), Color3 = stub("Color3"), Rect = stub("Rect"),
	typeof = typeof, type = type, tostring = tostring, tonumber = tonumber,
	pairs = pairs, ipairs = ipairs, next = next, select = select, unpack = unpack,
	pcall = pcall, xpcall = xpcall, error = error, assert = assert,
	setmetatable = setmetatable, getmetatable = getmetatable,
	rawget = rawget, rawset = rawset, rawequal = rawequal, rawlen = rawlen,
	getfenv = getfenv, setfenv = setfenv, newproxy = newproxy,
	math = math, string = string, table = table, buffer = buffer, bit32 = bit32,
	coroutine = coroutine, utf8 = utf8, vector = vector, debug = { traceback = debug.traceback, info = debug.info },
	os = { clock = function() return 0 end, time = function() return 0 end, date = function() return "" end },
	tick = function() return 0 end, time = function() return 0 end,
	_VERSION = "Luau",
}
do -- the same random numbers on every run
	local seed = 12345
	local m = table.clone(math)
	m.randomseed = function() end
	m.random = function(a, b)
		seed = (seed * 1103515245 + 12345) % 2147483648
		local f = seed / 2147483648
		if a == nil then
			return f
		elseif b == nil then
			return 1 + math.floor(f * a)
		end
		return a + math.floor(f * (b - a + 1))
	end
	env.math = m
end
for k, v in env do
	-- getfenv, setfenv, pcall, xpcall and error stay as they are: wrapping
	-- them would change the stack levels they work with.
	if type(v) == "function" and k ~= "getfenv" and k ~= "setfenv" and k ~= "pcall" and k ~= "xpcall" and k ~= "error" then
		env[k] = wrap(k, v)
	elseif type(v) == "table" then
		local copy = {}
		for k2, v2 in v do
			copy[k2] = if type(v2) == "function" and k ~= "debug" and k ~= "coroutine" then wrap(k .. "." .. k2, v2) else v2
		end
		env[k] = copy
	end
end
env._G = env
env.loadstring = function(src, name)
	counts.loadstring = (counts.loadstring or 0) + 1
	if native then
		local ok, bytecode = pcall(luau.compile, src, { optimizationLevel = 1 })
		if not ok then
			return nil, tostring(bytecode)
		end
		local ok2, fn = pcall(luau.load, bytecode, { debugName = name or "chunk", codegenEnabled = false })
		if not ok2 then
			return nil, tostring(fn)
		end
		return setfenv(fn, env)
	end
	local ok, fn, err = pcall(Lumen.loadstring, src, env, name or "chunk")
	if not ok then
		return nil, tostring(fn)
	end
	return fn, err
end

local result = {}
local okLoad, fn = pcall(function()
	if native then
		return setfenv(luau.load(luau.compile(source, { optimizationLevel = 1 }), { debugName = "s", codegenEnabled = false }), env)
	end
	local f, err = Lumen.loadstring(source, env, "s")
	if not f then
		error("syntax error: " .. tostring(err), 0)
	end
	return f
end)
if not okLoad then
	result.status = "loaderror"
	result.err = sub(tostring(fn), 1, 300)
else
	local rets = table.pack(pcall(fn))
	if rets[1] then
		result.status = "ok"
		local parts = {}
		for i = 2, rets.n do
			local v = rets[i]
			parts[#parts + 1] = if type(v) == "table" or type(v) == "function" or type(v) == "userdata" then type(v) else tostring(v)
		end
		result.returns = concat(parts, ",")
	elseif rets[2] == STOP then
		result.status = "capped"
	else
		result.status = "error"
		result.err = sub(tostring(rets[2]), 1, 300)
	end
end
if log then
	fs.writeFile(process.env.LOG, concat(log, "\n"))
end
result.total = total
local list = {}
for k, v in counts do
	table.insert(list, k .. "=" .. v)
end
table.sort(list)
result.counts = concat(list, " ")
result.output = sub(concat(output, "\n"), 1, 2000)
for _, k in { "err", "output", "returns", "counts" } do
	if result[k] then
		result[k] = (string.gsub(result[k], "[^\32-\126\n]", "?"))
	end
end
print("RESULT " .. serde.encode("json", result))
