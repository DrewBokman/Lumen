-- Lumen: debug.traceback, debug.info and error(message, level) check.
--
-- Paste all of this into the Roblox Studio command bar (View > Command Bar)
-- and press Enter. Put the Lumen (and/or LumenLite) ModuleScript anywhere in
-- the game first. The same test script runs natively (loadstring) and in each
-- Lumen module found, and every result is printed with PASS or FAIL.

local TEST = [==[
local out = {}

local function show(...)
	local t = table.pack(...)
	for i = 1, t.n do
		t[i] = tostring(t[i])
	end
	return table.concat(t, ", ")
end

local function add(label, ...)
	out[#out + 1] = { label, show(...) }
end

-- Keeps the message line and this script's own lines of a traceback (the
-- frames below the script belong to whatever ran it).
local function mine(traceback, hasMessage)
	if type(traceback) ~= "string" then
		return traceback
	end
	local keep, first = {}, true
	for line in string.gmatch(traceback, "[^\n]+") do
		if (first and hasMessage) or string.sub(line, 1, 15) == '[string "Test"]' then
			keep[#keep + 1] = line
		end
		first = false
	end
	return table.concat(keep, " / ")
end

---------------------------------------------------------------- error(message, level)

local function raise(level)
	error("boom", level)
end
local function callRaise(level)
	raise(level)
end

add("error, level 1", pcall(raise, 1))
add("error, level 2", pcall(callRaise, 2))
add("error, level 3", pcall(function()
	callRaise(3)
end))
add("error, level 0", pcall(raise, 0))
add("error, level 1.9", pcall(raise, 1.9))
add("error, level past the stack", pcall(raise, 50))
add("error, no level", pcall(function()
	error("plain")
end))
add("error, number message", pcall(function()
	error(42)
end))
add("error, table message", type(select(2, pcall(error, {}))))
add("error, no message", pcall(error))
add("error, nested pcall", pcall(function()
	local ok, message = pcall(callRaise, 2)
	error("outer: " .. message, 1)
end))

---------------------------------------------------------------- debug.info with levels

local function here()
	return debug.info(1, "sln")
end
add("info, level 1", here())

local function who()
	return debug.info(2, "sln")
end
local function caller()
	local a, b, c = who()
	return a, b, c
end
add("info, level 2", caller())
add("info, main chunk", debug.info(1, "sl"))
add("info, level 0", debug.info(0, "sln"))
add("info, from pcall", pcall(function()
	return debug.info(2, "sln")
end))
add("info, past the stack", select("#", debug.info(100, "l")))
add("info, f at level 1", debug.info(1, "f") ~= nil)
add("info, in coroutine", coroutine.wrap(function()
	return debug.info(1, "l"), select("#", debug.info(2, "l"))
end)())

---------------------------------------------------------------- debug.info on functions

local function named(a, b) end
local anonymous = function(...) end
local t = { field = function() end }
function t.dotted(a) end
function t:method(a, ...) end

add("info, local function", debug.info(named, "sln"))
add("info, arity", debug.info(named, "a"))
add("info, anonymous", debug.info(anonymous, "na"))
add("info, table field", debug.info(t.field, "n"))
add("info, dotted", debug.info(t.dotted, "n"))
add("info, method", debug.info(t.method, "na"))
add("info, f", debug.info(named, "f") == named)
add("info, print", debug.info(print, "sln"))
add("info, error", debug.info(error, "sn"))
add("info, debug.traceback", debug.info(debug.traceback, "sn"))
add("info, debug.info", debug.info(debug.info, "sna"))

add("info, bad option", pcall(debug.info, 1, "ll"))
add("info, negative level", pcall(debug.info, -1, "l"))
add("info, bad target", pcall(debug.info, "x", "l"))
add("info, missing options", pcall(debug.info, 1))

---------------------------------------------------------------- debug.traceback

local function tb()
	return debug.traceback("here")
end
local function tb2()
	local s = tb()
	return s
end
add("traceback", mine(tb2(), true))
add("traceback, level 2", mine((function()
	return debug.traceback("level two", 2)
end)(), true))
add("traceback, no message", mine(debug.traceback(), false))
add("traceback, number message", mine(debug.traceback(7), true))
add("traceback, past the stack", (string.gsub(debug.traceback("far", 50), "\n", " / ")))
add("traceback, table message", pcall(debug.traceback, {}))
add("traceback, as xpcall handler", mine(select(2, xpcall(function()
	local x = nil
	return x.y
end, debug.traceback)), true))
add("traceback, inside a handler", select(2, xpcall(function()
	error("handled")
end, function(message)
	return mine(debug.traceback(message, 2), true)
end)))
add("traceback, in coroutine", coroutine.wrap(function()
	return mine(debug.traceback("co"), true)
end)())
local sorted
table.sort({ 3, 1, 2 }, function(a, b)
	sorted = mine(debug.traceback("sort"), true)
	return a < b
end)
add("traceback, in sort callback", sorted)

return out
]==]

-- Finds the Lumen modules in the game.
local modules = {}
for _, item in game:GetDescendants() do
	if item:IsA("ModuleScript") and (item.Name == "Lumen" or item.Name == "LumenLite") then
		table.insert(modules, item)
	end
end
if #modules == 0 then
	error("No ModuleScript named Lumen or LumenLite in the game")
end

local function run(fn)
	local ok, result = pcall(fn)
	if not ok then
		return nil, tostring(result)
	end
	return result
end

local native, nativeError
if loadstring then
	local fn, err = loadstring(TEST, "Test")
	if fn then
		native, nativeError = run(fn)
	else
		nativeError = err
	end
else
	nativeError = "loadstring is not available here"
end
if not native then
	warn("Native run failed (" .. tostring(nativeError) .. "): showing Lumen's results only")
end

for _, module in modules do
	local Lumen = require(module)
	local fn, err = Lumen(TEST, nil, "Test")
	local results, runError
	if fn then
		results, runError = run(fn)
	else
		runError = err
	end
	print(("==== %s (%s) ===="):format(module.Name, module:GetFullName()))
	if not results then
		warn("Lumen run failed: " .. tostring(runError))
		continue
	end
	local passed, failed = 0, 0
	for i, entry in results do
		local label, got = entry[1], entry[2]
		local expected = native and native[i] and native[i][2]
		if expected == nil then
			print(("  ----  %s: %s"):format(label, got))
		elseif got == expected then
			passed += 1
			print(("  PASS  %s: %s"):format(label, got))
		else
			failed += 1
			warn(("  FAIL  %s\n        native: %s\n        lumen:  %s"):format(label, expected, got))
		end
	end
	if native then
		print(("%s: %d passed, %d failed, out of %d"):format(module.Name, passed, failed, #results))
	end
end
