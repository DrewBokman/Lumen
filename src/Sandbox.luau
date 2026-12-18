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
