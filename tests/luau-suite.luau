-- Runs Luau's own conformance suite (tests/conformance/*.luau in the Luau
-- repository) natively and through every Lumen module, and prints a table
-- of what passes.
--
--   lune run tests/luau-suite [--luau PATH] [--compile PATH] [--tests DIR]
--                             [--only NAME] [--jobs N] [--timeout SECONDS] [--keep]
--
-- Defaults: --luau from LUAU_BIN, --compile from LUAU_COMPILE or the
-- `luau-compile` next to --luau, --tests from LUAU_TESTS. Nothing is
-- downloaded; point it at a Luau checkout and its release binaries.
-- --keep leaves the generated wrappers in $TMPDIR/lumen-luau-suite, to rerun
-- one by hand with `luau <wrapper>` while looking into a failure.
--
-- Each test runs in its own `luau` CLI process, so every module sees the same
-- C globals the CLI gives native code (loadstring, collectgarbage, ...). The
-- columns:
--   native     the file run directly by the `luau` CLI. It passes when the CLI
--              exits cleanly (the CLI cannot show the returned "OK"), and
--              fails some tests the others pass, as the CLI's `_G` is the
--              read-only global table.
--   native*    the same wrapper the modules use, but loading the source with
--              the CLI's own loadstring: the control. Where native* fails,
--              the test needs something the CLI does not have (most often a
--              C function that only Luau's C++ test runner registers, see
--              tests/Conformance.test.cpp), so a module failing there is
--              not Lumen's fault: the note column says "harness-only".
--   Lumen, LumenLite, LumenLuau   compiling the source
--   VM -O1, VM -O2   LumenVM running bytecode from the official luau-compile
--
-- It is not part of CI: the suite and the binaries come from outside this
-- repository and change with every Luau release.

local fs = require("@lune/fs")
local process = require("@lune/process")
local task = require("@lune/task")

local MARKER = "@@LUMEN_LUAU_SUITE@@"

local luauBin = process.env.LUAU_BIN
local compileBin = process.env.LUAU_COMPILE
local testsDir = process.env.LUAU_TESTS
local only, jobs, timeout, keep = nil, 4, 60, false
do
	local i = 1
	while i <= #process.args do
		local arg, value = process.args[i], process.args[i + 1]
		if arg == "--keep" then
			keep = true
			i -= 1
		elseif value == nil then
			error(arg .. " takes a value")
		elseif arg == "--luau" then
			luauBin = value
		elseif arg == "--compile" then
			compileBin = value
		elseif arg == "--tests" then
			testsDir = value
		elseif arg == "--only" then
			only = value
		elseif arg == "--jobs" then
			jobs = assert(tonumber(value), "--jobs takes a number")
		elseif arg == "--timeout" then
			timeout = assert(tonumber(value), "--timeout takes a number")
		else
			error("unknown argument " .. arg)
		end
		i += 2
	end
end
assert(luauBin, "give the luau CLI with --luau or LUAU_BIN")
assert(testsDir, "give the conformance folder with --tests or LUAU_TESTS")
compileBin = compileBin or (string.match(luauBin, "^(.*[/\\])") or "") .. "luau-compile"
testsDir = string.gsub(testsDir, "[/\\]$", "")

-- The wrappers and module copies go in one scratch folder: the CLI resolves
-- `require("./Lumen")` next to the wrapper, and has no absolute requires.
local workDir = (process.env.TMPDIR or "/tmp") .. "/lumen-luau-suite"
if fs.isDir(workDir) then
	fs.removeDir(workDir)
end
fs.writeDir(workDir)
local MODULES = { "dist/lumen/Lumen.luau", "dist/lumen/LumenLite.luau", "dist/luau/LumenLuau.luau", "dist/luau/LumenVM.luau" }
for _, path in MODULES do
	fs.writeFile(workDir .. "/" .. string.match(path, "[^/]+$"), fs.readFile(path))
end

local COLUMNS = {
	{ key = "native", title = "native" },
	{ key = "control", title = "native*" },
	{ key = "lumen", title = "Lumen" },
	{ key = "lite", title = "LumenLite" },
	{ key = "luau", title = "LumenLuau" },
	{ key = "vm1", title = "VM -O1" },
	{ key = "vm2", title = "VM -O2" },
}

-- How each wrapper turns the test into a function. `source`, `bytecode`,
-- `env` and `chunk` are locals of the wrapper. Tests call loadstring
-- themselves; the compiling modules replace it with their own so that those
-- chunks run through the module too. Like the built-in, it gives the chunk
-- the running thread's environment, which a test can change with
-- setfenv(0, ...). LumenVM has no compiler, so its tests keep the CLI's
-- loadstring.
local function compiling(module)
	return table.concat({
		'local Module = require("./' .. module .. '")',
		"local fn, err = Module.loadstring(source, env, chunk)",
		"env.loadstring = function(text, name)",
		"\treturn Module.loadstring(text, getfenv(0), name)",
		"end",
	}, "\n")
end
local LOADERS = {
	control = "local fn, err = loadstring(source, chunk)",
	lumen = compiling("Lumen"),
	lite = compiling("LumenLite"),
	luau = compiling("LumenLuau"),
	vm1 = 'local fn, err = require("./LumenVM").load(bytecode, env, chunk)',
	vm2 = 'local fn, err = require("./LumenVM").load(bytecode, env, chunk)',
}

-- A long string never needs escapes, which keeps a 100 KB test readable in
-- the wrapper; the bracket level is picked so the source cannot close it,
-- also by ending in "]" or "]=". A carriage return would be read back as a
-- newline, so such sources (and bytecode, which is binary) are escaped byte
-- by byte instead.
local function quote(text)
	if not string.find(text, "[\r\0]") then
		local level = 0
		while
			string.find(text, "]" .. string.rep("=", level) .. "]", 1, true)
			or string.sub(text, -(level + 1)) == "]" .. string.rep("=", level)
		do
			level += 1
		end
		local equals = string.rep("=", level)
		-- The newline after the opening bracket is dropped by the lexer.
		return "[" .. equals .. "[\n" .. text .. "]" .. equals .. "]"
	end
	return '"' .. string.gsub(text, "[^%w ]", function(char)
		return string.format("\\%03d", string.byte(char))
	end) .. '"'
end

-- Mirrors what Luau's C++ test runner gives a test: the CLI's writable
-- global table for this thread (over the read-only real one), `_G` naming
-- that table, `maxcstack` (LUAI_MAXCSTACK, which it sets for every test) and
-- "=name" as the chunk name. A table of our own would not do: chunks from the
-- CLI's loadstring see the thread's globals, and tests compare `_G` with
-- getfenv(0). The test runs on its own coroutine so that a stray yield is
-- reported instead of stopping the CLI.
local function wrapperFor(name, key, source, bytecode)
	return table.concat({
		"local source = " .. quote(source),
		"local bytecode = " .. (bytecode and quote(bytecode) or "nil"),
		"local chunk = " .. string.format("%q", "=" .. name),
		"local env = getfenv(0)",
		"env._G = env",
		"env.maxcstack = 8000",
		LOADERS[key],
		"local function report(status, message)",
		"\tmessage = string.match(tostring(message), '^[^\\n]*')",
		"\tprint('\\n" .. MARKER .. " ' .. status .. ' ' .. message)",
		"end",
		"if not fn then",
		"\treport('FAIL', 'load: ' .. tostring(err))",
		"else",
		"\tlocal co = coroutine.create(fn)",
		"\tlocal ok, result = coroutine.resume(co)",
		"\tif not ok then",
		"\t\treport('FAIL', result)",
		"\telseif coroutine.status(co) ~= 'dead' then",
		"\t\treport('FAIL', 'yielded at the top level')",
		"\telseif result ~= 'OK' then",
		"\t\treport('FAIL', 'returned ' .. tostring(result))",
		"\telse",
		"\t\treport('PASS', '')",
		"\tend",
		"end",
		"",
	}, "\n")
end

-- Runs a program, stopping it after `timeout` seconds so one hanging test
-- does not hold up the run.
local function runProcess(program, args, cwd)
	local child = process.create(program, args, { cwd = cwd })
	local timedOut = false
	local timer = task.delay(timeout, function()
		timedOut = true
		child:kill()
	end)
	local out = child.stdout:readToEnd()
	local err = child.stderr:readToEnd()
	local status = child:status()
	task.cancel(timer)
	return out, err, status, timedOut
end

local function firstLine(text)
	for line in string.gmatch(text, "[^\n]+") do
		if string.find(line, "%S") then
			return line
		end
	end
	return ""
end

local function runNative(name)
	local out, err, status, timedOut = runProcess(luauBin, { name }, testsDir)
	if timedOut then
		return { pass = false, message = "timeout" }
	elseif status.ok then
		return { pass = true, message = "" }
	end
	return { pass = false, message = firstLine(err ~= "" and err or out) }
end

local function runWrapped(name, key, source)
	local bytecode = nil
	if key == "vm1" or key == "vm2" then
		local level = key == "vm1" and "-O1" or "-O2"
		local result = process.exec(compileBin, { "--binary", level, testsDir .. "/" .. name })
		if not result.ok then
			return { pass = false, message = "luau-compile: " .. firstLine(result.stderr .. result.stdout) }
		end
		bytecode = result.stdout
	end
	local wrapper = workDir .. "/" .. key .. "_" .. name
	fs.writeFile(wrapper, wrapperFor(name, key, source, bytecode))
	local out, err, _, timedOut = runProcess(luauBin, { wrapper }, workDir)
	if not keep then
		fs.removeFile(wrapper)
	end
	if timedOut then
		return { pass = false, message = "timeout" }
	end
	local status, message = string.match(out, MARKER .. " (%u+) ([^\n]*)")
	if status == nil then
		-- The CLI itself stopped: a crash, or an error the coroutine could
		-- not catch.
		return { pass = false, message = "crashed: " .. firstLine(err ~= "" and err or string.sub(out, -300)) }
	end
	return { pass = status == "PASS", message = message }
end

local names = {}
for _, entry in fs.readDir(testsDir) do
	if string.match(entry, "%.luau$") and (only == nil or string.find(entry, only, 1, true)) then
		table.insert(names, entry)
	end
end
table.sort(names)
assert(#names > 0, "no .luau files in " .. testsDir)

-- One queue of (test, column) runs shared by `jobs` workers: the slow
-- modules on the slow tests would otherwise leave workers idle.
local results, queue = {}, {}
for _, name in names do
	results[name] = {}
	for _, column in COLUMNS do
		table.insert(queue, { name = name, key = column.key })
	end
end
local total, done, running = #queue, 0, 0
local sources = {}
for _ = 1, math.min(jobs, #queue) do
	running += 1
	task.spawn(function()
		while #queue > 0 do
			local item = table.remove(queue, 1)
			local result
			if item.key == "native" then
				result = runNative(item.name)
			else
				sources[item.name] = sources[item.name] or fs.readFile(testsDir .. "/" .. item.name)
				result = runWrapped(item.name, item.key, sources[item.name])
			end
			results[item.name][item.key] = result
			done += 1
			if done % 50 == 0 then
				print(("%d/%d"):format(done, total))
			end
		end
		running -= 1
	end)
end
while running > 0 do
	task.wait(0.2)
end

--------------------------------------------------------------------------------
-- Report
--------------------------------------------------------------------------------

local width = 0
for _, name in names do
	width = math.max(width, #name)
end
local header = { string.format("%-" .. width .. "s", "test") }
for _, column in COLUMNS do
	table.insert(header, string.format("%-9s", column.title))
end
table.insert(header, "note")
print("\n" .. table.concat(header, " "))

local passes, blamed = {}, {}
for _, name in names do
	local row = { string.format("%-" .. width .. "s", name) }
	local controlPasses = results[name].control.pass
	for _, column in COLUMNS do
		local result = results[name][column.key]
		passes[column.key] = (passes[column.key] or 0) + (result.pass and 1 or 0)
		table.insert(row, string.format("%-9s", result.pass and "PASS" or "FAIL"))
		-- A module failure counts against Lumen only where the control passes.
		if not result.pass and controlPasses and column.key ~= "native" and column.key ~= "control" then
			table.insert(blamed, { name = name, column = column.title, message = result.message })
		end
	end
	table.insert(row, if controlPasses then "" else "harness-only")
	print((string.gsub(table.concat(row, " "), "%s+$", "")))
end

local totals = { string.format("%-" .. width .. "s", "passed") }
for _, column in COLUMNS do
	table.insert(totals, string.format("%-9s", ("%d/%d"):format(passes[column.key], #names)))
end
print(table.concat(totals, " "))

print("\nFirst error line of every failure:")
for _, name in names do
	for _, column in COLUMNS do
		local result = results[name][column.key]
		if not result.pass then
			print(("  %-" .. width .. "s %-9s %s"):format(name, column.title, string.sub(result.message, 1, 200)))
		end
	end
end

print(("\n%d module failures where the control (native*) passes."):format(#blamed))
for _, item in blamed do
	print(("  %-" .. width .. "s %-9s %s"):format(item.name, item.column, string.sub(item.message, 1, 200)))
end
process.exit(if #blamed > 0 then 1 else 0)
