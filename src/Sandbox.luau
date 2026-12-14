--[[
	Sandbox
	=======
	The stand-ins scripts get for getfenv, setfenv, error, debug.traceback
	and debug.info, and the code that hands them out. Shared by Lumen.luau
	and LumenVM.luau: tools/build.luau puts this file where each has the
	line `--#include Sandbox.luau`. Edit it here, once.

	It counts on the engine defining these first, which is where the two
	engines differ (they lay out the Luau stack differently):

	  info, MODULE_SOURCE, format, find, sub, unpack
	  frameKind(fn)         a number for this module's own functions,
	                        KIND_ENTRY for a script function, else its source
	  isScriptFunction(fn)
	  frameAtLevel(level)   the function at a script stack level, and whether
	                        it is a script function
	  collectFrames(limit, thread?, start?), findFrame(level)
	  ENV_SENTINEL, INFO_SENTINEL, DEAD_FRAMES, lastErrorLine
]]
--------------------------------------------------------------------------------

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

-- Environments that hold the built-ins themselves (read as `_G.getfenv`,
-- or by walking the table) get the stand-ins in their place.
local function adoptEnvironment(env)
	if type(env) ~= "table" or table.isfrozen(env) then
		return env
	end
	for name in FENV_NAMES do
		local value = rawget(env, name)
		if value ~= nil then
			local standIn = adapt(name, value)
			if standIn ~= value then
				rawset(env, name, standIn)
			end
		end
	end
	return env
end
