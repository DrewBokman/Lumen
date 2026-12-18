-- Makes dist/, every module ready to use, from the files in src/:
--   dist/lumen/Lumen.luau       src/Lumen.luau
--   dist/lumen/LumenLite.luau   src/Lumen.luau without Lumen's bytecode
--   dist/luau/LumenLuau.luau    src/Lumen.luau's lexer and parser, then
--                               src/LuauBytecode.luau, with src/LumenVM.luau
--                               inside to run the bytecode
--   dist/luau/LumenVM.luau      src/LumenVM.luau
-- Lumen.luau and LumenVM.luau each have a line `--#include Sandbox.luau`,
-- which becomes src/Sandbox.luau: the sandbox code both engines share.
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tools/build
--
-- In Lumen.luau, lines between `--#if FULL` and `--#end` are left out of
-- LumenLite.luau, and LITE_TEXT below rewrites the documentation that
-- mentions bytecode. Each of those must match exactly, or the build stops,
-- so the two files cannot drift apart silently.

local fs = require("@lune/fs")

-- Documentation in Lumen.luau and its LumenLite.luau version.
local LITE_TEXT = {
	{
		"\tLumen\n\t=====\n",
		"\tLumen Lite\n\t==========\n\tThe same compiler as Lumen.luau, without the bytecode encoder and decoder.\n\tUse it when you never save or send bytecode.\n\n",
	},
	{
		"\t  3. Bytecode  syntax tree <-> a compact binary string (optional). Save it,\n"
			.. "\t                               or send it to a client, and load it later\n"
			.. "\t                               without parsing the source again.\n"
			.. "\t  4. Compiler  syntax tree  -> a tree of plain Luau closures.\n",
		"\t  3. Compiler  syntax tree  -> a tree of plain Luau closures.\n",
	},
	{
		"\n\t  -- Bytecode: compile on the server, run on a client.\n"
			.. "\t  local bytecode = Lumen.toBytecode(source, \"ClientCode\")  -- server\n"
			.. "\t  remote:FireClient(player, bytecode)\n"
			.. "\t  local fn, err = Lumen(bytecode, env)                     -- client\n"
			.. "\n"
			.. "\t  -- Or explicitly:\n"
			.. "\t  local proto, err = Lumen.fromBytecode(bytecode)\n",
		"",
	},
	{ "-- 6. Public API", "-- 5. Public API" },
	{
		"\tLumen.load(protoOrBytecode, env?, options?) -> function | nil, errorMessage\n\n\tTurns a proto or a bytecode string into a function you can call.\n",
		"\tLumen.load(proto, env?, options?) -> function | nil, errorMessage\n\n\tTurns a proto from Lumen.compile into a function you can call.\n",
	},
	{ "\t  maxBytecodeLength  refuse bytecode longer than this many bytes\n", "" },
	{ "function Lumen.load(protoOrBytecode, env", "function Lumen.load(proto, env" },
	{
		"\tLumen(sourceOrBytecode, env?, chunkName?, options?) -> function | nil, errorMessage\n\n"
			.. "\tCompiles and loads in one step, like the built-in loadstring. Bytecode\n"
			.. "\tstrings from Lumen.toBytecode are recognised and loaded directly.\n"
			.. "\t`options` (which may also take chunkName's place) is a table of\n"
			.. "\tchunkName, limiter, maxSourceLength and maxBytecodeLength, as for\n"
			.. "\tLumen.compile and Lumen.load.\n",
		"\tLumen(source, env?, chunkName?, options?) -> function | nil, errorMessage\n\n"
			.. "\tCompiles and loads in one step, like the built-in loadstring.\n"
			.. "\t`options` (which may also take chunkName's place) is a table of\n"
			.. "\tchunkName, limiter and maxSourceLength, as for Lumen.compile and\n"
			.. "\tLumen.load.\n",
	},
	{ "\tLumen.run(sourceOrBytecode, env?, ...)", "\tLumen.run(source, env?, ...)" },
}

local function makeLite(source: string): string
	-- Drop the bytecode-only lines.
	local kept, skipping = {}, false
	local lineNumber = 0
	for line in string.gmatch(source, "([^\n]*)\n") do
		lineNumber += 1
		local marker = string.match(line, "^%s*%-%-#(%a+)")
		if marker == "if" then
			assert(not skipping, `nested --#if FULL at line {lineNumber}`)
			assert(string.find(line, "^%s*%-%-#if FULL"), `unknown condition at line {lineNumber}`)
			skipping = true
		elseif marker == "end" then
			assert(skipping, `--#end without --#if FULL at line {lineNumber}`)
			skipping = false
		elseif marker ~= nil then
			error(`unknown marker --#{marker} at line {lineNumber}`)
		elseif not skipping then
			table.insert(kept, line)
		end
	end
	assert(not skipping, "--#if FULL without --#end")
	local lite = table.concat(kept, "\n") .. "\n"

	-- Rewrite the documentation.
	for _, pair in LITE_TEXT do
		local from, to = pair[1], pair[2]
		local first = string.find(lite, from, 1, true)
		assert(first, "LumenLite text not found in Lumen.luau: " .. string.sub(from, 1, 60))
		assert(not string.find(lite, from, first + 1, true), "LumenLite text found twice: " .. string.sub(from, 1, 60))
		lite = string.sub(lite, 1, first - 1) .. to .. string.sub(lite, first + #from)
	end

	-- Nothing about bytecode may be left.
	for _, word in { "Bytecode", "isBytecode", "encode(", "decode(" } do
		assert(not string.find(lite, word, 1, true), "LumenLite.luau still mentions " .. word)
	end
	return lite
end

-- LumenLuau.luau: Lumen's lexer, parser and Luau bytecode compiler with
-- LumenVM.luau's runtime. Scripts compile to real Luau bytecode, which
-- LumenVM runs; Lumen's closure compiler and own bytecode are left out.
local LUAU_DOC = [[
--!optimize 2
--[=[
	LumenLuau
	=========
	Generated by tools/build.luau from src/Lumen.luau, src/LuauBytecode.luau,
	src/LumenVM.luau and src/Sandbox.luau: edit those.

	A loadstring that compiles to real Luau bytecode. Source goes through
	Lumen's lexer and parser, then becomes Luau bytecode (the format of
	Luau's own compiler), which LumenVM's runtime runs. The bytecode can be
	saved or sent and loaded later without parsing again, and it is the
	same format native Luau loads.

	Lumen.luau runs scripts faster (its closures are built from the syntax
	tree); this build is for when you want Luau bytecode.

	Usage
	-----
	  local LumenLuau = require(path.to.LumenLuau)

	  local fn, err = LumenLuau("print('hi')")              -- like loadstring
	  local fn, err = LumenLuau(source, env, "MyScript")

	  local bytecode, err = LumenLuau.compile(source, "MyScript") -- Luau bytecode
	  local fn, err = LumenLuau.load(bytecode, env, "MyScript")   -- or LumenLuau(bytecode, env, "MyScript")

	  local result = LumenLuau.run(source, env)            -- throws on a syntax error
	  LumenLuau.setfenv(fn, newEnv)
	  local current = LumenLuau.getfenv(fn)
]=]
]]

local LUAU_API = [[
--------------------------------------------------------------------------------
-- LumenVM (from LumenVM.luau)
--------------------------------------------------------------------------------

local LumenVM = (function()
%s
end)()

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

local LumenLuau = {}

-- Luau bytecode starts with its version (3 to 14), or 0 for a compile error.
-- Versions 9, 10 and 13 are tab, newline and carriage return, which source
-- can start with: they count only when the string is not valid UTF-8 text.
local function isLuauBytecode(value)
	if type(value) ~= "string" then
		return false
	end
	local first = byte(value, 1)
	if first == nil or first > 14 or first == 1 or first == 2 then
		return false
	elseif first == 9 or first == 10 or first == 13 then
		return utf8.len(value) == nil
	end
	return true
end

--[=[
	LumenLuau.compile(source, chunkName?, options?) -> bytecode | nil, errorMessage

	Compiles `source` to Luau bytecode. On a syntax error it returns nil and
	a message such as `[string "MyScript"]:3: Expected 'end' (to close 'function' at line 1), got <eof>`.
	`options` (which may also take chunkName's place) is a table of:
	  optimizationLevel  0, 1 (the default) or 2. 0 turns off constant
	                     folding, imports and shared closures; 2 compiles as 1.
	  debugLevel         0, 1 (the default) or 2. 0 leaves out line numbers
	                     and function names; 2 compiles as 1.
	  bytecodeVersion    6 (the default) or 14, which luau-compile writes now.
	  maxSourceLength    refuse source longer than this many bytes.
	  chunkName          the chunk name, when options take its place.
	Other keys are ignored, so the options of LumenLuau.loadstring can be
	passed here too.
]=]
function LumenLuau.compile(source: string, chunkName: (string | { [string]: any })?, options: { [string]: any }?)
	if type(source) ~= "string" then
		return nil, "source must be a string, got " .. type(source)
	end
	if type(chunkName) == "table" then
		chunkName, options = nil, chunkName
	end
	if options ~= nil then
		if type(options) ~= "table" then
			return nil, "options must be a table, got " .. type(options)
		end
		for _, name in { "optimizationLevel", "debugLevel" } do
			local level = options[name]
			if level ~= nil and level ~= 0 and level ~= 1 and level ~= 2 then
				return nil, name .. " must be 0, 1 or 2"
			end
		end
		if options.bytecodeVersion ~= nil and options.bytecodeVersion ~= 6 and options.bytecodeVersion ~= 14 then
			return nil, "bytecodeVersion must be 6 or 14"
		end
		local maxLength = options.maxSourceLength
		if maxLength ~= nil and not (type(maxLength) == "number" and maxLength >= 1 and math.floor(maxLength) == maxLength) then
			return nil, "maxSourceLength must be a positive integer"
		end
		if chunkName == nil and options.chunkName ~= nil then
			if type(options.chunkName) ~= "string" then
				return nil, "chunkName must be a string, got " .. typeof(options.chunkName)
			end
			chunkName = options.chunkName
		end
	end
	local chunk = chunkId((chunkName or source) :: string)
	local maxLength = options and options.maxSourceLength
	if maxLength and #source > maxLength then
		return nil, format("%%s: source is longer than the limit of %%d bytes", chunk, maxLength)
	end
	local ok, tree = pcall(parse, source, chunk)
	if not ok then
		return nil, tostring(tree)
	end
	local compiled, bytecode = pcall(compileLuau, tree, chunk, options)
	if not compiled then
		return nil, tostring(bytecode)
	end
	return bytecode
end
LumenLuau.toBytecode = LumenLuau.compile

--[=[
	LumenLuau.load(bytecode, env?, chunkName?, options?) -> function | nil, errorMessage

	Loads Luau bytecode (from LumenLuau.compile or Luau's own compiler).
	Global reads and writes go to `env`; without one, the script gets its own
	table that reads the standard globals. `options` (which may also take
	chunkName's place) are those of LumenVM.load: chunkName, limiter (from
	LumenLuau.newLimiter) and maxBytecodeLength.
]=]
function LumenLuau.load(bytecode: string, env: { [any]: any }?, chunkName: any, options: { [string]: any }?)
	return LumenVM.load(bytecode, env, chunkName, options)
end

local LOADSTRING_OPTIONS = {
	chunkName = true, limiter = true, maxSourceLength = true, maxBytecodeLength = true,
	optimizationLevel = true, debugLevel = true, bytecodeVersion = true,
}

--[=[
	LumenLuau(sourceOrBytecode, env?, chunkName?, options?) -> function | nil, errorMessage

	Compiles and loads in one step, like the built-in loadstring. Luau
	bytecode is recognised and loaded directly. `options` (which may also
	take chunkName's place) are those of LumenLuau.compile and
	LumenLuau.load together.
]=]
function LumenLuau.loadstring(source: string, env: { [any]: any }?, chunkName: any, options: { [string]: any }?)
	if type(chunkName) == "table" and options == nil then
		chunkName, options = nil, chunkName
	end
	local loadOptions = nil
	if options ~= nil then
		if type(options) ~= "table" then
			return nil, "options must be a table, got " .. typeof(options)
		end
		for key in options do
			if not LOADSTRING_OPTIONS[key] then
				return nil, "unknown option " .. tostring(key)
			end
		end
		if chunkName == nil then
			chunkName = options.chunkName
		end
		loadOptions = { limiter = options.limiter, maxBytecodeLength = options.maxBytecodeLength }
	end
	if isLuauBytecode(source) then
		return LumenVM.load(source, env, chunkName, loadOptions)
	end
	local bytecode, err = LumenLuau.compile(source, chunkName, options)
	if not bytecode then
		return nil, err
	end
	return LumenVM.load(bytecode, env, chunkName or source, loadOptions)
end

--[=[
	LumenLuau.run(sourceOrBytecode, env?, ...) -> ...

	Compiles, loads and calls in one step; raises the error if the source does
	not compile.
]=]
function LumenLuau.run(source: string, env: { [any]: any }?, ...)
	local fn, err = LumenLuau.loadstring(source, env)
	if not fn then
		error(err, 2)
	end
	return fn(...)
end

LumenLuau.getfenv = LumenVM.getfenv
LumenLuau.setfenv = LumenVM.setfenv
-- A limiter for the options of LumenLuau.load and loadstring (see LumenVM).
LumenLuau.newLimiter = LumenVM.newLimiter

-- Frozen, so that code given the module cannot replace its functions for
-- everyone else.
return table.freeze(setmetatable(LumenLuau, {
	__call = function(_, source, env, chunkName, options)
		return LumenLuau.loadstring(source, env, chunkName, options)
	end,
}))
]]

local function sectionStart(source, heading)
	local at = string.find(source, "\n%-%-%-%-%-%-%-%-[%-]*\n" .. heading)
	assert(at, "section not found in Lumen.luau: " .. heading)
	return at + 1
end

local function makeLuau(source: string, compiler: string, vmSource: string): string
	-- The header's local definitions, after its documentation.
	local docEnd = select(2, string.find(source, "\n]]\n", 1, true))
	assert(docEnd, "Lumen.luau's documentation block not found")
	local header = string.sub(source, docEnd + 1, sectionStart(source, "%-%- 1%. Lexer") - 1)
	local frontEnd = string.sub(source, sectionStart(source, "%-%- 1%. Lexer"), sectionStart(source, "%-%- 3%. Compiler") - 1)
	-- LuauBytecode.luau, after its opening comment.
	compiler = string.sub(compiler, (assert(string.find(compiler, "\n%-%-%-%-%-%-%-%-"), "LuauBytecode.luau: no section line")) + 1)
	local chunkStart = string.find(source, "\n-- The name error messages use for a chunk", 1, true)
	local chunkEnd = string.find(source, "\nend\n", chunkStart, true)
	assert(chunkStart and chunkEnd, "chunkId not found in Lumen.luau")
	local chunk = string.sub(source, chunkStart + 1, chunkEnd + 4)
	local vm = string.gsub(vmSource, "^%-%-!optimize 2\n", "")
	vm = string.gsub(vm, "\n", "\n\t")
	return LUAU_DOC .. header .. frontEnd .. compiler .. "\n" .. chunk .. "\n" .. string.format(LUAU_API, "\t" .. vm)
end

-- src/Sandbox.luau, after its opening comment, in place of the one line
-- `--#include Sandbox.luau`.
local sandbox = fs.readFile("src/Sandbox.luau")
local _, headerEnd = string.find(sandbox, "\n%-%-%-%-%-%-%-%-[%-]*\n")
assert(headerEnd, "Sandbox.luau: no section line")
sandbox = string.sub(sandbox, headerEnd + 1)

local function include(source: string, name: string): string
	local marker = "\n--#include Sandbox.luau\n"
	local at = string.find(source, marker, 1, true)
	assert(at, name .. ": no --#include Sandbox.luau line")
	assert(not string.find(source, marker, at + 1, true), name .. ": --#include Sandbox.luau twice")
	assert(select(2, string.gsub(source, "%-%-#include", "")) == 1, name .. ": an --#include other than Sandbox.luau")
	return string.sub(source, 1, at) .. sandbox .. string.sub(source, at + #marker)
end

local full = include(fs.readFile("src/Lumen.luau"), "Lumen.luau")
local vmSource = include(fs.readFile("src/LumenVM.luau"), "LumenVM.luau")
local compiler = fs.readFile("src/LuauBytecode.luau")

local function write(path, contents)
	local folder = string.match(path, "^(.*)/")
	if not fs.isDir(folder) then
		fs.writeDir(folder)
	end
	-- Roblox compiles a module to native code only when it says --!native.
	-- Every function gets it: marking just some with @native would leave
	-- the rest of the module interpreted under the luau CLI and Lune.
	assert(string.sub(contents, 1, 14) == "--!optimize 2\n", path .. ": expected --!optimize 2 first")
	contents = "--!native\n" .. contents
	fs.writeFile(path, contents)
	print(("%-28s %6d lines"):format(path, select(2, string.gsub(contents, "\n", ""))))
end

write("dist/lumen/Lumen.luau", full)
write("dist/lumen/LumenLite.luau", makeLite(full))
write("dist/luau/LumenLuau.luau", makeLuau(full, compiler, vmSource))
write("dist/luau/LumenVM.luau", vmSource)
