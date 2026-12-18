--!native
--!optimize 2
--[[
	LumenVM
	=======
	Runs real Luau bytecode: the output of Roblox's and Luau's own compiler
	(`luau-compile`, Lune's `luau.compile`, `luau_compile` in C), bytecode
	versions 3 to 14. It is written in Luau, so it works where `loadstring`
	is off.

	This is a different thing from Lumen's own bytecode (Lumen.toBytecode),
	which is a saved syntax tree and only Lumen reads.

	How it works
	------------
	Loading reads every function in the bytecode ("proto"). The first time a
	function is called, each of its instructions becomes a Luau closure with
	its operands built in: `ADD 3 1 2` becomes
	    function(s) s[8] = s[6] + s[7] return 12 end
	Running a function is then a loop that calls the closure for the current
	instruction, which returns where to go next. Nothing is decoded while
	the script runs.

	A call's registers live in one table, `s`. Its first slots hold the
	call's state, and register r is s[r + 5]:
	    s[1]  the function's closure record: its upvalues, then its environment
	    s[2]  the extra arguments of a vararg function (a packed table)
	    s[3]  "top": the last slot filled by a call or `...` with no fixed count
	    s[4]  open upvalue boxes of this call (index -> box), or false
	Upvalues that are never assigned after they are captured (most of them)
	are stored as plain values. The others are boxes, { table, index }:
	while the local is alive the box points into the frame, and when the
	local goes out of scope (CLOSEUPVALS) it gets its own one-slot table.

	Usage
	-----
	  local LumenVM = require(path.to.LumenVM)
	  local fn, err = LumenVM(bytecode, env?, chunkName?)  -- or LumenVM.load
	  if fn then fn() else warn(err) end

	Errors name the script's own lines, as they would natively:
	  [string "MyScript"]:3: attempt to index nil with 'x'
]]

local LumenVM = {}

-- Every global this module reads after it has loaded, read once here. A
-- module can share its environment with other code (in Lune, with the
-- script that required it), and a script that gets hold of the real
-- getfenv or setfenv could change that environment. These locals keep
-- LumenVM, its sandbox and its limits working whatever happens to it later.
-- (tests/isolation.luau checks that no function here reads a global.)
local type, typeof, error, pcall, xpcall, select, tostring, tonumber =
	type, typeof, error, pcall, xpcall, select, tostring, tonumber
local rawget, rawset, rawequal, rawlen, next, pairs, ipairs, assert =
	rawget, rawset, rawequal, rawlen, next, pairs, ipairs, assert
local setmetatable, getmetatable, gcinfo = setmetatable, getmetatable, gcinfo
local string, table, math, coroutine, os, debug, buffer, bit32, utf8 =
	string, table, math, coroutine, os, debug, buffer, bit32, utf8

local band, rshift = bit32.band, bit32.rshift
local pack, unpack, move, create, clone = table.pack, table.unpack, table.move, table.create, table.clone
local format, sub, find, match = string.format, string.sub, string.find, string.match
local info = debug.info
local readu8, readu32, readi32, readf32, readf64, readstring =
	buffer.readu8, buffer.readu32, buffer.readi32, buffer.readf32, buffer.readf64, buffer.readstring

local MIN_VERSION, MAX_VERSION = 3, 14
local R = 5 -- register r lives at s[r + R]

local makeVector = if vector and vector.create then vector.create elseif Vector3 then Vector3.new else nil

--------------------------------------------------------------------------------
-- 1. Reading bytecode
--------------------------------------------------------------------------------

-- Opcode numbers, in the order of Luau's Bytecode.h.
local OP_NAMES = {
	"NOP", "BREAK", "LOADNIL", "LOADB", "LOADN", "LOADK", "MOVE", "GETGLOBAL", "SETGLOBAL",
	"GETUPVAL", "SETUPVAL", "CLOSEUPVALS", "GETIMPORT", "GETTABLE", "SETTABLE", "GETTABLEKS",
	"SETTABLEKS", "GETTABLEN", "SETTABLEN", "NEWCLOSURE", "NAMECALL", "CALL", "RETURN", "JUMP",
	"JUMPBACK", "JUMPIF", "JUMPIFNOT", "JUMPIFEQ", "JUMPIFLE", "JUMPIFLT", "JUMPIFNOTEQ",
	"JUMPIFNOTLE", "JUMPIFNOTLT", "ADD", "SUB", "MUL", "DIV", "MOD", "POW", "ADDK", "SUBK",
	"MULK", "DIVK", "MODK", "POWK", "AND", "OR", "ANDK", "ORK", "CONCAT", "NOT", "MINUS",
	"LENGTH", "NEWTABLE", "DUPTABLE", "SETLIST", "FORNPREP", "FORNLOOP", "FORGLOOP",
	"FORGPREP_INEXT", "FASTCALL3", "FORGPREP_NEXT", "NATIVECALL", "GETVARARGS", "DUPCLOSURE",
	"PREPVARARGS", "LOADKX", "JUMPX", "FASTCALL", "COVERAGE", "CAPTURE", "SUBRK", "DIVRK",
	"FASTCALL1", "FASTCALL2", "FASTCALL2K", "FORGPREP", "JUMPXEQKNIL", "JUMPXEQKB",
	"JUMPXEQKN", "JUMPXEQKS", "IDIV", "IDIVK", "GETUDATAKS", "SETUDATAKS", "NAMECALLUDATA",
	"NEWCLASSMEMBER", "CALLFB", "CMPPROTO", "FASTPCALL",
}
local OP = {}
for i, name in OP_NAMES do
	OP[name] = i - 1
end

-- Instructions followed by an extra 32-bit word (AUX).
local HAS_AUX = {}
for _, name in {
	"GETGLOBAL", "SETGLOBAL", "GETIMPORT", "GETTABLEKS", "SETTABLEKS", "NAMECALL", "JUMPIFEQ",
	"JUMPIFLE", "JUMPIFLT", "JUMPIFNOTEQ", "JUMPIFNOTLE", "JUMPIFNOTLT", "NEWTABLE", "SETLIST",
	"FORGLOOP", "LOADKX", "FASTCALL2", "FASTCALL2K", "FASTCALL3", "JUMPXEQKNIL", "JUMPXEQKB",
	"JUMPXEQKN", "JUMPXEQKS", "GETUDATAKS", "SETUDATAKS", "NAMECALLUDATA", "NEWCLASSMEMBER",
	"CALLFB", "CMPPROTO",
} do
	HAS_AUX[OP[name]] = true
end

local CAPTURE_VAL, CAPTURE_REF, CAPTURE_UPVAL = 0, 1, 2

-- An empty table with room for `arrayCount` array items and `hashCount`
-- keyed ones, rounded up as Luau does. table.clone copies the capacity, so
-- clones of it fill up without regrowing, and list their keys in the same
-- order as native Luau's tables of that size.
local function sizedTable(arrayCount, hashCount)
	local t = create(arrayCount)
	for i = 1, arrayCount do
		t[i] = true
	end
	if hashCount > 0 then
		local size = 1
		while size < hashCount do
			size *= 2
		end
		for i = 1, size do
			t[i + 0.5] = true -- never an array index
		end
	end
	table.clear(t)
	return t
end

-- The name error messages use for a chunk, built the way Luau builds it.
local function chunkId(name: string): string
	local first = sub(name, 1, 1)
	if first == "=" or first == "@" then
		return sub(name, 2)
	end
	local line = match(name, "^[^\r\n]*")
	if #line > 241 then
		line = sub(line, 1, 241)
	end
	return '[string "' .. line .. (if #line < #name then '..."]' else '"]')
end

-- Reads a bytecode string into its list of protos and the main one.
-- Damaged bytecode raises an error, which LumenVM.load reports.
-- What verify checks about each opcode: nil for most; "D" for a jump in
-- the D operand, counted from the next word; "E" for JUMPX's; "C" for
-- LOADB's; "U" for an upvalue in B; "F" for a closure; "K" for a capture;
-- false for opcodes LumenVM refuses.
local CHECKS = {}
for _, name in {
	"JUMP", "JUMPBACK", "JUMPIF", "JUMPIFNOT", "JUMPIFEQ", "JUMPIFLE", "JUMPIFLT", "JUMPIFNOTEQ",
	"JUMPIFNOTLE", "JUMPIFNOTLT", "FORNPREP", "FORNLOOP", "FORGLOOP", "FORGPREP_INEXT",
	"FORGPREP_NEXT", "FORGPREP", "JUMPXEQKNIL", "JUMPXEQKB", "JUMPXEQKN", "JUMPXEQKS", "CMPPROTO",
} do
	CHECKS[OP[name]] = "D"
end
CHECKS[OP.JUMPX], CHECKS[OP.LOADB] = "E", "C"
CHECKS[OP.GETUPVAL], CHECKS[OP.SETUPVAL] = "U", "U"
CHECKS[OP.NEWCLOSURE], CHECKS[OP.DUPCLOSURE], CHECKS[OP.CAPTURE] = "F", "F", "K"
CHECKS[OP.NATIVECALL], CHECKS[OP.NEWCLASSMEMBER] = false, false
for op = #OP_NAMES, 255 do
	CHECKS[op] = false
end

-- The function a NEWCLOSURE or DUPCLOSURE instruction makes, or nil.
local function closureChild(p, op, insn, protoSet)
	local d = rshift(insn, 16)
	local child = if op == OP.NEWCLOSURE then p.protos[d + 1] else p.k[d + 1]
	return if protoSet[child] then child else nil
end

--[[
	Checks every instruction of `p` when the bytecode loads, so that bytecode
	from anywhere (Luau's compiler, a file, a client) loads or is refused as a
	whole, and never fails halfway through running. Bytecode can still do
	anything a script can; this makes sure it cannot do more: every jump lands
	on an instruction, every closure names a function with its captures after
	it, and every upvalue exists.
]]
local function verify(p, protoSet, sites)
	local code, n, nups, maxStack = p.code, #p.code, p.nups, p.maxStack
	if n == 0 then
		error("function has no instructions", 0)
	end
	local starts, captures = create(n, false), {}
	local jumps, jumpCount = {}, 0 -- instruction index, target, ...
	local last = 1
	local i = 1
	while i <= n do
		starts[i] = true
		last = i
		local insn = code[i]
		local op = band(insn, 255)
		local check = CHECKS[op]
		if check ~= nil then
			local target = nil
			if check == "D" then
				local d = rshift(insn, 16)
				target = i + 1 + (if d >= 0x8000 then d - 0x10000 else d)
			elseif check == "F" then
				local child = closureChild(p, op, insn, protoSet)
				if child == nil then
					error(format("closure at instruction %d refers to an unknown function", i - 1), 0)
				end
				for ui = 1, child.nups do
					local capture = code[i + ui]
					if capture == nil or band(capture, 255) ~= OP.CAPTURE then
						error(format("closure at instruction %d is missing its captures", i - 1), 0)
					end
					local kind, index = band(rshift(capture, 8), 255), band(rshift(capture, 16), 255)
					if kind > CAPTURE_UPVAL or (kind == CAPTURE_UPVAL and index >= nups) or (kind ~= CAPTURE_UPVAL and index >= maxStack) then
						error(format("closure at instruction %d has a bad capture", i - 1), 0)
					end
					captures[i + ui] = true
				end
				if child.nups > 0 then
					local count = #sites
					sites[count + 1], sites[count + 2], sites[count + 3] = p, i, child
				end
			elseif check == "U" then
				local index = band(rshift(insn, 16), 255)
				if index >= nups then
					error(format("instruction %d uses upvalue %d of %d", i - 1, index, nups), 0)
				end
			elseif check == "C" then
				target = i + 1 + rshift(insn, 24)
			elseif check == "E" then
				local e = rshift(insn, 8)
				target = i + 1 + (if e >= 0x800000 then e - 0x1000000 else e)
			elseif check == "K" then
				if not captures[i] then
					error(format("capture at instruction %d belongs to no closure", i - 1), 0)
				end
			else
				error(format("unsupported opcode %d", op), 0)
			end
			if target then
				jumps[jumpCount + 1], jumps[jumpCount + 2] = i, target
				jumpCount += 2
			end
		end
		i += if HAS_AUX[op] then 2 else 1
	end
	if i ~= n + 1 then
		error("last instruction is cut off", 0)
	end
	for j = 1, jumpCount, 2 do
		if starts[jumps[j + 1]] ~= true then
			error(format("jump at instruction %d goes outside its function", jumps[j] - 1), 0)
		end
	end
	local lastOp = band(code[last], 255)
	if lastOp ~= OP.RETURN and lastOp ~= OP.JUMP and lastOp ~= OP.JUMPBACK and lastOp ~= OP.JUMPX then
		error("function does not end with a return or a jump", 0)
	end
end

--[[
	Which upvalues of each function are boxes ({ registers, index }, shared
	with the function that made them) rather than plain values: those any
	closure instruction captures by reference, or passes on from one of its
	own boxes. Decided for the whole bytecode before anything runs, and the
	closure instructions box plain values where the child expects a box. So
	a function made by two closure instructions that capture differently
	(which only hand-made bytecode does) still gets boxes where it reads
	boxes. `sites` lists each closure instruction: its function, its index
	and the function it makes.
]]
local function markBoxes(sites)
	local changed = true
	while changed do
		changed = false
		for j = 1, #sites, 3 do
			local p, i, child = sites[j], sites[j + 1], sites[j + 2]
			local code, upMutable, childMutable = p.code, p.upMutable, child.upMutable
			for ui = 1, child.nups do
				local capture = code[i + ui]
				local kind = band(rshift(capture, 8), 255)
				if not childMutable[ui] and (kind == CAPTURE_REF or (kind == CAPTURE_UPVAL and upMutable[band(rshift(capture, 16), 255) + 1])) then
					childMutable[ui] = true
					changed = true
				end
			end
		end
	end
end

-- See "Classes" below.
local CLASS_RUNTIME_KEY = "\0Lumen class runtime"
local CLASS_CELL_PREFIX = "\0Lumen class cell "
local CLASS_RUNTIME

-- `tick` and `done` come from a limiter (see newFunction and buildRegions),
-- or are nil.
local function readBytecode(data: string, chunk: string, tick, done)
	local buf = buffer.fromstring(data)
	local size = buffer.len(buf)
	local pos = 0

	local function u8()
		local v = readu8(buf, pos)
		pos += 1
		return v
	end
	local function varint()
		local result, scale = 0, 1
		while true do
			local b = readu8(buf, pos)
			pos += 1
			result += band(b, 127) * scale
			if b < 128 then
				return result
			end
			scale *= 128
		end
	end
	-- A count of things still to read, each at least `width` bytes: more
	-- than are left means the bytecode is cut off (and must not make a
	-- huge table or loop for ever).
	local function count(width: number?)
		local v = varint()
		if v * (width or 1) > size - pos then
			error("truncated bytecode", 0)
		end
		return v
	end

	if size == 0 then
		error("empty bytecode", 0)
	end
	local version = u8()
	if version == 0 then
		-- The compiler's error message: the source did not compile.
		return nil, chunk .. readstring(buf, 1, size - 1)
	end
	if version < MIN_VERSION or version > MAX_VERSION then
		error(format("bytecode version mismatch (expected [%d..%d], got %d)", MIN_VERSION, MAX_VERSION, version), 0)
	end
	local typesVersion = 0
	if version >= 4 then
		typesVersion = u8()
		if typesVersion < 1 or typesVersion > 3 then
			error(format("bytecode type version mismatch (expected [1..3], got %d)", typesVersion), 0)
		end
	end

	local strings = create(0)
	for i = 1, count() do
		local length = count()
		strings[i] = readstring(buf, pos, length)
		pos += length
	end
	local function str()
		local id = varint()
		if id == 0 then
			return nil
		end
		local s = strings[id]
		if s == nil then
			error("string index out of range", 0)
		end
		return s
	end

	if typesVersion == 3 then -- userdata type names
		local index = u8()
		while index ~= 0 do
			str()
			index = u8()
		end
	end

	local protos, protoSet = {}, {}
	local protoCount = count()
	for id = 1, protoCount do
		local protoSize = if version >= 12 then varint() else 0
		local protoStart = pos
		local p = {
			chunk = chunk,
			tick = tick,
			done = done,
			maxStack = u8(),
			numParams = u8(),
			nups = u8(),
			isVararg = u8() ~= 0,
			upMutable = {}, -- upvalue index -> true when it is a box (see markBoxes)
		}
		if version >= 4 then
			u8() -- flags
			if typesVersion >= 1 then
				pos += count() -- type information
			end
		end

		local codeSize = count(4)
		local code = create(codeSize)
		for i = 1, codeSize do
			code[i] = readu32(buf, pos)
			pos += 4
		end
		p.code = code

		local kCount = count()
		local k = create(kCount)
		p.k = k
		for i = 1, kCount do
			local tag = u8()
			if tag == 0 then -- nil
			elseif tag == 1 then
				k[i] = u8() ~= 0
			elseif tag == 2 then
				k[i] = readf64(buf, pos)
				pos += 8
			elseif tag == 3 then
				local value = str()
				if string.byte(value, 1) == 0 then -- what LumenLuau compiles class syntax to
					if value == CLASS_RUNTIME_KEY then
						value = CLASS_RUNTIME
					elseif string.sub(value, 1, #CLASS_CELL_PREFIX) == CLASS_CELL_PREFIX then
						value = {}
					end
				end
				k[i] = value
			elseif tag == 4 then -- import: resolved by GETIMPORT at run time
				pos += 4
			elseif tag == 5 or tag == 8 then -- table template (8: with constant values)
				local keyCount = count()
				local template = sizedTable(0, keyCount)
				local pending = {}
				for _ = 1, keyCount do
					local key = k[varint() + 1]
					local value = 0
					if tag == 8 then
						local ki = readi32(buf, pos)
						pos += 4
						if ki >= 0 then
							value = k[ki + 1]
							if value == nil then
								value = 0
								pending[#pending + 1] = key
							end
						end
					end
					if key == nil then
						error("table template key is nil", 0)
					end
					template[key] = value
				end
				for _, key in pending do
					template[key] = nil
				end
				k[i] = template
			elseif tag == 6 then -- closure
				local fid = varint() + 1
				local child = protos[fid]
				if child == nil then
					error("closure constant refers to an unknown function", 0)
				end
				k[i] = child
			elseif tag == 7 then -- vector (float)
				local x, y, z = readf32(buf, pos), readf32(buf, pos + 4), readf32(buf, pos + 8)
				pos += 16
				k[i] = if makeVector then makeVector(x, y, z) else nil
			elseif tag == 11 then -- vector (double)
				local x, y, z = readf64(buf, pos), readf64(buf, pos + 8), readf64(buf, pos + 16)
				pos += 32
				k[i] = if makeVector then makeVector(x, y, z) else nil
			else
				error(format("unsupported constant type %d", tag), 0)
			end
		end

		local childCount = count()
		local children = create(childCount)
		for i = 1, childCount do
			local child = protos[varint() + 1]
			if child == nil then
				error("child function index out of range", 0)
			end
			children[i] = child
		end
		p.protos = children

		p.lineDefined = varint()
		p.name = str()

		if u8() ~= 0 then -- line information
			local gapLog2 = u8()
			local deltas = create(codeSize)
			local last = 0
			for i = 1, codeSize do
				last = (last + u8()) % 256
				deltas[i] = last
			end
			local intervals = rshift(codeSize - 1, gapLog2) + 1
			local absolute = create(intervals)
			local line = 0
			for i = 1, intervals do
				line += readi32(buf, pos)
				pos += 4
				absolute[i] = line
			end
			local lines = create(codeSize)
			for i = 1, codeSize do
				lines[i] = absolute[rshift(i - 1, gapLog2) + 1] + deltas[i]
			end
			p.lines = lines
		end

		if version >= 12 then
			pos = protoStart + protoSize -- skip debug info, feedback and cost
		else
			if u8() ~= 0 then -- debug information: local and upvalue names
				for _ = 1, count() do
					str()
					varint()
					varint()
					u8()
				end
				for _ = 1, count() do
					str()
				end
			end
			if version >= 11 then
				for _ = 1, count() do
					u8()
					varint()
				end
			end
		end
		protos[id] = p
		protoSet[p] = true
	end

	local main = protos[varint() + 1]
	if main == nil then
		error("main function index out of range", 0)
	end
	if pos > size then
		error("truncated bytecode", 0)
	end

	if main.nups ~= 0 then
		error("main function has upvalues", 0)
	end
	local sites = {}
	for _, p in protos do
		verify(p, protoSet, sites)
	end
	markBoxes(sites)
	return main
end

--------------------------------------------------------------------------------
-- 2. Runtime errors and script functions
--------------------------------------------------------------------------------
--[[
	Every instruction closure is recorded in SITES with its "chunk:line".
	That costs nothing while the script runs. A script function entered from
	outside the script (by the host, pcall, an event, ...) runs under xpcall;
	if an error happens, the handler walks up the still intact stack to the
	innermost instruction closure and swaps this module's "LumenVM:123:"
	prefix for the script's own "chunk:line:". Calls from script to script
	run directly (CALLEE below), so they cost one Luau call.
]]
local SITES = setmetatable({}, { __mode = "k" })
local MODULE_SOURCE = info(1, "s")
local CALLEE = nil -- the function a CALL instruction is about to call

local lastErrorLine = nil -- script line of the most recent error
local SITE_LINES, siteLineCount = {}, 0 -- site -> its line number, parsed once

local function siteLine(site)
	local line = SITE_LINES[site]
	if line == nil then
		line = tonumber(match(site, ":(%d+)$")) or -1
		if siteLineCount >= 50000 then
			table.clear(SITE_LINES)
			siteLineCount = 0
		end
		SITE_LINES[site] = line
		siteLineCount += 1
	end
	return line
end

-- thread -> its frames when an error ended it (see noteFatalError).
local DEAD_FRAMES = setmetatable({}, { __mode = "k" })
local noteFatalError -- set with the stand-ins below

local function locateError(message)
	CALLEE = nil
	noteFatalError()
	if type(message) ~= "string" or sub(message, 1, #MODULE_SOURCE + 1) ~= MODULE_SOURCE .. ":" then
		return message
	end
	local level = 2
	while true do
		local fn = info(level, "f")
		if fn == nil then
			return message
		end
		local site = SITES[fn]
		if site then
			local _, prefixEnd = find(message, "^:%d+: ", #MODULE_SOURCE + 1)
			if not prefixEnd then
				return message
			end
			lastErrorLine = siteLine(site)
			return site .. ": " .. sub(message, prefixEnd + 1)
		end
		level += 1
	end
end

local function finish(ok, ...)
	if ok then
		return ...
	end
	error((...), 0)
end

local ENV_SENTINEL, INFO_SENTINEL = {}, {}
local translate, buildRegions -- section 3
local adoptEnv -- adoptEnvironment, from the sandbox code below

-- Makes the Luau function for one closure of proto `p`. `cl` holds its
-- upvalues, then its environment.
local function newFunction(p, cl)
	local ops = p.ops or translate(p)
	local frame = p.frame -- an empty frame with room for every register: growing one costs more than copying it
	-- How a call from outside the script finishes: with a limiter, a stop the
	-- script caught is raised again on the way out.
	local done = p.done or finish
	local numParams, isVararg = p.numParams, p.isVararg
	local envIndex = p.nups + 1
	local entry
	entry = function(...)
		-- Called by a CALL instruction or from inside an instruction: run
		-- directly. Called from anywhere else: run under xpcall, so that
		-- errors name script lines.
		if CALLEE == entry or SITES[info(2, "f")] then
			CALLEE = nil
			local s = clone(frame)
			s[1] = cl
			if numParams == 1 then
				s[5] = ...
			elseif numParams == 2 then
				s[5], s[6] = ...
			elseif numParams == 3 then
				s[5], s[6], s[7] = ...
			elseif numParams > 3 then
				move({ ... }, 1, numParams, R, s)
			end
			if isVararg then
				s[2] = pack(select(numParams + 1, ...))
			end
			local pc = 1
			repeat
				pc = ops[pc](s)
			until pc < 0
			pc = -pc
			local last = s[3]
			if pc == last then
				return s[pc]
			end
			return unpack(s, pc, last)
		end
		if (...) == INFO_SENTINEL then -- debug.info / debug.traceback asking about this function
			return p.name or "", if p.lineDefined > 0 then p.lineDefined else 1, numParams, isVararg, p.chunk
		end
		if (...) == ENV_SENTINEL then -- getfenv / setfenv on this function
			local _, newEnv = ...
			if newEnv ~= nil then
				-- As Lumen does: an environment holding the built-ins gets the stand-ins.
				cl[envIndex] = adoptEnv(newEnv)
			end
			return cl[envIndex]
		end
		CALLEE = entry
		return done(xpcall(entry, locateError, ...))
	end
	return entry
end

local ENTRY_LINE = info(newFunction({ ops = {}, frame = {}, numParams = 0, isVararg = false, nups = 0 }, {}), "l")

-- What a function on the stack is, cached per function so that walking the
-- stack costs one debug.info call a frame: KIND_ENTRY for a script function,
-- KIND_FINISH for `finish`, KIND_OTHER for this module's other functions,
-- or the source of any other function.
local KIND_OTHER, KIND_ENTRY, KIND_FINISH = 0, 1, 2
local FRAME_KINDS = setmetatable({}, { __mode = "k" })

local function frameKind(fn)
	local kind = FRAME_KINDS[fn]
	if kind == nil then
		local source, defined = info(fn, "sl")
		if source ~= MODULE_SOURCE then
			kind = source
		elseif defined == ENTRY_LINE then
			kind = KIND_ENTRY
		elseif fn == finish then
			kind = KIND_FINISH
		else
			kind = KIND_OTHER
		end
		FRAME_KINDS[fn] = kind
	end
	return kind
end

local function isScriptFunction(fn)
	return type(fn) == "function" and frameKind(fn) == KIND_ENTRY
end

--[[
	The stack as scripts see it
	---------------------------
	A script function call is its entry function on the Luau stack, with
	this module's closures above it (the innermost one with a line tells
	where it is). One called from outside the script shows as
	entry -> xpcall -> entry: one call. Every other function is one frame.
]]

-- Lists the frames above the stand-in that called this, innermost first, up
-- to `limit` of them, or from stack level `start` if given, or the frames of
-- `thread` (another coroutine) from its innermost one. A script function call
-- is one frame, { fn, line }; every other function is
-- { host = true, fn, source, line, name }.
local function collectFrames(limit, thread, start)
	local frames, count = {}, 0
	local pendingLine = nil -- line of the innermost script closure since the last frame
	local unwound = false -- passed `finish`: the failing frames are gone
	local i = if thread then 0 else start or 3 -- 1 is this function and 2 the stand-in that called it
	while count < limit do
		-- (Not a helper function: Luau may inline it, which would shift the levels.)
		local fn = if thread then info(thread, i, "f") else info(i, "f")
		if fn == nil then
			break
		end
		local kind = frameKind(fn)
		if kind == KIND_OTHER then
			if pendingLine == nil then
				local site = SITES[fn]
				if site then
					pendingLine = siteLine(site)
				end
			end
		elseif kind == KIND_ENTRY then
			count += 1
			frames[count] = { fn = fn, line = pendingLine or (unwound and lastErrorLine) or -1 }
			pendingLine, unwound = nil, false
			local caller = if thread then info(thread, i + 1, "f") else info(i + 1, "f")
			if caller == xpcall and (if thread then info(thread, i + 2, "f") else info(i + 2, "f")) == fn then
				i += 2 -- called from outside the script: the same call
			end
		elseif kind == KIND_FINISH then
			unwound = true
		else
			local line, name
			if thread then
				line, name = info(thread, i, "ln")
			else
				line, name = info(i, "ln")
			end
			count += 1
			frames[count] = { host = true, fn = fn, source = kind, line = line, name = name }
		end
		i += 1
	end
	return frames, count
end

-- Finds the frame `level` frames above the stand-in that called this,
-- counting as collectFrames does, without building a list. Returns its
-- function, its source if it is not a script function (nil if it is), its
-- line, and its stack index as seen from that stand-in; nothing past the
-- end of the stack.
local function findFrame(level)
	local count = 0
	local pendingLine = nil
	local unwound = false
	local i = 3 -- 1 is this function and 2 the stand-in that called it
	while true do
		local fn = info(i, "f")
		if fn == nil then
			return nil
		end
		local kind = frameKind(fn)
		if kind == KIND_OTHER then
			if pendingLine == nil then
				local site = SITES[fn]
				if site then
					pendingLine = siteLine(site)
				end
			end
		elseif kind == KIND_ENTRY then
			count += 1
			if count == level then
				return fn, nil, pendingLine or (unwound and lastErrorLine) or -1, i - 1
			end
			pendingLine, unwound = nil, false
			if info(i + 1, "f") == xpcall and info(i + 2, "f") == fn then
				i += 2
			end
		elseif kind == KIND_FINISH then
			unwound = true
		else
			count += 1
			if count == level then
				return fn, kind, info(i, "l"), i - 1
			end
		end
		i += 1
	end
end

-- The function at stack level `level` (1 = the caller of the stand-in that
-- calls this) and whether it is a script function, or nil past the end of
-- the stack.
local function frameAtLevel(level)
	local fn, source = findFrame(level) -- this function and the stand-in are not counted: neither is a script or host frame
	return fn, fn ~= nil and source == nil
end


-- What a script function says about itself (name, defined line, parameter
-- count, vararg, chunk name), asked once per function.
local SCRIPT_INFO = setmetatable({}, { __mode = "k" })

local function scriptInfo(fn)
	local known = SCRIPT_INFO[fn]
	if known == nil then
		known = { fn(INFO_SENTINEL) }
		SCRIPT_INFO[fn] = known
	end
	return known[1], known[2], known[3], known[4], known[5]
end

-- The frames of `thread`, another coroutine, as collectFrames lists them.
-- For a thread an error ended, the third result holds the frames' functions,
-- which may have been collected since.
local function threadFrames(thread, limit)
	local dead = DEAD_FRAMES[thread]
	if dead and coroutine.status(thread) == "dead" then
		return dead, #dead, dead.fns
	end
	return collectFrames(limit, thread)
end

-- "source:line" of a frame, or nil for a built-in function. `source` is nil
-- for a script function.
local function positionOf(fn, source, line)
	if source == nil then
		local _, _, _, _, chunkName = scriptInfo(fn)
		return if line > 0 then chunkName .. ":" .. line else chunkName
	elseif source == "[C]" then
		return nil
	end
	return source .. ":" .. line
end

-- "source:line" of a frame from collectFrames, or nil for a built-in
-- function, and the frame's name.
local function framePosition(frame)
	if frame.host then
		return positionOf(nil, frame.source, frame.line), frame.name
	end
	local name, chunkName = frame.name, frame.chunkName
	if chunkName == nil then
		local _
		name, _, _, _, chunkName = scriptInfo(frame.fn)
	end
	local line = frame.line
	return if line > 0 then chunkName .. ":" .. line else chunkName, name
end

local function wholeLevel(level)
	level = tonumber(level)
	if level == nil or level ~= level then
		return nil
	end
	return level - level % 1 -- 1.5 means 1, as in Luau
end

--[[
	getfenv, setfenv and error look at stack levels, and would see this
	module's closures. Scripts get stand-ins that count a script function
	call as one level, as native Luau does, and that never reach host
	environments unless the script's environment holds the real ones.
]]

local function levelOf(target, name)
	local level = if target == nil then 1 else tonumber(target)
	if level == nil or level < 0 or level ~= level then
		error(format("invalid argument #1 to '%s' (invalid level)", name), 3)
	end
	return level - level % 1
end

local STANDIN_BUILTINS = setmetatable({}, { __mode = "k" }) -- stand-in -> the built-in it replaces

-- The function the real getfenv/setfenv may be given in place of `fn`, or
-- nil. This module's own functions never go to them: getfenv marks the
-- environment it returns as unsafe, which would turn off Luau's fast
-- built-ins for the whole module, and setfenv could replace it. A stand-in
-- answers as the built-in it replaces.
local function hostFunction(fn)
	if type(frameKind(fn)) == "number" then
		return STANDIN_BUILTINS[fn]
	end
	return fn
end

local function getfenvStandIn(native)
	return function(target)
		if type(target) == "function" then
			if isScriptFunction(target) then
				return target(ENV_SENTINEL)
			end
			target = hostFunction(target)
			if target and native then
				return native(target)
			end
			error("getfenv: cannot get the environment of a function outside the script", 2)
		end
		local level = levelOf(target, "getfenv")
		if level == 0 then
			if native then
				return native(0)
			end
			level = 1
		end
		local fn, isScript = frameAtLevel(level)
		if fn == nil then
			error("invalid argument #1 to 'getfenv' (invalid level)", 2)
		elseif isScript then
			return fn(ENV_SENTINEL)
		elseif native then
			return native(fn)
		end
		error("getfenv: cannot get the environment of a function outside the script", 2)
	end
end

local function setfenvStandIn(native)
	return function(target, env)
		if type(env) ~= "table" then
			error("invalid argument #2 to 'setfenv' (table expected, got " .. typeof(env) .. ")", 2)
		end
		if type(target) == "function" then
			if isScriptFunction(target) then
				target(ENV_SENTINEL, env)
				return target
			end
			local host = hostFunction(target)
			if host and native then
				native(host, env)
				return target
			end
			error("setfenv: cannot change the environment of a function outside the script", 2)
		end
		local level = levelOf(target, "setfenv")
		if level == 0 then
			if native then
				return native(0, env)
			end
			error("setfenv: level 0 (the thread's environment) is outside the script", 2)
		end
		local fn, isScript = frameAtLevel(level)
		if fn == nil then
			error("invalid argument #1 to 'setfenv' (invalid level)", 2)
		elseif isScript then
			fn(ENV_SENTINEL, env)
			return fn
		elseif native then
			return native(fn, env)
		end
		error("setfenv: cannot change the environment of a function outside the script", 2)
	end
end

local function errorStandIn(native)
	return function(message, level)
		level = if level == nil then 1 else wholeLevel(level)
		local kind = type(message)
		if level and level > 0 and (kind == "string" or kind == "number") then
			local fn, source, line = findFrame(level)
			local position = fn and positionOf(fn, source, line)
			if position then
				message = position .. ": " .. message
			elseif kind == "number" then
				message = "" .. message -- Luau joins it to an empty position, which makes it a string
			end
			-- The script line that raised the error, for tracebacks taken
			-- while it unwinds.
			if level ~= 1 then
				fn, source, line = findFrame(1)
			end
			if fn and source == nil then
				lastErrorLine = line
			end
		end
		native(message, 0)
	end
end

local STANDIN_NAMES = setmetatable({}, { __mode = "k" }) -- stand-in -> name of the built-in it replaces

local function tracebackStandIn(native)
	return function(message, level, ...)
		-- debug.traceback(thread, message, level) describes that thread. The
		-- current one is the same as leaving it out; another one counts from
		-- its innermost frame, level 0, as native Luau does.
		local thread, arg = nil, 1
		if type(message) == "thread" then
			if message ~= coroutine.running() then
				thread = message
			end
			message, level, arg = level, ..., 2
		end
		if type(message) == "number" then
			message = tostring(message)
		elseif message ~= nil and type(message) ~= "string" then
			error(format("invalid argument #%d to 'traceback' (string expected, got %s)", arg, typeof(message)), 2)
		end
		level = if level == nil then (if thread then 0 else 1) else wholeLevel(level)
		if level == nil or level < 0 then
			error(format("invalid argument #%d to 'traceback' (number expected)", arg + 1), 2)
		end
		local frames, count
		if thread then
			frames, count = threadFrames(thread, math.huge)
			level += 1 -- frames[1] is the thread's level 0
		else
			frames, count = collectFrames(math.huge)
		end
		local lines, n = {}, 0
		if message then
			n = 1
			lines[1] = message
		end
		for i = math.max(level, 1), count do
			local frame = frames[i]
			local position, name = framePosition(frame)
			if position then
				n += 1
				lines[n] = if name ~= "" and name ~= nil then position .. " function " .. name else position
			end
		end
		lines[n + 1] = ""
		return table.concat(lines, "\n")
	end
end

local function infoStandIn(native)
	local self
	local function pick(option, source, line, name, fn)
		if option == "s" then
			return source
		elseif option == "l" then
			return line
		elseif option == "n" then
			return name
		elseif option == "f" then
			return fn
		end
		error("invalid argument #2 to 'info' (invalid option)", 4)
	end

	local function describe(options, source, line, name, arity, isVararg, fn)
		-- One to three options other than "a", without building a table.
		local count = #options
		if count <= 3 and not find(options, "a", 1, true) then
			local o1, o2, o3 = string.byte(options, 1, 3)
			if o1 == o2 or o1 == o3 or (o2 ~= nil and o2 == o3) then
				error("invalid argument #2 to 'info' (duplicate option)", 3)
			elseif count == 1 then
				return pick(options, source, line, name, fn)
			elseif count == 2 then
				return pick(string.char(o1), source, line, name, fn), pick(string.char(o2), source, line, name, fn)
			elseif count == 3 then
				return pick(string.char(o1), source, line, name, fn), pick(string.char(o2), source, line, name, fn), pick(string.char(o3), source, line, name, fn)
			end
		end
		local results, n = {}, 0
		for i = 1, #options do
			local option = sub(options, i, i)
			if find(options, option, i + 1, true) then
				error("invalid argument #2 to 'info' (duplicate option)", 3)
			end
			n += 1
			if option == "s" then
				results[n] = source
			elseif option == "l" then
				results[n] = line
			elseif option == "n" then
				results[n] = name
			elseif option == "f" then
				results[n] = fn
			elseif option == "a" then
				results[n] = arity
				n += 1
				results[n] = isVararg
			else
				error("invalid argument #2 to 'info' (invalid option)", 3)
			end
		end
		return unpack(results, 1, n)
	end

	self = function(target, options, ...)
		-- debug.info(thread, level, options): a level of that thread. The
		-- running thread is the same as leaving it out; another one counts
		-- from its innermost frame, level 0, as native Luau does.
		local thread = nil
		if type(target) == "thread" then
			if target ~= coroutine.running() then
				thread = target
			end
			target, options = options, ...
			if type(target) ~= "number" then
				error("invalid argument #2 to 'info' (function or level expected)", 2)
			elseif type(options) ~= "string" then
				error("missing argument #3 to 'info' (string expected)", 2)
			elseif target < 0 then
				error("invalid argument #2 to 'info' (level can't be negative)", 2)
			end
		elseif type(options) ~= "string" then
			if type(target) ~= "function" and type(target) ~= "number" then
				error("invalid argument #1 to 'info' (function or level expected)", 2)
			end
			if type(target) == "number" and target < 0 then
				error("invalid argument #1 to 'info' (level can't be negative)", 2)
			end
			error("missing argument #2 to 'info' (string expected)", 2)
		end
		if type(target) == "function" then
			if isScriptFunction(target) then
				local name, line, arity, isVararg, source = scriptInfo(target)
				return describe(options, source, line, name, arity, isVararg, target)
			end
			local standInFor = STANDIN_NAMES[target]
			if standInFor then
				return describe(options, "[C]", -1, standInFor, 0, true, target)
			end
			return native(target, options)
		elseif type(target) ~= "number" then
			error("invalid argument #1 to 'info' (function or level expected)", 2)
		elseif target < 0 then
			error("invalid argument #1 to 'info' (level can't be negative)", 2)
		end
		local level = wholeLevel(target)
		local fn, source, line, index
		if level == nil then
			return
		elseif thread then
			local frames, _, fns = threadFrames(thread, level + 1)
			local frame = frames[level + 1]
			if frame == nil then
				return
			end
			fn = frame.fn or (fns and fns[level + 1])
			local name, arity, isVararg = frame.name, frame.arity, frame.isVararg
			if frame.host then
				if arity == nil and fn and find(options, "a", 1, true) then
					arity, isVararg = info(fn, "a")
				end
				return describe(options, frame.source, frame.line, name, arity, isVararg, fn)
			end
			local chunkName = frame.chunkName
			if chunkName == nil then
				name, _, arity, isVararg, chunkName = scriptInfo(fn)
			end
			return describe(options, chunkName, frame.line, name, arity, isVararg, fn)
		elseif level == 0 then
			return describe(options, "[C]", -1, "info", 0, true, self)
		else
			fn, source, line, index = findFrame(level)
		end
		if fn == nil then
			return
		elseif options == "l" then
			return line
		elseif options == "f" then
			return fn
		elseif source then
			-- Only what was asked for: the name and arity cost a call each.
			local name = if find(options, "n", 1, true) then info(index, "n") else nil
			local arity, isVararg
			if find(options, "a", 1, true) then
				arity, isVararg = info(fn, "a")
			end
			return describe(options, source, line, name, arity, isVararg, fn)
		end
		local name, _, arity, isVararg, chunkName = scriptInfo(fn)
		return describe(options, chunkName, line, name, arity, isVararg, fn)
	end
	return self
end

local STANDIN_MAKERS = {
	getfenv = getfenvStandIn,
	setfenv = setfenvStandIn,
	error = errorStandIn,
	traceback = tracebackStandIn,
	info = infoStandIn,
}
local standIns = setmetatable({}, { __mode = "k" }) -- built-in -> its stand-in

local function isBuiltin(value, name)
	return type(value) == "function" and info(value, "s") == "[C]" and info(value, "n") == name
end

local function standInFor(name, builtin)
	local standIn = standIns[builtin]
	if standIn == nil then
		standIn = STANDIN_MAKERS[name](builtin)
		standIns[builtin] = standIn
		STANDIN_NAMES[standIn] = name
		STANDIN_BUILTINS[standIn] = builtin
	end
	return standIn
end

-- What a script gets when it reads the global `name` (getfenv, setfenv,
-- error or debug) and the environment holds `value`: a stand-in for the
-- built-in, or `value` itself if it is anything else.
local ADAPTED = setmetatable({}, { __mode = "k" }) -- value -> what scripts get, for values that are not built-ins

local function adapt(name, value)
	local known = standIns[value] or ADAPTED[value]
	if known ~= nil then
		return known
	end
	local kind = type(value)
	if kind ~= "function" and kind ~= "table" then
		return value
	end
	local result = value
	if name == "debug" then
		if kind == "table" then
			local traceback, getInfo = rawget(value, "traceback"), rawget(value, "info")
			local swapTraceback, swapInfo = isBuiltin(traceback, "traceback"), isBuiltin(getInfo, "info")
			if swapTraceback or swapInfo then
				local copy = {}
				for key, field in value do
					copy[key] = field
				end
				if swapTraceback then
					copy.traceback = standInFor("traceback", traceback)
				end
				if swapInfo then
					copy.info = standInFor("info", getInfo)
				end
				-- Every script reading this `debug` gets this copy: frozen, so one
				-- script cannot change it for the others.
				table.freeze(copy)
				standIns[value] = copy
				result = copy
			end
		end
	elseif isBuiltin(value, name) then
		result = standInFor(name, value)
	end
	if result == value then
		ADAPTED[value] = value
	end
	return result
end

local FENV_NAMES = { getfenv = true, setfenv = true, error = true, debug = true }

-- Environments that hold the built-ins get the stand-ins in their place,
-- so that no way of reading the table (`_G.getfenv`, a key made at run
-- time, walking it) gives a script the real ones. That includes built-ins
-- the table only reaches through its metatable, as in the usual
-- `setmetatable({}, { __index = getfenv() })`: the stand-in goes in the
-- table itself, where it hides the real one. (The stand-ins act as the
-- built-ins do for any caller that is not a script, the host included.)
-- A frozen environment cannot take them: see SECURITY.md.
local function readInherited(env, name)
	return env[name]
end

local function adoptEnvironment(env)
	if type(env) ~= "table" or table.isfrozen(env) then
		return env
	end
	for name in FENV_NAMES do
		local value = rawget(env, name)
		if value == nil then
			local ok, inherited = pcall(readInherited, env, name)
			value = if ok then inherited else nil
		end
		if value ~= nil then
			local standIn = adapt(name, value)
			if standIn ~= value then
				rawset(env, name, standIn)
			end
		end
	end
	return env
end

--------------------------------------------------------------------------------
-- Classes
--------------------------------------------------------------------------------
--[[
	Luau's user-defined classes add two value types, "class" and "object",
	that the host cannot make. Here both are host tables with metatables:

	  class     an empty table; its metatable finds static methods, builds
	            an instance when called and refuses everything else.
	  instance  a table holding its public fields under their names and its
	            private fields under keys only the declaring class knows.
	            All instances of a class share one metatable, which holds
	            the class's metamethods.

	A script that uses class syntax reads type, typeof, getmetatable, the
	raw* functions, pairs, table.* and string.format through CLASS_SWAP, so
	it sees what native Luau gives for classes and objects. A script without
	class syntax that is handed one sees a table.
]]
local MT_CLASS = setmetatable({}, { __mode = "k" }) -- class metatable -> record
local MT_OBJECT = setmetatable({}, { __mode = "k" }) -- instance metatable -> record
local hostGetmetatable, hostSetmetatable, hostType, hostTypeof = getmetatable, setmetatable, type, typeof
local hostRawget, hostRawset, hostSelect, hostTostring = rawget, rawset, select, tostring

local function objectRecord(v)
	if hostType(v) == "table" then
		local mt = hostGetmetatable(v)
		return mt ~= nil and MT_OBJECT[mt] or nil
	end
	return nil
end

local function classRecord(v)
	if hostType(v) == "table" then
		local mt = hostGetmetatable(v)
		return mt ~= nil and MT_CLASS[mt] or nil
	end
	return nil
end

-- typeof, with "class" and "object".
local function kindOf(v)
	if hostType(v) == "table" then
		local mt = hostGetmetatable(v)
		if mt ~= nil then
			if MT_OBJECT[mt] then
				return "object"
			elseif MT_CLASS[mt] then
				return "class"
			end
		end
	end
	return hostTypeof(v)
end

local CLASS_METAMETHODS = {
	__call = true, __concat = true, __unm = true, __add = true, __sub = true, __mul = true,
	__div = true, __mod = true, __pow = true, __tostring = true, __eq = true, __lt = true,
	__le = true, __iter = true, __len = true, __idiv = true,
}
local CLASS_COMPARISONS = { __eq = true, __lt = true, __le = true }
local CLASS_STUBS = setmetatable({}, { __mode = "k" }) -- the metamethods below, which only raise errors

-- The metamethod `event` of a value, if it has a real one.
local function handlerOf(v, event)
	local t = hostType(v)
	if t ~= "table" and t ~= "userdata" then
		return nil
	end
	local mt = hostGetmetatable(v)
	if hostType(mt) ~= "table" then
		return nil
	end
	local h = hostRawget(mt, event)
	if h == nil or CLASS_STUBS[h] then
		return nil
	end
	return h
end

local function arithmeticStub(event, op)
	local function stub(a, b)
		local h = handlerOf(a, event) or handlerOf(b, event)
		if h then
			return h(a, b)
		end
		local ka, kb = kindOf(a), kindOf(b)
		if event == "__concat" then
			error(format("attempt to concatenate %s with %s", ka, kb))
		elseif event == "__unm" or ka == kb then
			error(format("attempt to perform arithmetic (%s) on %s", op, ka))
		end
		error(format("attempt to perform arithmetic (%s) on %s and %s", op, ka, kb))
	end
	CLASS_STUBS[stub] = true
	return stub
end

local CLASS_STUB_TABLE = {
	__add = arithmeticStub("__add", "add"), __sub = arithmeticStub("__sub", "sub"),
	__mul = arithmeticStub("__mul", "mul"), __div = arithmeticStub("__div", "div"),
	__idiv = arithmeticStub("__idiv", "idiv"), __mod = arithmeticStub("__mod", "mod"),
	__pow = arithmeticStub("__pow", "pow"), __unm = arithmeticStub("__unm", "unm"),
	__concat = arithmeticStub("__concat", "concat"),
	__len = function(a)
		error(format("attempt to get length of a %s value", kindOf(a)))
	end,
	__iter = function(a)
		error(format("attempt to iterate over a %s value", kindOf(a)))
	end,
	__lt = function(a, b)
		error(format("attempt to compare %s < %s", kindOf(a), kindOf(b)))
	end,
	__le = function(a, b)
		error(format("attempt to compare %s <= %s", kindOf(a), kindOf(b)))
	end,
	__tostring = function(a)
		local mt = hostGetmetatable(a)
		hostSetmetatable(a, nil)
		local text = hostTostring(a)
		hostSetmetatable(a, mt)
		return (MT_CLASS[mt] and "class" or "object") .. sub(text, 6)
	end,
}
for _, stub in CLASS_STUB_TABLE do
	CLASS_STUBS[stub] = true
end
local OBJECT_CALL_STUB = function()
	error("attempt to call a object value")
end
CLASS_STUBS[OBJECT_CALL_STUB] = true

-- a < b, a <= b and so on where an operand is a table: the host never
-- calls a metamethod for operands of different types, or with different
-- metamethods, and its message would say "table".
local function classCompare(a, b, event)
	local ra = objectRecord(a) or classRecord(a)
	local rb = objectRecord(b) or classRecord(b)
	if ra or rb then
		local ha, hb = handlerOf(a, event), handlerOf(b, event)
		if not (ha and ha == hb) then
			error(format("attempt to compare %s %s %s", kindOf(a), event == "__lt" and "<" or "<=", kindOf(b)))
		end
	end
	if event == "__lt" then
		return a < b
	end
	return a <= b
end

local function missingKey(what, key)
	if hostType(key) == "string" then
		error(format("this %s does not have a key named '%s'", what, key), 2)
	end
	error(format("cannot index %s with a %s", what, kindOf(key)), 2)
end

-- The constructor every class without an __init gets.
local function defaultInit(rec, level, count, self, props)
	local name = rec.name
	if rec.userInit then
		error(format("Class %s must define a constructor because it is derived from a class that defines one", name), level)
	elseif rec.privateTotal > 0 then
		if rec.super then
			error(format("Class %s must define a constructor because it or a class it inherits from has private fields", name), level)
		end
		error(format("Class %s must define a constructor because it has private fields", name), level)
	elseif count ~= 2 then
		error(format("The constructor of %s must be called with 2 arguments.  Got %d", name, count), level)
	end
	local selfRec = objectRecord(self)
	if not selfRec then
		error(format("%s.__init must be called with an instance of the class as its first argument", name), level)
	elseif selfRec ~= rec then
		error(format("Cannot call %s.__init on an instance of class %s", name, selfRec.name), level)
	end
	local fields = rec.fields
	if fields[1] then
		local t = hostType(props)
		if t ~= "table" and t ~= "string" and t ~= "userdata" and t ~= "vector" and t ~= "buffer" then
			error(format("attempt to index %s with '%s'", t, fields[1]), 0)
		end
		for _, field in fields do
			hostRawset(self, field, props[field])
		end
	end
end

-- The call a construction is making to a script's __init, handed to
-- INIT_BOUNDARY's __index, which reads it before it calls anything.
local initFunction, initCount, initFirst, initSecond, initRest
local INIT_BOUNDARY = hostSetmetatable({}, {
	__index = function(_, object)
		local init, count = initFunction, initCount
		initFunction = nil
		if count == 0 then
			init(object)
		elseif count == 1 then
			local first = initFirst
			initFirst = nil
			init(object, first)
		elseif count == 2 then
			local first, second = initFirst, initSecond
			initFirst, initSecond = nil, nil
			init(object, first, second)
		else
			local rest = initRest
			initRest = nil
			init(object, unpack(rest, 1, count))
		end
		return nil
	end,
})

local function newClassRecord(name, super)
	local rec = {
		name = name,
		super = super,
		open = false,
		ancestors = {}, -- this record and each one it extends
		fields = {}, -- public instance fields, in order
		isField = {},
		statics = {}, -- public methods, as the class sees them
		lookup = {}, -- public methods, as an instance sees them
		metas = {}, -- the class's own and inherited metamethods
		privateKeys = {}, -- private field slot -> its key in an instance
		privateMethods = {},
		privateTotal = 0,
		userInit = false, -- a class it extends defines __init
	}
	local statics, lookup, isField = rec.statics, rec.lookup, rec.isField
	rec.ancestors[rec] = true

	local classMT = table.clone(CLASS_STUB_TABLE)
	hostSetmetatable(statics, {
		__index = function(_, key)
			missingKey("class", key)
		end,
	})
	classMT.__index = statics
	classMT.__newindex = function(_, key)
		if hostType(key) == "string" then
			error(format("attempt to index class with '%s'", key))
		end
		error(format("attempt to index class with %s", kindOf(key)))
	end
	local instMT = table.clone(CLASS_STUB_TABLE)
	instMT.__call = OBJECT_CALL_STUB
	classMT.__call = function(_, ...)
		local object = hostSetmetatable({}, instMT)
		local init = statics.__init
		if init == rec.defaultInit then
			defaultInit(rec, 0, hostSelect("#", ...) + 1, object, ...)
		else
			-- Native Luau runs __init from C, so it cannot yield. Reading
			-- a key through __index gives the same boundary here.
			local count = hostSelect("#", ...)
			initFunction, initCount = init, count
			if count == 1 then
				initFirst = ...
			elseif count == 2 then
				initFirst, initSecond = ...
			elseif count > 2 then
				initRest = { ... }
			end
			local _ = INIT_BOUNDARY[object]
		end
		return object
	end
	hostSetmetatable(lookup, {
		__index = function(_, key)
			if isField[key] then
				return nil
			end
			missingKey("object", key)
		end,
	})
	instMT.__index = lookup
	instMT.__newindex = function(object, key, value)
		if isField[key] then
			hostRawset(object, key, value)
		elseif hostType(key) == "string" and hostRawget(lookup, key) ~= nil then
			error(format("attempt to index object with '%s'", key))
		else
			missingKey("object", key)
		end
	end
	rec.instMT, rec.classMT = instMT, classMT
	rec.proxy = hostSetmetatable({}, classMT)
	MT_CLASS[classMT] = rec
	MT_OBJECT[instMT] = rec

	if super then
		for ancestor in super.ancestors do
			rec.ancestors[ancestor] = true
		end
		for i, field in super.fields do
			rec.fields[i] = field
			isField[field] = true
		end
		rec.privateTotal = super.privateTotal
		rec.userInit = super.userInit or super.statics.__init ~= super.defaultInit
	end
	return rec
end

-- Runs a class declaration. `shape` is what the declaration says: name,
-- fields (public field names), privateFields (a count) and members (every
-- member's name). `cached` is the record an earlier run of a declaration
-- without `extends` made: Luau keeps one class per declaration.
local function declareClass(shape, cached, superValue, hasSuper, open)
	local rec = cached
	if hasSuper then
		local super = classRecord(superValue)
		if not super then
			error(format("attempt to extend a %s value", kindOf(superValue)), 2)
		elseif not super.open then
			error(format("Non-open class '%s' cannot be extended", super.name), 2)
		end
		for _, field in super.fields do
			if shape.members[field] then
				error(format("Cannot override instance member '%s' of parent class '%s' in child class '%s'", field, super.name, shape.name), 2)
			end
		end
		rec = newClassRecord(shape.name, super)
		for name, fn in super.lookup do
			if not shape.members[name] and name ~= "__init" then
				rec.statics[name] = fn
				rec.lookup[name] = fn
			end
		end
		for event, fn in super.metas do
			rec.metas[event] = fn
			rec.instMT[event] = fn
		end
	elseif not rec then
		rec = newClassRecord(shape.name, nil)
	end
	if rec ~= cached then
		for _, field in shape.fields do
			rec.fields[#rec.fields + 1] = field
			rec.isField[field] = true
			-- a field hides a method the class it extends has
			rec.statics[field] = nil
			rec.lookup[field] = nil
		end
		for slot = 1, shape.privateFields do
			rec.privateKeys[slot] = {}
		end
		rec.privateTotal += shape.privateFields
		local function init(...)
			return defaultInit(rec, 1, hostSelect("#", ...), ...)
		end
		rec.defaultInit = init
		STANDIN_NAMES[init] = "luaR_defaultcreateobject"
		rec.statics.__init = init
		rec.lookup.__init = init
	end
	rec.open = open
	return rec
end

local function addClassMethod(rec, name, fn)
	if CLASS_METAMETHODS[name] then
		if CLASS_COMPARISONS[name] and rec.metas[name] then
			error(format("Overriding comparison metamethods is not allowed ('%s' in class '%s')", name, rec.name), 2)
		end
		rec.metas[name] = fn
		rec.instMT[name] = fn
	end
	rec.statics[name] = fn
	rec.lookup[name] = fn
end

-- x._name inside a method of the class `owner` (a record).
local function privateGet(owner, slot, static, x)
	local rec = objectRecord(x)
	if rec then
		if not rec.ancestors[owner] then
			error("attempt to illegally access private field", 2)
		elseif static then
			return owner.privateMethods[slot]
		end
		return hostRawget(x, owner.privateKeys[slot])
	end
	rec = classRecord(x)
	if not rec then
		error(format("attempt to access private field of a %s value", kindOf(x)), 2)
	elseif not rec.ancestors[owner] then
		error("attempt to illegally access private field of a class", 2)
	elseif not static then
		error("attempt to access private instance field of a class", 2)
	end
	return owner.privateMethods[slot]
end

local function privateSet(owner, slot, x, value)
	local rec = objectRecord(x)
	if not rec then
		error(format("attempt to assign private field of a %s value", kindOf(x)), 2)
	elseif not rec.ancestors[owner] then
		error("attempt to assign private field of an object with a different class", 2)
	end
	hostRawset(x, owner.privateKeys[slot], value)
end

-- What a script with class syntax gets in place of built-ins that would
-- treat a class or an object as the table it is here.
local CLASS_SWAP = setmetatable({}, { __mode = "k" })
do
	local function refuse(name, native, expected)
		return function(...)
			local t = ...
			if hostType(t) == "table" then
				local kind = kindOf(t)
				if kind ~= "table" then
					if expected then
						error(format("invalid argument #1 to '%s' (%s)", name, expected), 2)
					end
					error(format("invalid argument #1 to '%s' (table expected, got %s)", name, kind), 2)
				end
			end
			return native(...)
		end
	end
	local function kindStandIn(native)
		return function(...)
			local v = ...
			if hostType(v) == "table" then
				local kind = kindOf(v)
				if kind ~= "table" then
					return kind
				end
			end
			return native(...)
		end
	end
	CLASS_SWAP[type] = kindStandIn(type)
	CLASS_SWAP[typeof] = kindStandIn(typeof)
	CLASS_SWAP[getmetatable] = function(...)
		local v = ...
		if hostType(v) == "table" and kindOf(v) ~= "table" then
			return nil
		end
		return getmetatable(...)
	end
	for _, name in { "setmetatable", "rawget", "rawset", "next", "pairs", "ipairs" } do
		local native = getfenv(0)[name] or _G[name]
		if native then
			CLASS_SWAP[native] = refuse(name, native)
		end
	end
	CLASS_SWAP[rawlen] = refuse("rawlen", rawlen, "table or string expected")

	local tableLibrary = {}
	for name, native in table do
		tableLibrary[name] = native
	end
	for _, name in { "insert", "remove", "concat", "sort", "unpack", "freeze", "isfrozen", "clone", "clear", "find", "move", "maxn", "getn", "foreach", "foreachi" } do
		if table[name] then
			tableLibrary[name] = refuse(name, table[name])
		end
	end
	CLASS_SWAP[table] = table.freeze(tableLibrary)

	local stringLibrary = {}
	for name, native in string do
		stringLibrary[name] = native
	end
	stringLibrary.format = function(fmt, ...)
		local count = hostSelect("#", ...)
		local args = nil
		for i = 1, count do
			local v = hostSelect(i, ...)
			if hostType(v) == "table" and kindOf(v) ~= "table" then
				-- find the i-th conversion
				local at, seen, star = 1, 0, false
				if hostType(fmt) == "string" then
					while true do
						local percent = find(fmt, "%", at, true)
						if not percent then
							break
						end
						if sub(fmt, percent + 1, percent + 1) == "%" then
							at = percent + 2
						else
							seen += 1
							if seen == i then
								star = sub(fmt, percent + 1, percent + 1) == "*"
								break
							end
							at = percent + 1
						end
					end
				end
				if not star then
					error(format("invalid argument #%d to 'format' (string expected, got %s)", i + 1, kindOf(v)), 2)
				end
			end
		end
		return format(fmt, ...)
	end
	CLASS_SWAP[string] = table.freeze(stringLibrary)
end

local CLASS_LIBRARY = table.freeze({
	isinstance = function(...)
		local count = hostSelect("#", ...)
		if count == 0 then
			error("missing argument #1", 2)
		elseif count == 1 then
			error("missing argument #2 to 'isinstance' (class expected)", 2)
		end
		local v, class = ...
		local rec = classRecord(class)
		if not rec then
			error(format("invalid argument #2 to 'isinstance' (class expected, got %s)", kindOf(class)), 2)
		end
		local own = objectRecord(v)
		return own ~= nil and own.ancestors[rec] == true
	end,
	classof = function(...)
		if hostSelect("#", ...) == 0 then
			error("missing argument #1", 2)
		end
		local rec = objectRecord((...))
		return rec and rec.proxy or nil
	end,
})

local function classGlobal(name, value)
	if value == nil then
		if name == "class" then
			return CLASS_LIBRARY
		end
		return nil
	end
	local swapped = CLASS_SWAP[value]
	if swapped ~= nil then
		return swapped
	end
	return value
end

--------------------------------------------------------------------------------
-- Execution limits
--------------------------------------------------------------------------------
--[[
	A limiter stops a script that runs too long, uses too much memory, or
	that the host cancels. The engines compile a check (a "tick") into every
	script function's start and every loop's turn, but only for a load that
	was given a limiter: without one, the code they make is the same as it
	would be with no limiter support at all.

	A tick costs one decrement. Every `checkEvery` ticks it takes the slow
	path, limitReached, which looks at the clock, the heap and onCheck.
	Once a limiter has stopped a script, every later tick stops it again,
	so a script cannot catch the error with pcall and carry on, and a
	script function called from the host that returns normally after
	catching it still raises it there (reraise).

	The limiter's state is a table under the key LIMITER_TAG, the same in
	Lumen and LumenVM, so one limiter can govern loads in both.
]]
local LIMITER_TAG = "LumenLimiter/1"
local newLimiter, limiterOf, newTick, reraise, readOptions

do
	local clock = os.clock
	local floor, huge = math.floor, math.huge
	local freeze = table.freeze

	local STEPS_MESSAGE = "Script exhausted its execution budget"
	local TIMEOUT_MESSAGE = "Script timeout: exhausted allowed execution time"
	local MEMORY_MESSAGE = "not enough memory"
	local CANCEL_MESSAGE = "Script cancelled"

	local function stopWith(state, reason, value)
		state.stopped, state.reason, state.left, state.granted = value, reason, 0, 0
		error(value, 0)
	end

	-- A tick found its slice used up: start the clock and the memory baseline
	-- on the first tick, then check every limit and grant the next slice.
	local function limitReached(state)
		if state.reason ~= nil then
			state.left, state.granted = 0, 0
			error(state.stopped, 0)
		end
		if not state.started then
			state.started = true
			if state.timeout then
				state.deadline = clock() + state.timeout
			end
			if state.memoryKB then
				state.baseline = gcinfo()
			end
		end
		state.used += state.granted -- the previous slice was spent
		state.granted = 0
		local steps = state.steps
		if steps and state.used + 1 > steps then
			stopWith(state, "steps", STEPS_MESSAGE)
		end
		if state.deadline and clock() >= state.deadline then
			stopWith(state, "timeout", TIMEOUT_MESSAGE)
		end
		if state.memoryKB and gcinfo() - state.baseline > state.memoryKB then
			stopWith(state, "memory", MEMORY_MESSAGE)
		end
		local onCheck = state.onCheck
		if onCheck then
			local value = onCheck(state.owner)
			if value ~= nil and value ~= false then
				stopWith(state, "check", value)
			end
		end
		local grant = state.every
		if steps and steps - state.used < grant then
			grant = steps - state.used
		end
		state.granted, state.left = grant, grant - 1 -- this tick is the first of the slice
	end

	-- The check an engine compiles into a limited load. Returns nil, which a
	-- Lumen statement uses to mean "carry on".
	function newTick(state)
		return function()
			local left = state.left - 1
			state.left = left
			if left < 0 then
				limitReached(state)
			end
			return nil
		end
	end

	-- Wraps what a script function returns to the host: if the script caught
	-- a stop and finished normally, the host still gets the error.
	function reraise(state, ...)
		if state.reason ~= nil then
			error(state.stopped, 0)
		end
		return ...
	end

	local function stepsUsed(state)
		return state.used + state.granted - state.left
	end

	local function stateOf(self, method)
		local state = if type(self) == "table" then rawget(self, LIMITER_TAG) else nil
		if type(state) ~= "table" then
			error(format("bad self to '%s' (limiter expected, got %s)", method, typeof(self)), 3)
		end
		return state
	end

	local METHODS = freeze({
		-- Stops the script at its next check, for good: reset() does not undo it.
		cancel = function(self, reason)
			local state = stateOf(self, "cancel")
			if state.final then
				return
			end
			state.used = stepsUsed(state)
			state.granted, state.left = 0, 0
			state.stopped = if reason == nil then CANCEL_MESSAGE else reason
			state.reason, state.final = "cancelled", true
		end,
		-- Refills the step budget, restarts the clock and retakes the memory
		-- baseline, and lets a script stopped by one of those run again.
		reset = function(self)
			local state = stateOf(self, "reset")
			if state.final then
				return
			end
			state.used, state.granted, state.left = 0, 0, 0
			state.started, state.deadline, state.baseline = false, nil, nil
			state.stopped, state.reason = nil, nil
		end,
		-- Why the script was stopped: nil, "steps", "timeout", "memory",
		-- "check" or "cancelled".
		status = function(self)
			return stateOf(self, "status").reason
		end,
		-- How many checks have run: one per script function call and one per
		-- loop turn.
		stepsUsed = function(self)
			return stepsUsed(stateOf(self, "stepsUsed"))
		end,
	})
	local LIMITER_META = freeze({
		__index = METHODS, -- frozen, as is this table and every limiter
		__tostring = function()
			return "Limiter"
		end,
	})

	local OPTIONS = { steps = true, timeout = true, memoryKB = true, checkEvery = true, onCheck = true }

	local function badOption(message)
		error("bad argument #1 to 'newLimiter' (" .. message .. ")", 3)
	end

	local function positiveInteger(value)
		return type(value) == "number" and value >= 1 and floor(value) == value
	end

	--[[
		newLimiter(options?) -> limiter

		options:
		  steps       checks allowed: one per script function call and one per
		              loop turn. Unlimited if left out.
		  timeout     seconds (os.clock) from the script's first check after the
		              limiter was made or reset, time spent yielded included.
		  memoryKB    how far the Luau heap (gcinfo) may grow past what it was at
		              that first check. Approximate: see the README's Limits.
		  checkEvery  checks between looks at the clock, heap and onCheck
		              (1 to 65536, default 256). Lower stops sooner, costs more.
		  onCheck     function(limiter) called on those looks: return anything
		              but nil or false to stop the script with that value.
		With no options it only lets the host cancel.
	]]
	function newLimiter(options)
		if options == nil then
			options = {}
		elseif type(options) ~= "table" then
			error("bad argument #1 to 'newLimiter' (table expected, got " .. typeof(options) .. ")", 2)
		end
		for key in options do
			if not OPTIONS[key] then
				badOption("unknown option " .. tostring(key))
			end
		end
		local steps, timeout, memoryKB = options.steps, options.timeout, options.memoryKB
		local every, onCheck = options.checkEvery, options.onCheck
		if steps ~= nil and not positiveInteger(steps) then
			badOption("steps must be a positive integer")
		end
		if timeout ~= nil and not (type(timeout) == "number" and timeout > 0 and timeout == timeout) then
			badOption("timeout must be a positive number of seconds")
		end
		if memoryKB ~= nil and not (type(memoryKB) == "number" and memoryKB > 0 and memoryKB == memoryKB) then
			badOption("memoryKB must be a positive number")
		end
		if every ~= nil and not (positiveInteger(every) and every <= 65536) then
			badOption("checkEvery must be an integer from 1 to 65536")
		end
		if onCheck ~= nil and type(onCheck) ~= "function" then
			badOption("onCheck must be a function")
		end
		local state = {
			steps = if steps == huge then nil else steps,
			timeout = timeout,
			memoryKB = memoryKB,
			every = every or 256,
			onCheck = onCheck,
			used = 0,
			granted = 0,
			left = 0,
			started = false,
			final = false,
		}
		local limiter = setmetatable({ [LIMITER_TAG] = state }, LIMITER_META)
		state.owner = limiter
		return freeze(limiter)
	end

	-- The state of `limiter`, for an engine's load: nil for no limiter, or
	-- nil and a message for something that is not one.
	function limiterOf(limiter)
		if limiter == nil then
			return nil
		end
		local state = if type(limiter) == "table" then rawget(limiter, LIMITER_TAG) else nil
		if type(state) ~= "table" then
			return nil, "options.limiter must come from newLimiter"
		end
		return state
	end

	--[[
		The options of a public function. `chunkName` may be the options table
		itself, as LumenLuau.compile has always allowed. `known` maps each
		option the function takes to its kind: "name", "limiter", "length" (a
		positive integer) or "any" (checked by the caller). Returns the chunk
		name, the options (or nil) and the limiter's state (or nil); or nil,
		nil, nil and a message. Unknown keys are refused: a misspelt `limiter`
		would otherwise run the script with no limits.
	]]
	function readOptions(chunkName, options, known)
		if type(chunkName) == "table" and options == nil then
			chunkName, options = nil, chunkName
		end
		if options == nil then
			return chunkName, nil, nil
		elseif type(options) ~= "table" then
			return nil, nil, nil, "options must be a table, got " .. typeof(options)
		end
		local state
		for key, value in options do
			local kind = known[key]
			if kind == nil then
				return nil, nil, nil, "unknown option " .. tostring(key)
			elseif kind == "name" then
				if type(value) ~= "string" then
					return nil, nil, nil, key .. " must be a string, got " .. typeof(value)
				elseif chunkName == nil then
					chunkName = value
				end
			elseif kind == "length" then
				if not positiveInteger(value) then
					return nil, nil, nil, key .. " must be a positive integer"
				end
			elseif kind == "limiter" then
				local err
				state, err = limiterOf(value)
				if err then
					return nil, nil, nil, err
				end
			end
		end
		return chunkName, options, state
	end
end

adoptEnv = adoptEnvironment

-- Classes. LumenLuau compiles class syntax to ordinary bytecode that calls
-- CLASS_RUNTIME, which a LOADK of the string CLASS_RUNTIME_KEY gives it; a
-- LOADK of a CLASS_CELL_PREFIX string gives a table of the constant's own,
-- where a declaration keeps its class.
-- `views[slot][x]` reads or assigns private field `slot` of `x`, as code
-- in class `rec` does.
local function privateViews(rec, static)
	return hostSetmetatable({}, {
		__index = function(views, slot)
			local view = hostSetmetatable({}, {
				__index = function(_, x)
					return privateGet(rec, slot, static, x)
				end,
				__newindex = function(_, x, value)
					privateSet(rec, slot, x, value)
				end,
			})
			views[slot] = view
			return view
		end,
	})
end

CLASS_RUNTIME = table.freeze({
	classGlobal = classGlobal,
	addMethod = addClassMethod,
	declare = function(cell, shape, superValue, hasSuper, open)
		local rec = declareClass(shape, cell and cell[1], superValue, hasSuper, open)
		if cell then
			cell[1] = rec
		end
		if not rec.views then
			rec.views, rec.staticViews = privateViews(rec, false), privateViews(rec, true)
			rec.privateCall = function(slot, static, x, ...)
				return privateGet(rec, slot, static, x)(x, ...)
			end
		end
		return rec
	end,
})

-- Called by the error handler, locateError: when nothing on this thread
-- will catch the error, the thread dies with it. Native Luau keeps a dead
-- thread's frames where the error happened, for debug.traceback(thread) and
-- debug.info(thread, ...), but here they unwind to the outermost script call
-- first, so they are listed now. The saved frames hold names, sources and
-- lines; their functions are in a weak-valued table, `fns`, so that a
-- thread kept alive only by its own function can still be collected.
noteFatalError = function()
	-- 1 is this function, 2 locateError and 3 the function that raised the error.
	if info(3, "f") == error and info(4, "f") == finish then
		return -- the error raised again on its way out: listed when first raised
	end
	local i = 4
	while true do
		local fn = info(i, "f")
		if fn == nil then
			break
		elseif fn == pcall or fn == xpcall then
			-- This module's own xpcall sits between an entry function and
			-- itself; any other pcall or xpcall catches the error.
			local inner, outer = info(i - 1, "f"), info(i + 1, "f")
			if not (fn == xpcall and inner == outer and frameKind(outer) == KIND_ENTRY) then
				return
			end
		end
		i += 1
	end
	local frames, count = collectFrames(math.huge, nil, 3)
	local fns = setmetatable({}, { __mode = "v" })
	for k = 1, count do
		local frame = frames[k]
		local fn = frame.fn
		fns[k], frame.fn = fn, nil
		if frame.host then
			frame.arity, frame.isVararg = info(fn, "a")
		else
			local name, _, arity, isVararg, chunkName = scriptInfo(fn)
			frame.name, frame.arity, frame.isVararg, frame.chunkName = name, arity, isVararg, chunkName
		end
	end
	frames.fns = fns
	DEAD_FRAMES[coroutine.running()] = frames
end

--------------------------------------------------------------------------------
-- 3. Instructions -> closures
--------------------------------------------------------------------------------

-- Places a call's results from s[at] on, and marks the last one as top.
local function placeAll(s, at, ...)
	local n = select("#", ...)
	if n == 1 then
		s[at] = ...
	elseif n > 1 then
		move({ ... }, 1, n, at, s)
	end
	s[3] = at + n - 1
end

-- Places exactly `n` results from s[at] on, filling missing ones with nil.
local function placeN(s, at, n, ...)
	move({ ... }, 1, n, at, s)
end

local function unsupported(name)
	return function()
		error("LumenVM does not support the " .. name .. " instruction", 0)
	end
end

local function auxSlot()
	error("LumenVM: jumped into the middle of an instruction", 0)
end

-- A call instruction: the function at s[fa], `nargs` arguments after it (-1:
-- up to top) and `nres` results (-1: all of them, then top). `nxt` is where
-- to go afterwards.
local function makeCall(fa, nargs, nres, nxt, pre)
	local a1, a2, a3 = fa + 1, fa + 2, fa + 3
	if nres == 1 then
		if nargs == 0 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f s[fa] = f() return nxt end
		elseif nargs == 1 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f s[fa] = f(s[a1]) return nxt end
		elseif nargs == 2 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f s[fa] = f(s[a1], s[a2]) return nxt end
		elseif nargs == 3 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f s[fa] = f(s[a1], s[a2], s[a3]) return nxt end
		elseif nargs > 0 then
			local last = fa + nargs
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f s[fa] = f(unpack(s, a1, last)) return nxt end
		end
		return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f s[fa] = f(unpack(s, a1, s[3])) return nxt end
	elseif nres == 0 then
		if nargs == 0 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f f() return nxt end
		elseif nargs == 1 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f f(s[a1]) return nxt end
		elseif nargs == 2 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f f(s[a1], s[a2]) return nxt end
		elseif nargs == 3 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f f(s[a1], s[a2], s[a3]) return nxt end
		elseif nargs > 0 then
			local last = fa + nargs
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f f(unpack(s, a1, last)) return nxt end
		end
		return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f f(unpack(s, a1, s[3])) return nxt end
	elseif nres == -1 then
		if nargs == 0 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f placeAll(s, fa, f()) return nxt end
		elseif nargs == 1 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f placeAll(s, fa, f(s[a1])) return nxt end
		elseif nargs == 2 then
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f placeAll(s, fa, f(s[a1], s[a2])) return nxt end
		elseif nargs > 0 then
			local last = fa + nargs
			return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f placeAll(s, fa, f(unpack(s, a1, last))) return nxt end
		end
		return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f placeAll(s, fa, f(unpack(s, a1, s[3]))) return nxt end
	elseif nres == 2 and nargs >= 0 then
		local last = fa + nargs
		return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f s[fa], s[a1] = f(unpack(s, a1, last)) return nxt end
	end
	if nargs >= 0 then
		local last = fa + nargs
		return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f placeN(s, fa, nres, f(unpack(s, a1, last))) return nxt end
	end
	return function(s) if pre then pre(s) end local f = s[fa] CALLEE = f placeN(s, fa, nres, f(unpack(s, a1, s[3]))) return nxt end
end

-- NAMECALL and the CALL after it, as one closure: `obj:key(...)`.
local function makeMethodCall(fa, objReg, key, nargs, nres, nxt, pre)
	local a2, a3, a4 = fa + 2, fa + 3, fa + 4
	local function missing(o)
		error(format("attempt to call missing method '%s' of %s", key, typeof(o)))
	end
	-- nargs counts self.
	if nres == 1 and nargs >= 1 and nargs <= 3 then
		if nargs == 1 then
			return function(s)
				if pre then pre(s) end
				local o = s[objReg] local f = o[key]
				if f == nil then missing(o) end
				CALLEE = f s[fa] = f(o) return nxt
			end
		elseif nargs == 2 then
			return function(s)
				if pre then pre(s) end
				local o = s[objReg] local f = o[key]
				if f == nil then missing(o) end
				CALLEE = f s[fa] = f(o, s[a2]) return nxt
			end
		end
		return function(s)
			if pre then pre(s) end
			local o = s[objReg] local f = o[key]
			if f == nil then missing(o) end
			CALLEE = f s[fa] = f(o, s[a2], s[a3]) return nxt
		end
	elseif nres == 0 and nargs >= 1 and nargs <= 3 then
		if nargs == 1 then
			return function(s)
				if pre then pre(s) end
				local o = s[objReg] local f = o[key]
				if f == nil then missing(o) end
				CALLEE = f f(o) return nxt
			end
		elseif nargs == 2 then
			return function(s)
				if pre then pre(s) end
				local o = s[objReg] local f = o[key]
				if f == nil then missing(o) end
				CALLEE = f f(o, s[a2]) return nxt
			end
		end
		return function(s)
			if pre then pre(s) end
			local o = s[objReg] local f = o[key]
			if f == nil then missing(o) end
			CALLEE = f f(o, s[a2], s[a3]) return nxt
		end
	end
	-- Anything else: set up the registers as NAMECALL does, then call.
	local call = makeCall(fa, nargs, nres, nxt)
	local a1 = fa + 1
	return function(s)
		if pre then pre(s) end
		local o = s[objReg] local f = o[key]
		if f == nil then missing(o) end
		s[a1] = o
		s[fa] = f
		return call(s)
	end
end

--[[
	Blocks
	------
	A run of instructions that always follow one another (no jump lands
	inside it, and only its last one can branch) becomes one closure that
	calls them in turn, so the dispatch loop in newFunction runs once per
	run, not once per instruction. A run that loops back to its own start
	runs its loop itself, and a numeric `for` loop also counts in place.
	The instruction closures stay as they are, so errors still name their
	lines. Any index the dispatch loop can be handed still works: indexes
	not at the start of a run keep their own instruction's closure.
]]

-- Calls fns[from..to] in order and returns what the last one returns.
local function sequence(fns, from, to)
	local count = to - from + 1
	local f1, f2, f3, f4, f5, f6 = fns[from], fns[from + 1], fns[from + 2], fns[from + 3], fns[from + 4], fns[from + 5]
	if count == 1 then
		return f1
	elseif count == 2 then
		return function(s) f1(s) return f2(s) end
	elseif count == 3 then
		return function(s) f1(s) f2(s) return f3(s) end
	elseif count == 4 then
		return function(s) f1(s) f2(s) f3(s) return f4(s) end
	elseif count == 5 then
		return function(s) f1(s) f2(s) f3(s) f4(s) return f5(s) end
	elseif count == 6 then
		return function(s) f1(s) f2(s) f3(s) f4(s) f5(s) return f6(s) end
	end
	if count > 48 then
		-- A long block (a big table constructor, generated code) as a tree:
		-- as a chain, its depth would grow with its length and run out of
		-- stack, both here and when it runs.
		local middle = from + (count // 2)
		local first, second = sequence(fns, from, middle - 1), sequence(fns, middle, to)
		return function(s) first(s) return second(s) end
	end
	local rest = sequence(fns, from + 6, to)
	return function(s) f1(s) f2(s) f3(s) f4(s) f5(s) f6(s) return rest(s) end
end

-- The body of a numeric for loop (fns[1..count], possibly none), then the
-- step: one closure that runs the whole loop and returns where it exits to.
-- The body never assigns the loop's index register (the compiler copies the
-- variable if the script does), so the index is kept in a local.
local function numericLoop(fns, count, loop)
	local rLimit, rStep, rIndex, exit = loop[1], loop[2], loop[3], loop[5]
	if count == 0 then
		return function(s)
			local step, limit = s[rStep], s[rLimit]
			local index = s[rIndex]
			repeat
				index += step
			until not (if step > 0 then index <= limit else limit <= index)
			s[rIndex] = index
			return exit
		end
	end
	if count > 8 then
		local all = sequence(fns, 1, count)
		fns, count = { all }, 1
	end
	local f1, f2, f3, f4, f5, f6, f7, f8 = fns[1], fns[2], fns[3], fns[4], fns[5], fns[6], fns[7], fns[8]
	if count == 1 then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			if step > 0 then
				repeat
					f1(s)
					index += step
					s[rIndex] = index
				until not (index <= limit)
			else
				repeat
					f1(s)
					index += step
					s[rIndex] = index
				until not (limit <= index)
			end
			return exit
		end
	elseif count == 2 then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			if step > 0 then
				repeat
					f1(s) f2(s)
					index += step
					s[rIndex] = index
				until not (index <= limit)
			else
				repeat
					f1(s) f2(s)
					index += step
					s[rIndex] = index
				until not (limit <= index)
			end
			return exit
		end
	elseif count == 3 then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			if step > 0 then
				repeat
					f1(s) f2(s) f3(s)
					index += step
					s[rIndex] = index
				until not (index <= limit)
			else
				repeat
					f1(s) f2(s) f3(s)
					index += step
					s[rIndex] = index
				until not (limit <= index)
			end
			return exit
		end
	elseif count == 4 then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			if step > 0 then
				repeat
					f1(s) f2(s) f3(s) f4(s)
					index += step
					s[rIndex] = index
				until not (index <= limit)
			else
				repeat
					f1(s) f2(s) f3(s) f4(s)
					index += step
					s[rIndex] = index
				until not (limit <= index)
			end
			return exit
		end
	elseif count == 5 then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			if step > 0 then
				repeat
					f1(s) f2(s) f3(s) f4(s) f5(s)
					index += step
					s[rIndex] = index
				until not (index <= limit)
			else
				repeat
					f1(s) f2(s) f3(s) f4(s) f5(s)
					index += step
					s[rIndex] = index
				until not (limit <= index)
			end
			return exit
		end
	elseif count == 6 then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			if step > 0 then
				repeat
					f1(s) f2(s) f3(s) f4(s) f5(s) f6(s)
					index += step
					s[rIndex] = index
				until not (index <= limit)
			else
				repeat
					f1(s) f2(s) f3(s) f4(s) f5(s) f6(s)
					index += step
					s[rIndex] = index
				until not (limit <= index)
			end
			return exit
		end
	elseif count == 7 then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			if step > 0 then
				repeat
					f1(s) f2(s) f3(s) f4(s) f5(s) f6(s) f7(s)
					index += step
					s[rIndex] = index
				until not (index <= limit)
			else
				repeat
					f1(s) f2(s) f3(s) f4(s) f5(s) f6(s) f7(s)
					index += step
					s[rIndex] = index
				until not (limit <= index)
			end
			return exit
		end
	elseif count == 8 then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			if step > 0 then
				repeat
					f1(s) f2(s) f3(s) f4(s) f5(s) f6(s) f7(s) f8(s)
					index += step
					s[rIndex] = index
				until not (index <= limit)
			else
				repeat
					f1(s) f2(s) f3(s) f4(s) f5(s) f6(s) f7(s) f8(s)
					index += step
					s[rIndex] = index
				until not (limit <= index)
			end
			return exit
		end
	end
	error("unreachable")
end

-- A numeric for loop whose body is several blocks (`body`, which returns
-- `loopEnd` when an iteration finishes), then `straight` (the instructions
-- before FORNLOOP, or nil) and the step.
local function numericLoopRegion(body, mayLeave, loopEnd, straight, loop)
	local rLimit, rStep, rIndex, exit = loop[1], loop[2], loop[3], loop[5]
	if mayLeave then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			repeat
				local pc = body(s)
				if pc ~= loopEnd then
					return pc -- `return` inside the loop
				end
				if straight then
					straight(s)
				end
				index += step
				s[rIndex] = index
			until not (if step > 0 then index <= limit else limit <= index)
			return exit
		end
	elseif straight then
		return function(s)
			local step, limit, index = s[rStep], s[rLimit], s[rIndex]
			repeat
				body(s)
				straight(s)
				index += step
				s[rIndex] = index
			until not (if step > 0 then index <= limit else limit <= index)
			return exit
		end
	end
	return function(s)
		local step, limit, index = s[rStep], s[rLimit], s[rIndex]
		if step > 0 then
			repeat
				body(s)
				index += step
				s[rIndex] = index
			until not (index <= limit)
		else
			repeat
				body(s)
				index += step
				s[rIndex] = index
			until not (limit <= index)
		end
		return exit
	end
end

local MAX_REGION_DEPTH = 12 -- each level of nesting is one more Luau call while it runs

--[[
	Regions
	-------
	Blocks are then merged into regions the way the source was structured:
	one after another, if/then, if/then/else and loops. A region is a
	closure that runs its blocks itself and returns where control goes after
	it (a negative number when the function returns), so a loop or an `if`
	runs without going back to the dispatch loop.
]]
function buildRegions(ops, n, entry, fixed, successors, numericLoops, calls, tick)
	-- Which instructions run, and how many places lead to each.
	local preds, reached, stack = {}, { [entry] = true }, { entry }
	while #stack > 0 do
		local index = table.remove(stack)
		local outs = successors[index] or (if fixed[index] then { fixed[index] } else nil)
		if outs then
			for _, target in outs do
				preds[target] = (preds[target] or 0) + 1
				if not reached[target] then
					reached[target] = true
					table.insert(stack, target)
				end
			end
		end
	end
	-- With a limiter, `tick` runs first in every block that starts the
	-- function or that a jump goes back to: every cycle through the code has
	-- an edge to an instruction at or before its own, so every loop turn and
	-- every call checks the limiter, without an extra Luau stack frame.
	local headers = nil
	if tick then
		headers = { [entry] = true }
		for index in reached do
			local outs = successors[index] or (if fixed[index] then { fixed[index] } else nil)
			if outs then
				for _, target in outs do
					if target <= index then
						headers[target] = true
					end
				end
			end
		end
	end
	local leaders = { [entry] = true }
	if headers then
		for index in headers do
			leaders[index] = true
		end
	end
	for index in reached do
		if (preds[index] or 0) ~= 1 then
			leaders[index] = true
		end
		if calls[index] and fixed[index] then
			-- A call ends its block (see below).
			leaders[fixed[index]] = true
		end
		local succ = successors[index]
		if succ then
			for _, target in succ do
				leaders[target] = true
			end
		end
	end

	local blocks = clone(ops)
	local nodes = {} -- entry -> node
	for leader in leaders do
		if leader > n or ops[leader] == auxSlot then
			continue
		end
		local fns, count, index = {}, 0, leader
		if headers and headers[leader] then
			fns[1], count = tick, 1
		end
		while true do
			count += 1
			fns[count] = ops[index]
			local target = fixed[index]
			if target == nil or leaders[target] or target > n or ops[target] == auxSlot then
				break
			end
			index = target
		end
		local node = { entry = leader, exits = {}, canReturn = false, depth = 1 }
		local succ, loop = successors[index], numericLoops[index]
		if succ then
			for _, target in succ do
				node.exits[target] = true
			end
		elseif fixed[index] then
			node.exits[fixed[index]] = true
		else
			node.canReturn = true
		end
		if loop and loop[4] == leader then
			-- A numeric for loop with a straight body: it runs in place.
			node.fn = numericLoop(fns, count - 1, loop)
			node.exits = { [loop[5]] = true }
		elseif node.exits[leader] then
			-- `while` / `repeat` with a straight body.
			local body = if count > 1 then sequence(fns, 1, count - 1) else nil
			local branch = fns[count]
			node.fn = function(s)
				local pc
				repeat
					if body then
						body(s)
					end
					pc = branch(s)
				until pc ~= leader
				return pc
			end
			node.exits[leader] = nil
		elseif calls[index] and count > 1 then
			-- A block that ends with a call: one closure runs the instructions
			-- before the call, then makes the call itself. So a script calling a
			-- script function takes two Luau stack frames (this closure and the
			-- callee), which keeps recursion as deep as Lumen's.
			local call = calls[index]
			local pre = sequence(fns, 1, count - 1)
			node.fn = if call[5]
				then makeMethodCall(call[1], call[5], call[6], call[2], call[3], call[4], pre)
				else makeCall(call[1], call[2], call[3], call[4], pre)
			SITES[node.fn] = SITES[fns[count]]
		else
			node.fn = sequence(fns, 1, count)
			if loop then
				node.forn = { straight = if count > 1 then sequence(fns, 1, count - 1) else nil, loop = loop }
			end
		end
		blocks[leader] = node.fn
		nodes[leader] = node
	end

	-- How many regions lead to each one (the function's start counts once more).
	local into = { [entry] = 1 }
	for _, node in nodes do
		for target in node.exits do
			into[target] = (into[target] or 0) + 1
		end
	end
	local function only(set)
		local first = next(set)
		return first ~= nil and next(set, first) == nil and first
	end
	local function absorb(merged, parts)
		merged.parts = parts
		for _, part in parts do
			for target in part.exits do
				into[target] -= 1
			end
			nodes[part.entry] = nil
		end
		for target in merged.exits do
			into[target] = (into[target] or 0) + 1
		end
		nodes[merged.entry] = merged
	end
	local function subset(set, allowed1, allowed2)
		for target in set do
			if target ~= allowed1 and target ~= allowed2 then
				return false
			end
		end
		return true
	end
	local function single(entryIndex, from)
		local node = nodes[entryIndex]
		return node and node ~= from and into[entryIndex] == 1 and node
	end

	local changed = true
	while changed do
		changed = false
		local order = {}
		for e in nodes do
			order[#order + 1] = e
		end
		table.sort(order)
		for _, e in order do
			local x = nodes[e]
			if x == nil then
				continue
			end
			local xfn = x.fn
			if x.exits[e] then
				-- A loop: x leads back to itself.
				local exits = clone(x.exits)
				exits[e] = nil
				local merged = { entry = e, exits = exits, canReturn = x.canReturn, depth = x.depth + 1, isLoop = true }
				local numeric = x.fornBody
				if numeric then
					local body = numeric.body
					merged.fn = numericLoopRegion(body.fn, body.canReturn, numeric.loopEnd, numeric.forn.straight, numeric.forn.loop)
				else
					merged.fn = function(s)
						local pc
						repeat
							pc = xfn(s)
						until pc ~= e
						return pc
					end
				end
				absorb(merged, { x })
				changed = true
				continue
			end
			if x.depth >= MAX_REGION_DEPTH then
				continue
			end
			local first = next(x.exits)
			local second = first and next(x.exits, first)
			if first and not second then
				-- One after the other.
				local y = single(first, x)
				if y and y.depth < MAX_REGION_DEPTH then
					local yfn, yEntry = y.fn, y.entry
					local merged = { entry = e, exits = clone(y.exits), canReturn = x.canReturn or y.canReturn, depth = math.max(x.depth, y.depth) + 1 }
					if x.canReturn then
						merged.fn = function(s)
							local pc = xfn(s)
							if pc ~= yEntry then
								return pc
							end
							return yfn(s)
						end
					else
						merged.fn = function(s)
							xfn(s)
							return yfn(s)
						end
					end
					if y.forn and y.forn.loop[4] == e then
						merged.fornBody = { body = x, forn = y.forn, loopEnd = yEntry }
					end
					absorb(merged, { x, y })
					changed = true
				end
			elseif first and second and next(x.exits, second) == nil then
				-- if/then, either way round, or if/then/else.
				local done = false
				for _, pair in { { first, second }, { second, first } } do
					local t, j = single(pair[1], x), pair[2]
					if t and t.depth < MAX_REGION_DEPTH and subset(t.exits, j, e) then
						local tfn, tEntry = t.fn, t.entry
						local exits = clone(t.exits)
						exits[j] = true
						local merged = { entry = e, exits = exits, canReturn = x.canReturn or t.canReturn, depth = math.max(x.depth, t.depth) + 1 }
						merged.fn = function(s)
							local pc = xfn(s)
							if pc == tEntry then
								return tfn(s)
							end
							return pc
						end
						absorb(merged, { x, t })
						changed, done = true, true
						break
					end
				end
				if not done then
					local t, f = single(first, x), single(second, x)
					local join = t and only(t.exits)
					if t and f and t.depth < MAX_REGION_DEPTH and f.depth < MAX_REGION_DEPTH
						and (next(t.exits) == nil or join) and subset(f.exits, join or only(f.exits), nil)
						and (join == nil or subset(f.exits, join, nil)) then
						local tfn, tEntry, ffn = t.fn, t.entry, f.fn
						local exits = clone(t.exits)
						for target in f.exits do
							exits[target] = true
						end
						local merged = { entry = e, exits = exits, canReturn = x.canReturn or t.canReturn or f.canReturn, depth = math.max(x.depth, t.depth, f.depth) + 1 }
						merged.fn = function(s)
							if xfn(s) == tEntry then
								return tfn(s)
							end
							return ffn(s)
						end
						if x.canReturn then
							local fEntry = f.entry
							merged.fn = function(s)
								local pc = xfn(s)
								if pc == tEntry then
									return tfn(s)
								elseif pc == fEntry then
									return ffn(s)
								end
								return pc
							end
						end
						absorb(merged, { x, t, f })
						changed = true
					end
				end
			end
		end
	end
	-- Only loops run as regions. Outside them, merging blocks would save
	-- little (each runs once per call) and cost a Luau stack frame per level
	-- around every call, so their blocks go back to the dispatch loop.
	local function install(node)
		if node.isLoop or node.parts == nil then
			blocks[node.entry] = node.fn
		else
			for _, part in node.parts do
				install(part)
			end
		end
	end
	for _, node in nodes do
		install(node)
	end
	return blocks
end

-- LOADN / LOADK followed by a comparison with the register it loaded
-- (`if i < 5`): one closure for both. Returns it and where it can go, or
-- nil when the next instruction is something else.
local function fuseCompare(code, j, resolve, a, value, sameLine)
	local insn = code[j]
	if insn == nil or not sameLine then
		return nil
	end
	local op = band(insn, 255)
	if op < OP.JUMPIFEQ or op > OP.JUMPIFNOTLT then
		return nil
	end
	local ja, other = band(rshift(insn, 8), 255), code[j + 1]
	local d = rshift(insn, 16)
	if d >= 0x8000 then
		d -= 0x10000
	end
	local target, fall = resolve(j + 1 + d), resolve(j + 2)
	local ra = a + R
	local reg
	local constRight = other == a and ja ~= a
	if constRight then
		reg = ja + R
	elseif ja == a and other ~= a then
		reg = other + R
	else
		return nil
	end
	local fn
	if op == OP.JUMPIFEQ then
		fn = function(s) s[ra] = value if s[reg] == value then return target end return fall end
	elseif op == OP.JUMPIFNOTEQ then
		fn = function(s) s[ra] = value if s[reg] == value then return fall end return target end
	elseif constRight then
		if op == OP.JUMPIFLE then
			fn = function(s) s[ra] = value if s[reg] <= value then return target end return fall end
		elseif op == OP.JUMPIFLT then
			fn = function(s) s[ra] = value if s[reg] < value then return target end return fall end
		elseif op == OP.JUMPIFNOTLE then
			fn = function(s) s[ra] = value if s[reg] <= value then return fall end return target end
		else
			fn = function(s) s[ra] = value if s[reg] < value then return fall end return target end
		end
	else
		if op == OP.JUMPIFLE then
			fn = function(s) s[ra] = value if value <= s[reg] then return target end return fall end
		elseif op == OP.JUMPIFLT then
			fn = function(s) s[ra] = value if value < s[reg] then return target end return fall end
		elseif op == OP.JUMPIFNOTLE then
			fn = function(s) s[ra] = value if value <= s[reg] then return fall end return target end
		else
			fn = function(s) s[ra] = value if value < s[reg] then return fall end return target end
		end
	end
	return fn, { target, fall }
end

local function siteName(p, i)
	local line = p.lines and p.lines[i]
	return p.chunk .. ":" .. (line or 0)
end

-- Builds the closures for proto p and returns them.
translate = function(p)
	local code, k, upMutable = p.code, p.k, p.upMutable
	local envIndex = p.nups + 1
	local n = #code
	local ops = create(n)
	local alias = {} -- instruction index -> where an instruction that does nothing leads
	local fixed = {} -- instruction index -> the one place it always goes next
	local successors = {} -- instruction index -> the places a branch can go next
	local numericLoops = {} -- FORNLOOP index -> { limit, step, index registers, loop start, exit }
	local calls = {} -- CALL (or NAMECALL + CALL) index -> { function register, argument count, result count, next, object register, method }

	-- Instructions that do nothing but lead somewhere else: markers for
	-- fast paths (the plain instructions after them do the same), and jumps.
	do
		local i = 1
		while i <= n do
			local insn = code[i]
			local op = band(insn, 255)
			local d = rshift(insn, 16)
			if d >= 0x8000 then
				d -= 0x10000
			end
			if op == OP.NOP or op == OP.BREAK or op == OP.COVERAGE or op == OP.PREPVARARGS
				or op == OP.FASTCALL or op == OP.FASTCALL1 or op == OP.FASTPCALL then
				alias[i] = i + 1
			elseif op == OP.FASTCALL2 or op == OP.FASTCALL2K or op == OP.FASTCALL3 then
				alias[i] = i + 2
			elseif op == OP.JUMP or op == OP.JUMPBACK then
				alias[i] = i + 1 + d
			elseif op == OP.JUMPX then
				alias[i] = i + 1 + (if band(insn, 0x80000000) ~= 0 then rshift(insn, 8) - 0x1000000 else rshift(insn, 8))
			elseif op == OP.CMPPROTO then
				-- Guards code the compiler inlined for one known function. Taking
				-- the "different function" path is always correct.
				alias[i] = i + 1 + d
			end
			i += if HAS_AUX[op] then 2 else 1
		end
	end
	-- Where control really goes when it reaches `index`.
	local function resolve(index)
		local steps = 0
		while alias[index] and steps < 1000 do
			index = alias[index]
			steps += 1
		end
		return index
	end

	-- Two instructions are fused into one closure only when they are on the
	-- same line, so that an error in either names the line native Luau would.
	local lines = p.lines
	local function sameLine(x, y)
		return lines == nil or lines[x] == lines[y]
	end
	-- If instruction j reads field `key` of register a (`a.b.c`, `t[i].x`):
	-- its target register, key and next index.
	local function fieldAfter(j, a, from)
		local insn = code[j]
		if insn and band(insn, 255) == OP.GETTABLEKS and band(rshift(insn, 16), 255) == a and sameLine(from, j) then
			local key = k[code[j + 1] + 1]
			if key == "getfenv" or key == "setfenv" then
				return nil -- read through adapt, by the instruction's own closure
			end
			return band(rshift(insn, 8), 255) + R, key, resolve(j + 2)
		end
		return nil
	end

	local i = 1
	while i <= n do
		local insn = code[i]
		local op = band(insn, 255)
		local a = band(rshift(insn, 8), 255)
		local b = band(rshift(insn, 16), 255)
		local c = rshift(insn, 24)
		local d = rshift(insn, 16)
		if d >= 0x8000 then
			d -= 0x10000
		end
		local aux = code[i + 1]
		local ra, rb, rc = a + R, b + R, c + R
		local length = if HAS_AUX[op] then 2 else 1
		local child = nil -- the function NEWCLOSURE / DUPCLOSURE makes
		if op == OP.NEWCLOSURE then
			child = p.protos[d + 1]
			length = 1 + child.nups
		elseif op == OP.DUPCLOSURE then
			child = k[d + 1]
			length = 1 + child.nups
		end
		local nxt = resolve(i + length) -- never reassigned: closures keep it as a plain value
		local fn
		local succ, fixedTo, ends = nil, nil, false -- where it can go next, for building blocks

		if alias[i] then
			-- handled above
		elseif op == OP.CAPTURE then
			fn = auxSlot -- consumed by NEWCLOSURE / DUPCLOSURE
		elseif op == OP.LOADNIL then
			fn = function(s) s[ra] = nil return nxt end
		elseif op == OP.LOADB then
			local value, target = b ~= 0, resolve(i + 1 + c)
			if c == 0 then
				fn = function(s) s[ra] = value return nxt end
			else
				fn = function(s) s[ra] = value return target end
				fixedTo = target
			end
		elseif op == OP.LOADN then
			fn, succ = fuseCompare(code, i + 1, resolve, a, d, sameLine(i, i + 1))
			if not fn then
				fn = function(s) s[ra] = d return nxt end
			end
		elseif op == OP.LOADK or op == OP.LOADKX then
			local value = if op == OP.LOADK then k[d + 1] else k[aux + 1]
			fn, succ = fuseCompare(code, i + length, resolve, a, value, sameLine(i, i + length))
			if not fn then
				fn = function(s) s[ra] = value return nxt end
			end
		elseif op == OP.MOVE then
			fn = function(s) s[ra] = s[rb] return nxt end
		elseif op == OP.GETGLOBAL then
			local key = k[aux + 1]
			if FENV_NAMES[key] then
				fn = function(s) s[ra] = adapt(key, s[1][envIndex][key]) return nxt end
			else
				fn = function(s) s[ra] = s[1][envIndex][key] return nxt end
			end
		elseif op == OP.SETGLOBAL then
			local key = k[aux + 1]
			fn = function(s) s[1][envIndex][key] = s[ra] return nxt end
		elseif op == OP.GETUPVAL then
			local index = b + 1
			local ra2, key2, after = fieldAfter(i + 1, a, i)
			if upMutable[index] then
				fn = function(s) local box = s[1][index] s[ra] = box[1][box[2]] return nxt end
			elseif ra2 then -- an upvalue's field: `Config.rate`
				fn = function(s) local v = s[1][index] s[ra] = v s[ra2] = v[key2] return after end
				fixedTo = after
			else
				fn = function(s) s[ra] = s[1][index] return nxt end
			end
		elseif op == OP.SETUPVAL then
			local index = b + 1
			if upMutable[index] then
				fn = function(s) local box = s[1][index] box[1][box[2]] = s[ra] return nxt end
			else
				fn = function(s) s[1][index] = s[ra] return nxt end
			end
		elseif op == OP.CLOSEUPVALS then
			fn = function(s)
				local open = s[4]
				if open then
					for index, box in open do
						if index >= ra then
							box[1] = { s[index] }
							box[2] = 1
							open[index] = nil
						end
					end
				end
				return nxt
			end
		elseif op == OP.GETIMPORT then
			local count = rshift(aux, 30)
			local k1 = k[band(rshift(aux, 20), 1023) + 1]
			local k2 = k[band(rshift(aux, 10), 1023) + 1]
			local k3 = k[band(aux, 1023) + 1]
			if FENV_NAMES[k1] then
				if count == 1 then
					fn = function(s) s[ra] = adapt(k1, s[1][envIndex][k1]) return nxt end
				elseif count == 2 then
					fn = function(s) s[ra] = adapt(k1, s[1][envIndex][k1])[k2] return nxt end
				else
					fn = function(s) s[ra] = adapt(k1, s[1][envIndex][k1])[k2][k3] return nxt end
				end
			elseif count == 1 then
				fn = function(s) s[ra] = s[1][envIndex][k1] return nxt end
			elseif count == 2 then
				fn = function(s) s[ra] = s[1][envIndex][k1][k2] return nxt end
			else
				fn = function(s) s[ra] = s[1][envIndex][k1][k2][k3] return nxt end
			end
		elseif op == OP.GETTABLE then
			local ra2, key2, after = fieldAfter(i + 1, a, i)
			if ra2 then -- `t[i].x`
				fn = function(s) local v = s[rb][s[rc]] s[ra] = v s[ra2] = v[key2] return after end
				fixedTo = after
			else
				fn = function(s) s[ra] = s[rb][s[rc]] return nxt end
			end
		elseif op == OP.SETTABLE then
			fn = function(s) s[rb][s[rc]] = s[ra] return nxt end
		elseif op == OP.GETTABLEKS or op == OP.GETUDATAKS then
			local key = k[(if op == OP.GETUDATAKS then band(aux, 0xffff) else aux) + 1]
			local ra2, key2, after = fieldAfter(i + 2, a, i)
			if FENV_NAMES[key] then
				-- env.getfenv, _G.debug: the stand-ins, as for the bare names.
				fn = function(s) s[ra] = adapt(key, s[rb][key]) return nxt end
			elseif ra2 then -- `a.b.c`
				fn = function(s) local v = s[rb][key] s[ra] = v s[ra2] = v[key2] return after end
				fixedTo = after
			else
				fn = function(s) s[ra] = s[rb][key] return nxt end
			end
		elseif op == OP.SETTABLEKS or op == OP.SETUDATAKS then
			local key = k[(if op == OP.SETUDATAKS then band(aux, 0xffff) else aux) + 1]
			fn = function(s) s[rb][key] = s[ra] return nxt end
		elseif op == OP.GETTABLEN then
			local key = c + 1
			fn = function(s) s[ra] = s[rb][key] return nxt end
		elseif op == OP.SETTABLEN then
			local key = c + 1
			fn = function(s) s[rb][key] = s[ra] return nxt end
		elseif op == OP.NEWCLOSURE or op == OP.DUPCLOSURE then
			local nups = child.nups
			local childEnv = nups + 1
			local childMutable = child.upMutable
			local kinds, sources, wrap = create(nups), create(nups), create(nups)
			local cacheable = op == OP.DUPCLOSURE
			for ui = 1, nups do
				local capture = code[i + ui]
				local kind, index = band(rshift(capture, 8), 255), band(rshift(capture, 16), 255)
				kinds[ui] = kind
				if kind == CAPTURE_UPVAL then
					sources[ui] = index + 1
					-- A plain upvalue of ours passed on to a box of the child.
					wrap[ui] = childMutable[ui] == true and not upMutable[index + 1]
				else
					sources[ui] = index + R
					wrap[ui] = kind == CAPTURE_VAL and childMutable[ui] == true
				end
				if childMutable[ui] then
					cacheable = false
				end
			end
			local function make(s)
				local parent = s[1]
				local cl = create(childEnv)
				cl[childEnv] = parent[envIndex]
				local f = newFunction(child, cl)
				s[ra] = f -- before the captures, which may include the function itself
				for ui = 1, nups do
					local kind, source = kinds[ui], sources[ui]
					local value
					if kind == CAPTURE_VAL then
						value = s[source]
					elseif kind == CAPTURE_UPVAL then
						value = parent[source]
					else
						local open = s[4]
						if not open then
							open = {}
							s[4] = open
						end
						value = open[source]
						if value == nil then
							value = { s, source }
							open[source] = value
						end
					end
					cl[ui] = if wrap[ui] then { { value }, 1 } else value
				end
				return f, cl
			end
			if not cacheable then
				fn = function(s) make(s) return nxt end
			elseif nups == 0 then
				-- Native Luau reuses such a closure while the environment is
				-- the same; so does this, so `f == g` answers the same.
				local lastFn, lastEnv = nil, nil
				fn = function(s)
					local env = s[1][envIndex]
					if lastFn and env == lastEnv then
						s[ra] = lastFn
					else
						lastFn, lastEnv = make(s), env
					end
					return nxt
				end
			else
				-- Reused while the environment and every captured value are the same.
				local lastFn, lastCl, lastEnv = nil, nil, nil
				fn = function(s)
					if lastFn and s[1][envIndex] == lastEnv then
						local parent, same = s[1], true
						for ui = 1, nups do
							local source = sources[ui]
							local value = if kinds[ui] == CAPTURE_VAL then s[source] else parent[source]
							if not rawequal(value, lastCl[ui]) then
								same = false
								break
							end
						end
						if same then
							s[ra] = lastFn
							return nxt
						end
					end
					lastFn, lastCl = make(s)
					lastEnv = s[1][envIndex]
					return nxt
				end
			end
		elseif op == OP.NAMECALL or op == OP.NAMECALLUDATA then
			local key = k[(if op == OP.NAMECALLUDATA then band(aux, 0xffff) else aux) + 1]
			local call = code[i + 2]
			local callOp = band(call, 255)
			if (callOp == OP.CALL or callOp == OP.CALLFB) and band(rshift(call, 8), 255) == a then
				local nargs = band(rshift(call, 16), 255) - 1
				local nres = rshift(call, 24) - 1
				local after = resolve(i + 2 + (if callOp == OP.CALLFB then 2 else 1))
				fn = makeMethodCall(ra, rb, key, nargs, nres, after)
				fixedTo = after
				calls[i] = { ra, nargs, nres, after, rb, key }
			else
					local a1 = ra + 1
				fn = function(s)
					local o = s[rb]
					local f = o[key]
					if f == nil then
						error(format("attempt to call missing method '%s' of %s", key, typeof(o)))
					end
					s[a1] = o
					s[ra] = f
					return nxt
				end
			end
		elseif op == OP.CALL or op == OP.CALLFB then
			if op == OP.CALLFB then
				end
			fn = makeCall(ra, b - 1, c - 1, nxt)
			calls[i] = { ra, b - 1, c - 1, nxt }
		elseif op == OP.RETURN then
			if b == 0 then
				fn = function() return -ra end
			else
				local last = ra + b - 2
				fn = function(s) s[3] = last return -ra end
			end
			ends = true
		elseif op == OP.JUMPIF then
			local target = resolve(i + 1 + d)
			fn = function(s) if s[ra] then return target end return nxt end
			succ = { target, nxt }
		elseif op == OP.JUMPIFNOT then
			local target = resolve(i + 1 + d)
			fn = function(s) if s[ra] then return nxt end return target end
			succ = { target, nxt }
		elseif op >= OP.JUMPIFEQ and op <= OP.JUMPIFNOTLT then
			local target, other = resolve(i + 1 + d), aux + R
			if op == OP.JUMPIFEQ then
				fn = function(s) if s[ra] == s[other] then return target end return nxt end
			elseif op == OP.JUMPIFLE then
				fn = function(s) if s[ra] <= s[other] then return target end return nxt end
			elseif op == OP.JUMPIFLT then
				fn = function(s) if s[ra] < s[other] then return target end return nxt end
			elseif op == OP.JUMPIFNOTEQ then
				fn = function(s) if s[ra] == s[other] then return nxt end return target end
			elseif op == OP.JUMPIFNOTLE then
				fn = function(s) if s[ra] <= s[other] then return nxt end return target end
			else
				fn = function(s) if s[ra] < s[other] then return nxt end return target end
			end
			succ = { target, nxt }
		elseif op == OP.JUMPXEQKNIL or op == OP.JUMPXEQKB or op == OP.JUMPXEQKN or op == OP.JUMPXEQKS then
			local target = resolve(i + 1 + d)
			local negate = band(aux, 0x80000000) ~= 0
			local value = if op == OP.JUMPXEQKNIL then nil
				elseif op == OP.JUMPXEQKB then band(aux, 1) == 1
				else k[band(aux, 0xffffff) + 1]
			if negate then
				fn = function(s) if s[ra] == value then return nxt end return target end
			else
				fn = function(s) if s[ra] == value then return target end return nxt end
			end
			succ = { target, nxt }
		elseif op == OP.ADD then
			fn = function(s) s[ra] = s[rb] + s[rc] return nxt end
		elseif op == OP.SUB then
			fn = function(s) s[ra] = s[rb] - s[rc] return nxt end
		elseif op == OP.MUL then
			fn = function(s) s[ra] = s[rb] * s[rc] return nxt end
		elseif op == OP.DIV then
			fn = function(s) s[ra] = s[rb] / s[rc] return nxt end
		elseif op == OP.MOD then
			fn = function(s) s[ra] = s[rb] % s[rc] return nxt end
		elseif op == OP.POW then
			fn = function(s) s[ra] = s[rb] ^ s[rc] return nxt end
		elseif op == OP.IDIV then
			fn = function(s) s[ra] = s[rb] // s[rc] return nxt end
		elseif op >= OP.ADDK and op <= OP.POWK or op == OP.IDIVK then
			local kc = k[c + 1]
			if op == OP.ADDK then
				fn = function(s) s[ra] = s[rb] + kc return nxt end
			elseif op == OP.SUBK then
				fn = function(s) s[ra] = s[rb] - kc return nxt end
			elseif op == OP.MULK then
				fn = function(s) s[ra] = s[rb] * kc return nxt end
			elseif op == OP.DIVK then
				fn = function(s) s[ra] = s[rb] / kc return nxt end
			elseif op == OP.MODK then
				fn = function(s) s[ra] = s[rb] % kc return nxt end
			elseif op == OP.POWK then
				fn = function(s) s[ra] = s[rb] ^ kc return nxt end
			else
				fn = function(s) s[ra] = s[rb] // kc return nxt end
			end
		elseif op == OP.SUBRK then
			local kb = k[b + 1]
			fn = function(s) s[ra] = kb - s[rc] return nxt end
		elseif op == OP.DIVRK then
			local kb = k[b + 1]
			fn = function(s) s[ra] = kb / s[rc] return nxt end
		elseif op == OP.AND then
			fn = function(s) s[ra] = s[rb] and s[rc] return nxt end
		elseif op == OP.OR then
			fn = function(s) s[ra] = s[rb] or s[rc] return nxt end
		elseif op == OP.ANDK then
			local kc = k[c + 1]
			fn = function(s) s[ra] = s[rb] and kc return nxt end
		elseif op == OP.ORK then
			local kc = k[c + 1]
			fn = function(s) s[ra] = s[rb] or kc return nxt end
		elseif op == OP.CONCAT then
			local count = c - b + 1
			if count == 2 then
				fn = function(s) s[ra] = s[rb] .. s[rc] return nxt end
			elseif count == 3 then
				local r2 = rb + 1
				fn = function(s) s[ra] = s[rb] .. s[r2] .. s[rc] return nxt end
			elseif count == 4 then
				local r2, r3 = rb + 1, rb + 2
				fn = function(s) s[ra] = s[rb] .. s[r2] .. s[r3] .. s[rc] return nxt end
			else
				fn = function(s)
					local value = s[rc]
					for r = rc - 1, rb, -1 do
						value = s[r] .. value
					end
					s[ra] = value
					return nxt
				end
			end
		elseif op == OP.NOT then
			fn = function(s) s[ra] = not s[rb] return nxt end
		elseif op == OP.MINUS then
			fn = function(s) s[ra] = -s[rb] return nxt end
		elseif op == OP.LENGTH then
			fn = function(s) s[ra] = #s[rb] return nxt end
		elseif op == OP.NEWTABLE then
			-- B is 0 or log2(hash size) + 1, AUX the array size. Sizes no
			-- compiler would ask for are not made in advance.
			if (aux > 0 or b > 0) and aux <= 65536 and b <= 17 then
				local template = sizedTable(aux, if b > 0 then 2 ^ (b - 1) else 0)
				fn = function(s) s[ra] = clone(template) return nxt end
			else
				fn = function(s) s[ra] = {} return nxt end
			end
		elseif op == OP.DUPTABLE then
			local template = k[d + 1]
			fn = function(s) s[ra] = clone(template) return nxt end
		elseif op == OP.SETLIST then
			local start = aux
			if c == 0 then
				fn = function(s) move(s, rb, s[3], start, s[ra]) return nxt end
			else
				local last = rb + c - 2
				fn = function(s) move(s, rb, last, start, s[ra]) return nxt end
			end
		elseif op == OP.FORNPREP then
			local rLimit, rStep, rIndex = ra, ra + 1, ra + 2
			local target = resolve(i + 1 + d)
			local function prepare(s)
				for _, field in { { rIndex, "initial value" }, { rLimit, "limit" }, { rStep, "step" } } do
					local value = s[field[1]]
					if type(value) ~= "number" then
						local number = if type(value) == "string" then tonumber(value) else nil
						if number == nil then
							error(format("invalid 'for' %s (number expected, got %s)", field[2], typeof(value)))
						end
						s[field[1]] = number
					end
				end
			end
			fn = function(s)
				local limit, step, index = s[rLimit], s[rStep], s[rIndex]
				if type(limit) ~= "number" or type(step) ~= "number" or type(index) ~= "number" then
					prepare(s)
					limit, step, index = s[rLimit], s[rStep], s[rIndex]
				end
				if step > 0 then
					if index <= limit then
						return nxt
					end
				elseif limit <= index then
					return nxt
				end
				return target
			end
			succ = { target, nxt }
		elseif op == OP.FORNLOOP then
			local rLimit, rStep, rIndex = ra, ra + 1, ra + 2
			local target = resolve(i + 1 + d)
			fn = function(s)
				local step = s[rStep]
				local index = s[rIndex] + step
				s[rIndex] = index
				if step > 0 then
					if index <= s[rLimit] then
						return target
					end
				elseif s[rLimit] <= index then
					return target
				end
				return nxt
			end
			succ = { target, nxt }
			numericLoops[i] = { rLimit, rStep, rIndex, target, nxt }
		elseif op == OP.FORGPREP or op == OP.FORGPREP_NEXT or op == OP.FORGPREP_INEXT then
			local target = resolve(i + 1 + d)
			local rState, rControl = ra + 1, ra + 2
			fn = function(s)
				local gen = s[ra]
				if type(gen) ~= "function" then
					local mt = getmetatable(gen)
					local iter = type(mt) == "table" and rawget(mt, "__iter")
					if iter then
						local f, state, control = iter(gen)
						if f == nil then
							error("attempt to call a nil value")
						end
						s[ra], s[rState], s[rControl] = f, state, control
					elseif type(mt) == "table" and rawget(mt, "__call") then
						-- called on each step
					elseif type(gen) == "table" then
						s[ra], s[rState], s[rControl] = next, gen, nil
					else
						error(format("attempt to iterate over a %s value", typeof(gen)))
					end
				end
				return target
			end
			fixedTo = target
		elseif op == OP.FORGLOOP then
			local target = resolve(i + 1 + d)
			local count = band(aux, 255)
			local rState, rControl, rVar = ra + 1, ra + 2, ra + 3
			local rVar2 = ra + 4
			if count == 1 then
				fn = function(s)
					local f = s[ra]
					CALLEE = f
					local v = f(s[rState], s[rControl])
					if v == nil then
						return nxt
					end
					s[rControl], s[rVar] = v, v
					return target
				end
			elseif count == 2 then
				fn = function(s)
					local f = s[ra]
					CALLEE = f
					local v, w = f(s[rState], s[rControl])
					if v == nil then
						return nxt
					end
					s[rControl], s[rVar], s[rVar2] = v, v, w
					return target
				end
			else
				fn = function(s)
					local f = s[ra]
					CALLEE = f
					placeN(s, rVar, count, f(s[rState], s[rControl]))
					local v = s[rVar]
					if v == nil then
						return nxt
					end
					s[rControl] = v
					return target
				end
			end
			succ = { target, nxt }
		elseif op == OP.GETVARARGS then
			if b == 0 then
				fn = function(s)
					local varargs = s[2]
					local count = varargs.n
					move(varargs, 1, count, ra, s)
					s[3] = ra + count - 1
					return nxt
				end
			elseif b == 2 then
				fn = function(s) s[ra] = s[2][1] return nxt end
			else
				local count = b - 1
				fn = function(s) move(s[2], 1, count, ra, s) return nxt end
			end
		else
			fn = unsupported(OP_NAMES[op + 1] or tostring(op))
		end

		if fn then
			ops[i] = fn
			SITES[fn] = siteName(p, i)
			if ends then
				-- leaves the function
			elseif succ then
				successors[i] = succ
			else
				fixed[i] = fixedTo or nxt
			end
		end
		if HAS_AUX[op] then
			ops[i + 1] = auxSlot
			i += 2
		else
			i += 1
		end
	end

	for index = 1, n do
		if ops[index] == nil then
			ops[index] = auxSlot
		end
	end
	local tick = p.tick
	local blocks = buildRegions(ops, n, resolve(1), fixed, successors, numericLoops, calls, tick)
	-- An index that only leads elsewhere runs what it leads to. A jump to
	-- itself (`while true do end`) keeps going round.
	for index in alias do
		local target = resolve(index)
		if not alias[target] then
			blocks[index] = blocks[target]
		elseif tick then
			blocks[index] = function()
				tick()
				return target
			end
		else
			blocks[index] = function()
				return target
			end
		end
	end
	local frame = create(p.maxStack + R, nil)
	frame[1], frame[2], frame[3], frame[4] = false, false, 0, false
	p.frame = frame
	p.ops = blocks
	return blocks
end

--------------------------------------------------------------------------------
-- 4. Environments and the public API
--------------------------------------------------------------------------------

local DEFAULT_GLOBALS = {
	-- Luau standard library
	assert = assert, error = adapt("error", error), getmetatable = getmetatable, ipairs = ipairs,
	next = next, pairs = pairs, pcall = pcall, print = print, rawequal = rawequal,
	rawget = rawget, rawlen = rawlen, rawset = rawset, select = select,
	setmetatable = setmetatable, tonumber = tonumber, tostring = tostring,
	type = type, typeof = typeof, unpack = unpack, xpcall = xpcall,
	newproxy = newproxy, gcinfo = gcinfo, _VERSION = _VERSION,
	bit32 = bit32, buffer = buffer, coroutine = coroutine, debug = adapt("debug", debug),
	math = math, os = os, string = string, table = table, utf8 = utf8, vector = vector,

	-- Roblox
	game = game, workspace = workspace, Game = Game, Workspace = Workspace,
	plugin = plugin, shared = shared, _G = _G, Enum = Enum, task = task,
	require = require, warn = warn, tick = tick, time = time, elapsedTime = elapsedTime,
	wait = wait, delay = delay, spawn = spawn, settings = settings, UserSettings = UserSettings,
	DebuggerManager = DebuggerManager, PluginManager = PluginManager, stats = stats,
	Instance = Instance, Vector2 = Vector2, Vector2int16 = Vector2int16,
	Vector3 = Vector3, Vector3int16 = Vector3int16, CFrame = CFrame, Color3 = Color3,
	ColorSequence = ColorSequence, ColorSequenceKeypoint = ColorSequenceKeypoint,
	NumberRange = NumberRange, NumberSequence = NumberSequence,
	NumberSequenceKeypoint = NumberSequenceKeypoint, UDim = UDim, UDim2 = UDim2,
	Rect = Rect, Region3 = Region3, Region3int16 = Region3int16, Ray = Ray,
	BrickColor = BrickColor, TweenInfo = TweenInfo, PhysicalProperties = PhysicalProperties,
	Random = Random, DateTime = DateTime, Faces = Faces, Axes = Axes,
	RaycastParams = RaycastParams, OverlapParams = OverlapParams, Font = Font,
	PathWaypoint = PathWaypoint, CatalogSearchParams = CatalogSearchParams,
	SharedTable = SharedTable, Content = Content, FloatCurveKey = FloatCurveKey,
	RotationCurveKey = RotationCurveKey, Path2DControlPoint = Path2DControlPoint,
	SecurityCapabilities = SecurityCapabilities,

	-- Script-aware stand-ins with no access to host environments (error and
	-- debug above are script-aware too, so `getfenv().debug` is `debug`).
	getfenv = getfenvStandIn(nil),
	setfenv = setfenvStandIn(nil),
}
-- Every script loaded without an environment reads through this one table,
-- so it is frozen and hidden: otherwise one script could replace `print`
-- for every script loaded after it.
table.freeze(DEFAULT_GLOBALS)

local function newDefaultEnvironment()
	return setmetatable({}, { __index = DEFAULT_GLOBALS, __metatable = "The metatable is locked" })
end

local LOAD_OPTIONS = { chunkName = "name", limiter = "limiter", maxBytecodeLength = "length" }

--[[
	LumenVM.load(bytecode, env?, chunkName?, options?) -> function | nil, errorMessage

	Loads Luau bytecode (a string) and returns the main function. Global
	reads and writes go to `env`; without one, the script gets its own
	table that reads the standard globals. `chunkName` names the script in
	error messages, as for loadstring: "=Name" gives `Name:3:`, anything
	else `[string "Name"]:3:`.

	`options` (which may also take chunkName's place) is a table of:
	  chunkName          as above
	  limiter            from LumenVM.newLimiter: stops the script when it
	                     runs too long or uses too much memory, or when the
	                     host cancels it
	  maxBytecodeLength  refuse bytecode longer than this many bytes
]]
function LumenVM.load(bytecode: string, env: { [any]: any }?, chunkName: (string | { [string]: any })?, options: { [string]: any }?)
	if type(bytecode) ~= "string" then
		return nil, "bytecode must be a string, got " .. typeof(bytecode)
	end
	local name, opts, limitState, err = readOptions(chunkName, options, LOAD_OPTIONS)
	if err then
		return nil, err
	end
	local chunk = chunkId(name or "LumenVM")
	local maxLength = opts and opts.maxBytecodeLength
	if maxLength and #bytecode > maxLength then
		return nil, format("%s: bytecode is longer than the limit of %d bytes", chunk, maxLength)
	end
	local tick, done
	if limitState then
		tick = newTick(limitState)
		done = function(...)
			return reraise(limitState, finish(...))
		end
	end
	local ok, main, compileError = pcall(function()
		local main, compileError = readBytecode(bytecode, chunk, tick, done)
		if main and not main.ops then
			translate(main) -- now, so that a problem in it is a load error
		end
		return main, compileError
	end)
	if not ok then
		local message = tostring(main)
		if find(message, "out of bounds", 1, true) then
			message = "truncated bytecode"
		elseif find(message, "stack overflow", 1, true) then
			message = "nested too deeply"
		end
		-- Not "LumenVM:123: ...": the position is this module's.
		local prefix = MODULE_SOURCE .. ":"
		if sub(message, 1, #prefix) == prefix then
			message = string.gsub(sub(message, #prefix + 1), "^%d+: ", "")
		end
		return nil, chunk .. ": invalid bytecode: " .. message
	elseif main == nil then
		return nil, compileError
	end
	local cl = { adoptEnvironment(env or newDefaultEnvironment()) }
	return newFunction(main, cl)
end

--[[
	LumenVM.newLimiter(options?) -> limiter

	Makes a limiter for LumenVM.load's options. The same as Lumen.newLimiter
	(see Lumen.luau), and a limiter from either works with both.
]]
LumenVM.newLimiter = newLimiter

--[[
	LumenVM.getfenv(fn) -> environment
	LumenVM.setfenv(fn, env) -> fn

	Read or replace the environment of a function from a loaded script.
]]
function LumenVM.getfenv(fn)
	if not isScriptFunction(fn) then
		error("bad argument #1 to 'getfenv' (function from a LumenVM script expected)", 2)
	end
	return fn(ENV_SENTINEL)
end

function LumenVM.setfenv(fn, env)
	if not isScriptFunction(fn) then
		error("bad argument #1 to 'setfenv' (function from a LumenVM script expected)", 2)
	elseif type(env) ~= "table" then
		error("bad argument #2 to 'setfenv' (table expected, got " .. typeof(env) .. ")", 2)
	end
	fn(ENV_SENTINEL, env)
	return fn
end

-- Frozen, so that code given the module cannot replace its functions for
-- everyone else.
return table.freeze(setmetatable(LumenVM, {
	__call = function(_, bytecode, env, chunkName, options)
		return LumenVM.load(bytecode, env, chunkName, options)
	end,
}))
