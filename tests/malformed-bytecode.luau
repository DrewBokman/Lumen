-- Malformed bytecode test: LumenVM must refuse bad Luau bytecode when it
-- loads, with `nil, message`, and never raise an error or fail halfway
-- through running. Checks:
--   real bytecode    Luau's compiler (levels 0, 1 and 2) and LumenLuau,
--                    on the test cases and on large scripts, still loads
--   truncated        every prefix of real bytecode
--   changed bytes    random bytes of real bytecode changed (seeded)
--   hand-made        bytecode built here, one problem each
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/malformed-bytecode

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local LumenVM = require("../dist/luau/LumenVM")
local LumenLuau = require("../dist/luau/LumenLuau")

local CASES = require("./cases")
local WORKLOADS = require("./workloads")

local failures = 0
local function fail(message)
	failures += 1
	print("FAIL  " .. message)
end

-- Loads bytecode the way a host would. Returns "loaded", "refused" or
-- "raised" (the one that must never happen), and the message.
local function tryLoad(bytecode)
	local ok, fn, message = pcall(LumenVM.load, bytecode)
	if not ok then
		return "raised", tostring(fn)
	elseif fn == nil then
		return "refused", message
	end
	return "loaded", fn
end

local function compileAll(source)
	local results = {}
	for level = 0, 2 do
		local ok, bytecode = pcall(luau.compile, source, { optimizationLevel = level })
		if ok then
			table.insert(results, { name = "Luau -O" .. level, bytecode = bytecode })
		end
	end
	local bytecode = LumenLuau.compile(source, "Case")
	if bytecode then
		table.insert(results, { name = "LumenLuau", bytecode = bytecode })
	end
	return results
end

--------------------------------------------------------------------------------
-- Real bytecode still loads
--------------------------------------------------------------------------------

local sources = {}
for i, source in CASES do
	table.insert(sources, { name = "case " .. i, source = source })
end
for _, workload in WORKLOADS do
	table.insert(sources, { name = workload[1], source = workload[2] })
end
table.insert(sources, { name = "Lumen.luau", source = fs.readFile("dist/lumen/Lumen.luau") })
table.insert(sources, { name = "LumenVM.luau", source = fs.readFile("dist/luau/LumenVM.luau") })

local realCount = 0
for _, item in sources do
	for _, compiled in compileAll(item.source) do
		realCount += 1
		local result, message = tryLoad(compiled.bytecode)
		if result ~= "loaded" then
			fail(`{item.name} ({compiled.name}): real bytecode {result}: {message}`)
		end
	end
end
print(`real bytecode   {realCount} loaded`)

--------------------------------------------------------------------------------
-- Truncated and changed bytecode never raises
--------------------------------------------------------------------------------

local samples = {}
for i = 1, #CASES, 8 do
	for _, compiled in compileAll(CASES[i]) do
		table.insert(samples, compiled.bytecode)
	end
end

local truncated, truncatedLoaded = 0, 0
for _, bytecode in samples do
	for length = 0, #bytecode - 1 do
		truncated += 1
		local result, message = tryLoad(string.sub(bytecode, 1, length))
		if result == "raised" then
			fail(`truncated to {length} of {#bytecode} bytes: raised {message}`)
		elseif result == "loaded" then
			truncatedLoaded += 1
		end
	end
end
print(`truncated       {truncated} tried, {truncated - truncatedLoaded} refused, {truncatedLoaded} loaded, none raised`)

-- A small seeded generator, so every run changes the same bytes.
local seed = 1234
local function randomInteger(low, high)
	seed = (seed * 1103515245 + 12345) % 2147483648
	return low + seed % (high - low + 1)
end
local changed, changedLoaded = 0, 0
for _, bytecode in samples do
	for _ = 1, 300 do
		local copy = buffer.fromstring(bytecode)
		for _ = 1, randomInteger(1, 3) do
			local at = randomInteger(0, #bytecode - 1)
			buffer.writeu8(copy, at, randomInteger(0, 255))
		end
		changed += 1
		local result, message = tryLoad(buffer.tostring(copy))
		if result == "raised" then
			fail(`changed bytes: raised {message}`)
		elseif result == "loaded" then
			changedLoaded += 1
		end
	end
end
print(`changed bytes   {changed} tried, {changed - changedLoaded} refused, {changedLoaded} loaded, none raised`)

--------------------------------------------------------------------------------
-- Hand-made bytecode
--------------------------------------------------------------------------------

-- Opcode numbers, from Luau's Bytecode.h.
local NOP, LOADNIL, LOADN, GETUPVAL, SETUPVAL, GETIMPORT = 0, 2, 4, 9, 10, 12
local NEWCLOSURE, CALL, RETURN, JUMP, JUMPBACK, JUMPIF = 19, 21, 22, 23, 24, 25
local GETGLOBAL, DUPCLOSURE, CAPTURE = 7, 64, 70
local CAPTURE_VAL, CAPTURE_REF, CAPTURE_UPVAL = 0, 1, 2

local function abc(op, a, b, c)
	return op + (a or 0) * 256 + (b or 0) * 65536 + (c or 0) * 16777216
end
local function ad(op, a, d)
	return op + a * 256 + (d % 65536) * 65536
end

-- Luau bytecode version 6 from a list of functions:
--   { maxStack, numParams, nups, code = { words }, k = { constants },
--     protos = { function ids } }
-- Constants are numbers, or { closure = id }. The last function is main
-- unless `main` says otherwise.
local function assemble(protos, main)
	local out = { string.char(6, 1), "\0" } -- version 6, types version 1, no strings
	local function varint(v)
		repeat
			local b = v % 128
			v = v // 128
			table.insert(out, string.char(if v > 0 then b + 128 else b))
		until v == 0
	end
	varint(#protos)
	for _, p in protos do
		table.insert(out, string.char(p.maxStack or 8, p.numParams or 0, p.nups or 0, if p.isVararg == false then 0 else 1, 0))
		varint(0) -- no type information
		varint(#p.code)
		for _, word in p.code do
			table.insert(out, string.pack("<I4", word))
		end
		local k = p.k or {}
		varint(#k)
		for _, constant in k do
			if type(constant) == "table" then
				table.insert(out, "\6")
				varint(constant.closure)
			else
				table.insert(out, "\2" .. string.pack("<d", constant))
			end
		end
		local children = p.protos or {}
		varint(#children)
		for _, id in children do
			varint(id)
		end
		varint(0) -- line defined
		varint(0) -- no name
		table.insert(out, "\0\0") -- no line or debug information
	end
	varint(main or #protos - 1)
	return table.concat(out)
end

local RETURN_NOTHING = abc(RETURN, 0, 1)

local refused = {
	{
		"a jump past the end",
		{ { code = { ad(JUMP, 0, 5), RETURN_NOTHING } } },
		"jump at instruction 0 goes outside",
	},
	{
		"a jump before the start",
		{ { code = { ad(JUMPBACK, 0, -3), RETURN_NOTHING } } },
		"jump at instruction 0 goes outside",
	},
	{
		"a jump into an instruction's extra word",
		{ { code = { ad(JUMP, 0, 1), abc(GETGLOBAL, 0), 0, RETURN_NOTHING } } },
		"jump at instruction 0 goes outside",
	},
	{
		"a conditional jump outside",
		{ { code = { abc(LOADNIL, 0), ad(JUMPIF, 0, 100), RETURN_NOTHING } } },
		"jump at instruction 1 goes outside",
	},
	{
		"an unknown opcode",
		{ { code = { 200, RETURN_NOTHING } } },
		"unsupported opcode 200",
	},
	{
		"an extra word cut off",
		{ { code = { RETURN_NOTHING, abc(GETGLOBAL, 0) } } },
		"last instruction is cut off",
	},
	{
		"no instructions",
		{ { code = {} } },
		"function has no instructions",
	},
	{
		"running off the end",
		{ { code = { abc(LOADNIL, 0) } } },
		"does not end with a return",
	},
	{
		"a closure of an unknown function",
		{ { code = { ad(NEWCLOSURE, 0, 3), RETURN_NOTHING } } },
		"refers to an unknown function",
	},
	{
		"a closure of a constant that is not a function",
		{ { code = { ad(DUPCLOSURE, 0, 0), RETURN_NOTHING }, k = { 5 } } },
		"refers to an unknown function",
	},
	{
		"a closure without its captures",
		{
			{ nups = 1, code = { abc(GETUPVAL, 0, 0), abc(RETURN, 0, 2) } },
			{ code = { ad(NEWCLOSURE, 0, 0), RETURN_NOTHING }, protos = { 0 } },
		},
		"is missing its captures",
	},
	{
		"a capture of a missing upvalue",
		{
			{ nups = 1, code = { abc(GETUPVAL, 0, 0), abc(RETURN, 0, 2) } },
			{ code = { ad(NEWCLOSURE, 0, 0), abc(CAPTURE, CAPTURE_UPVAL, 0), RETURN_NOTHING }, protos = { 0 } },
		},
		"has a bad capture",
	},
	{
		"a capture of a register past the frame",
		{
			{ nups = 1, code = { abc(GETUPVAL, 0, 0), abc(RETURN, 0, 2) } },
			{ maxStack = 2, code = { ad(NEWCLOSURE, 0, 0), abc(CAPTURE, CAPTURE_VAL, 9), RETURN_NOTHING }, protos = { 0 } },
		},
		"has a bad capture",
	},
	{
		"a capture of an unknown kind",
		{
			{ nups = 1, code = { abc(GETUPVAL, 0, 0), abc(RETURN, 0, 2) } },
			{ code = { ad(NEWCLOSURE, 0, 0), abc(CAPTURE, 7, 0), RETURN_NOTHING }, protos = { 0 } },
		},
		"has a bad capture",
	},
	{
		"a capture without a closure",
		{ { code = { abc(CAPTURE, CAPTURE_VAL, 0), RETURN_NOTHING } } },
		"belongs to no closure",
	},
	{
		"reading a missing upvalue",
		{ { code = { abc(GETUPVAL, 0, 0), RETURN_NOTHING } } },
		"uses upvalue 0 of 0",
	},
	{
		"writing a missing upvalue",
		{
			{ nups = 1, code = { abc(SETUPVAL, 0, 1), RETURN_NOTHING } },
			{ code = { ad(NEWCLOSURE, 0, 0), abc(CAPTURE, CAPTURE_VAL, 0), RETURN_NOTHING }, protos = { 0 } },
		},
		"uses upvalue 1 of 1",
	},
	{
		"a main function with upvalues",
		{ { nups = 1, code = { RETURN_NOTHING } } },
		"main function has upvalues",
	},
	{
		"a child function index out of range",
		{ { code = { RETURN_NOTHING }, protos = { 4 } } },
		"child function index out of range",
	},
	{
		"a main function index out of range",
		{ { code = { RETURN_NOTHING } } },
		"main function index out of range",
		3,
	},
}

local handMadeCount = 0
for _, test in refused do
	local name, protos, expected, main = test[1], test[2], test[3], test[4]
	handMadeCount += 1
	local result, message = tryLoad(assemble(protos, main))
	if result ~= "refused" then
		fail(`{name}: expected refused, got {result}`)
	elseif not string.find(message, expected, 1, true) then
		fail(`{name}: message "{message}" does not say "{expected}"`)
	end
end

-- The hand-made bytecode above is checked against working bytecode built
-- the same way, so that each one fails for the reason it names.
do
	handMadeCount += 1
	local fn = LumenVM.load(assemble({ { code = { ad(LOADN, 0, 7), abc(RETURN, 0, 2) } } }))
	if fn == nil or fn() ~= 7 then
		fail("hand-made bytecode that returns 7 does not")
	end
end

-- One function made by two closure instructions that capture differently:
-- one by value, one by reference. Luau's compiler never does this, but
-- hand-made bytecode can. Each closure must still read its upvalue, 42,
-- whichever runs first, and never the VM's own register tables.
for _, order in { { 1, 2 }, { 2, 1 } } do
	handMadeCount += 1
	local bytecode = assemble({
		-- 0: returns its upvalue
		{ nups = 1, code = { abc(GETUPVAL, 0, 0), abc(RETURN, 0, 2) } },
		-- 1: makes 0, capturing a local by value
		{ code = { ad(LOADN, 0, 42), ad(NEWCLOSURE, 1, 0), abc(CAPTURE, CAPTURE_VAL, 0), abc(RETURN, 1, 2) }, protos = { 0 } },
		-- 2: makes 0, capturing a local by reference
		{ code = { ad(LOADN, 0, 42), ad(NEWCLOSURE, 1, 0), abc(CAPTURE, CAPTURE_REF, 0), abc(RETURN, 1, 2) }, protos = { 0 } },
		-- 3 (main): returns both makers
		{ code = { ad(NEWCLOSURE, 0, 0), ad(NEWCLOSURE, 1, 1), abc(RETURN, 0, 3) }, protos = { 1, 2 } },
	})
	local result, main = tryLoad(bytecode)
	if result ~= "loaded" then
		fail(`two capture kinds: {result} {main}`)
	else
		local makers = { main() }
		for _, which in order do
			local label = `two capture kinds, {if which == 1 then "by value" else "by reference"} (order {order[1]}, {order[2]})`
			local ok, got = pcall(function()
				return makers[which]()()
			end)
			if not ok then
				fail(`{label}: raised {got}`)
			elseif got ~= 42 then
				fail(`{label}: got {typeof(got)} {tostring(got)}`)
			end
		end
	end
end
print(`hand-made       {handMadeCount} checked`)

if failures > 0 then
	print(`{failures} failed`)
	process.exit(1)
end
print("all passed")
