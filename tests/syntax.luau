-- Syntax test: Luau syntax that Lune's own Luau cannot compile yet (if
-- local, while local, export, ...) and the exact errors the newer syntax
-- gives. tests/syntax-cases.luau holds each snippet with what the luau CLI
-- gives for it, since tests/cases.luau gets its expected results from
-- Lune's Luau. Every build must give the same:
--   Lumen      from source and from bytecode
--   LumenLite  from source
--   LumenLuau  from source and from its Luau bytecode (run by LumenVM)
--   LumenLuau's Luau bytecode run by native Luau
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/syntax
-- With a luau CLI (github.com/luau-lang/luau releases), check the recorded
-- results against it, or record them again after changing the snippets:
--   lune run tests/syntax --luau path/to/luau [--record]
--
-- `--classes` runs tests/class-cases.luau instead: user-defined classes,
-- which the luau CLI has behind two flags (this passes them). Native Luau
-- is left out: it cannot run what LumenLuau compiles classes to.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local Lumen = require("../dist/lumen/Lumen")
local LumenLite = require("../dist/lumen/LumenLite")
local LumenLuau = require("../dist/luau/LumenLuau")

local luauBin, record, classes = nil, false, false
do
	local i = 1
	while i <= #process.args do
		local arg = process.args[i]
		if arg == "--luau" then
			luauBin = process.args[i + 1]
			i += 1
		elseif arg == "--record" then
			record = true
		elseif arg == "--classes" then
			classes = true
		else
			error("unknown argument " .. arg)
		end
		i += 1
	end
	assert(luauBin or not record, "--record needs --luau")
end

local CASES_FILE = if classes then "tests/class-cases.luau" else "tests/syntax-cases.luau"
local CASES = if classes then require("./class-cases") else require("./syntax-cases")
local CLI_FLAGS = if classes then { "--fflags=DebugLuauUserDefinedClasses=true,DebugLuauUserDefinedClassesRuntime=true" } else {}

-- A script's results as one line; the luau CLI runs the same code.
local SHOW = [==[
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
		return "{" .. table.concat(out, ",") .. (if table.isfrozen(value) then "} (frozen)" else "}")
	elseif type(value) == "number" then
		return string.format("%.14g", value)
	elseif type(value) == "string" then
		return (string.gsub(value, "\n", "\\n"))
	elseif type(value) == "function" then
		return "function"
	end
	return tostring(value)
end
local function show(fn, err)
	if not fn then
		return "load error: " .. string.gsub(tostring(err), "\n", "\\n")
	end
	local results = table.pack(pcall(fn))
	local out = {}
	for i = 1, results.n do
		out[i] = serialize(results[i])
	end
	return table.concat(out, " | ")
end
]==]
local show = luau.load(SHOW .. "return show")()

local function longString(s)
	local eq = "="
	while string.find(s .. "]", "]" .. eq .. "]", 1, true) do
		eq ..= "="
	end
	return "[" .. eq .. "[" .. s .. "]" .. eq .. "]"
end

if luauBin then
	-- Every snippet in one CLI process, loaded by its own loadstring.
	local parts = { SHOW, "local SNIPPETS = {" }
	for _, case in CASES do
		table.insert(parts, longString(case[1]) .. ",")
	end
	table.insert(parts, "}")
	table.insert(parts, 'for i, src in SNIPPETS do print("@" .. i .. "@" .. show(loadstring(src, "=t"))) end')
	local wrapper = (process.env.TMPDIR or "/tmp") .. "/lumen-syntax-test.luau"
	fs.writeFile(wrapper, table.concat(parts, "\n"))
	local cliArgs = table.clone(CLI_FLAGS)
	table.insert(cliArgs, wrapper)
	local result = process.exec(luauBin, cliArgs)
	fs.removeFile(wrapper)
	local native = {}
	for i, line in string.gmatch(result.stdout, "@(%d+)@([^\n]*)") do
		native[tonumber(i)] = line
	end
	local differ = 0
	for i, case in CASES do
		if native[i] ~= case[2] then
			differ += 1
			if not record then
				print(("RECORDED RESULT DIFFERS case %d\n  luau CLI: %s\n  recorded: %s"):format(i, tostring(native[i]), case[2]))
			end
			case[2] = native[i] or "<no result>"
		end
	end
	if record then
		local out = {
			"-- Snippets for tests/syntax.luau, each with what the luau CLI gives for it",
			"-- (loadstring with chunk name \"=t\"). Recorded by",
			"--   lune run tests/syntax --luau path/to/luau --record" .. (if classes then " --classes" else ""),
			"return {",
		}
		for _, case in CASES do
			local known = if case[3] then ",\n\t\t" .. longString(case[3]) else ""
			table.insert(out, "\t{\n\t\t" .. longString(case[1]) .. ",\n\t\t" .. longString(case[2]) .. known .. ",\n\t},")
		end
		table.insert(out, "}\n")
		fs.writeFile(CASES_FILE, table.concat(out, "\n"))
		print(("recorded %d results (%d changed)"):format(#CASES, differ))
		process.exit(0)
	end
	print(("luau CLI: %d/%d recorded results agree"):format(#CASES - differ, #CASES))
	if differ > 0 then
		process.exit(1)
	end
end

-- A script's globals. `load` is the build's own loadstring, for snippets
-- that compile more code.
local function env(load)
	local globals = setmetatable({}, { __index = getfenv() })
	if load then
		globals.loadstring = function(source, chunkName)
			return load(source, globals, chunkName)
		end
	end
	return globals
end

local function luauFromBytecode(source, globals, chunkName)
	local bytecode, err = LumenLuau.compile(source, chunkName)
	if not bytecode then
		return nil, err
	end
	return LumenLuau(bytecode, globals, chunkName)
end

local function fromBytecode(source, globals, chunkName)
	local bytecode, err = Lumen.toBytecode(source, chunkName)
	if not bytecode then
		return nil, err
	end
	return Lumen(bytecode, globals)
end

local builds = {
	{ "Lumen", "source", function(src) return Lumen(src, env(Lumen), "=t") end },
	{ "Lumen", "bytecode", function(src) return fromBytecode(src, env(fromBytecode), "=t") end },
	{ "LumenLite", "source", function(src) return LumenLite(src, env(LumenLite), "=t") end },
	{ "LumenLuau", "source", function(src) return LumenLuau(src, env(LumenLuau), "=t") end },
	{ "LumenLuau", "bytecode", function(src) return luauFromBytecode(src, env(luauFromBytecode), "=t") end },
	{ "Native Luau", "LumenLuau", function(src)
		local bytecode, err = LumenLuau.compile(src, "=t")
		if not bytecode then
			return nil, err
		end
		return luau.load(bytecode, { debugName = "t", environment = env() })
	end },
	{ "Native Luau", "LumenLuau14", function(src)
		local bytecode, err = LumenLuau.compile(src, "=t", { bytecodeVersion = 14 })
		if not bytecode then
			return nil, err
		end
		return luau.load(bytecode, { debugName = "t", environment = env() })
	end },
}
if classes then
	-- Native Luau cannot run what LumenLuau compiles classes to.
	builds[7] = nil
	builds[6] = nil
end

local anyFailed = false
for _, build in builds do
	local passed, failed = 0, {}
	for i, case in CASES do
		local got = show(build[3](case[1]))
		-- A third string is what LumenLuau gives where it is known to differ.
		local expected = if build[1] == "LumenLuau" and case[3] then case[3] else case[2]
		if got == expected then
			passed += 1
		else
			anyFailed = true
			table.insert(failed, i)
			print(("FAIL case %d (%s, %s)\n  expected: %s\n  got:      %s"):format(i, build[1], build[2], expected, got))
		end
	end
	local failedList = if #failed > 0 then "  failed: " .. table.concat(failed, ", ") else ""
	print(("%-12s %-9s %d/%d passed%s"):format(build[1], build[2], passed, #CASES, failedList))
end
if anyFailed then
	process.exit(1)
end
