--!native
--!optimize 2
--[[
	Lumen
	=====
	A Luau compiler and runner written in Luau: a readable, faster replacement
	for Yueliang + FiOne.

	It understands Lua 5.1 plus modern Luau syntax:
	  * compound assignment      x += 1, s ..= "!", n //= 2
	  * continue                 for i = 1, 10 do if i % 2 == 0 then continue end end
	  * if-expressions           local x = if a then b else c
	  * floor division           7 // 2
	  * string interpolation     `Hello {name}, you have {#items} items`
	  * type annotations         local x: number = 1, function f<T>(a: T): T, x :: any
	  * type declarations        type Point = { x: number }, export type ...
	  * function attributes      @native function f() end
	  * generalized iteration    for k, v in someTable do
	  * number literals          0xFF, 0b1010, 1_000_000
	  * string escapes           \x41  \u{1F600}  \z

	How it works
	------------
	  1. Lexer     source text  -> tokens
	  2. Parser    tokens       -> syntax tree. It also decides, for each name,
	                               whether it is a local, an upvalue or a global.
	  3. Bytecode  syntax tree <-> a compact binary string (optional). Save it,
	                               or send it to a client, and load it later
	                               without parsing the source again.
	  4. Compiler  syntax tree  -> a tree of plain Luau closures.

	Running the script just calls those closures. Unlike FiOne, there is no
	loop that decodes every instruction at run time. That is where most of
	the speed comes from.

	Usage
	-----
	  local Lumen = require(path.to.Lumen)

	  -- Same shape as the built-in loadstring:
	  local fn, err = Lumen("print('hi')")
	  if fn then fn() else warn(err) end

	  -- With your own environment and a name used in error messages:
	  local fn, err = Lumen(source, { print = print, game = game }, "MyScript")

	  -- Parse once, run many times with different environments:
	  local proto, err = Lumen.compile(source, "MyScript")
	  local a = Lumen.load(proto, envA)
	  local b = Lumen.load(proto, envB)

	  -- Bytecode: compile on the server, run on a client.
	  local bytecode = Lumen.toBytecode(source, "ClientCode")  -- server
	  remote:FireClient(player, bytecode)
	  local fn, err = Lumen(bytecode, env)                     -- client

	  -- Or explicitly:
	  local proto, err = Lumen.fromBytecode(bytecode)

	Environments
	------------
	If you pass no environment, the script gets a fresh table whose missing
	keys fall back to the standard library and the Roblox globals (game,
	workspace, Instance, task, ...). Globals the script sets stay in its own
	table and never leak into yours or another script's: the shared fallback
	table is frozen and the metatable is locked. `_G` and `shared` are the
	host's, shared on purpose as in Roblox.

	Limits
	------
	  * getfenv/setfenv work on the script's own functions and levels. With
	    no environment passed, they cannot reach the host's environments.
	  * Runtime errors name the script's line (`[string "MyScript"]:12: attempt to ...`):
	    the line of the operator, call, index or statement that failed.
	  * Recursion goes about 10,000 calls deep (native Luau: about 20,000).
	  * Types are read and thrown away, exactly as Roblox does when it runs
	    a script: type checking only happens in the editor.
]]

local Lumen = {}

-- Every global this module reads after it has loaded, read once here. A
-- module can share its environment with other code (in Lune, with the
-- script that required it), and a script that gets hold of the real
-- getfenv or setfenv could change that environment. These locals keep
-- Lumen, its sandbox and its limits working whatever happens to it later.
-- (tests/isolation.luau checks that no function here reads a global.)
local type, typeof, error, pcall, xpcall, select, tostring, tonumber =
	type, typeof, error, pcall, xpcall, select, tostring, tonumber
local rawget, rawset, rawequal, rawlen, next, pairs, ipairs, assert =
	rawget, rawset, rawequal, rawlen, next, pairs, ipairs, assert
local setmetatable, getmetatable, gcinfo = setmetatable, getmetatable, gcinfo
local string, table, math, coroutine, os, debug, buffer, bit32, utf8 =
	string, table, math, coroutine, os, debug, buffer, bit32, utf8

local byte, sub, find, gsub, char, format = string.byte, string.sub, string.find, string.gsub, string.char, string.format
local concat = table.concat
local match = string.match
local unpack = table.unpack or unpack
local pack = table.pack or function(...)
	return { n = select("#", ...), ... }
end
local clone = table.clone
local clear = table.clear
local create = table.create or function()
	return {}
end
local floor = math.floor

--------------------------------------------------------------------------------
-- 1. Lexer
--------------------------------------------------------------------------------

local KEYWORDS = {}
for word in string.gmatch(
	"and break do else elseif end false for function if in local nil not or repeat return then true until while",
	"%S+"
) do
	KEYWORDS[word] = true
end

local SYMBOLS3 = { ["..."] = true, ["..="] = true, ["//="] = true }
local SYMBOLS2 = {}
for symbol in string.gmatch("== ~= <= >= .. // += -= *= /= %= ^= -> ::", "%S+") do
	SYMBOLS2[symbol] = true
end
local SYMBOLS1 = {}
for symbol in string.gmatch("+-*/%^#<>=(){}[];:,.?|&@", ".") do
	SYMBOLS1[symbol] = true
end

local ESCAPES = {
	n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v",
	["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["`"] = "`", ["{"] = "{", ["\n"] = "\n",
}

local function utf8Char(code)
	if utf8 then
		return utf8.char(code)
	end
	if code < 0x80 then
		return char(code)
	elseif code < 0x800 then
		return char(0xC0 + floor(code / 64), 0x80 + code % 64)
	elseif code < 0x10000 then
		return char(0xE0 + floor(code / 4096), 0x80 + floor(code / 64) % 64, 0x80 + code % 64)
	end
	return char(0xF0 + floor(code / 262144), 0x80 + floor(code / 4096) % 64, 0x80 + floor(code / 64) % 64, 0x80 + code % 64)
end

-- Splits Luau source code into tokens, read the way Luau's lexer reads them.
-- Returns parallel arrays: token kinds, values, line numbers and where each
-- token starts in src; and where each line starts. A kind is "name",
-- "number", "string", "eof", a piece of an interpolated string
-- ("interpSimple" for one with no expressions, or "interpBegin",
-- "interpMid", "interpEnd"), "attribute" (@name; its value is the name) or
-- the keyword or symbol itself (for example "local", "+=" or "@["). Text
-- Luau's lexer cannot read becomes a token its parser reports when it meets
-- it: a number with no value (malformed), a string with no value (a
-- malformed escape sequence), "broken" (an unfinished string),
-- "brokenComment", "doubleBrace" ('{{' in an interpolated string),
-- "unicode" (a character outside ASCII, its value what Luau calls it) or any
-- other character itself.
local function lex(src: string)
	local kinds, values, lines, offsets = {}, {}, {}, {}
	local lineStarts = { 1 } -- where each line starts, unless inside a token
	local count = 0
	local pos, line = 1, 1

	-- Tracks what each open '{' belongs to, so that a '}' can tell whether it
	-- closes a table or an `{expression}` inside an interpolated string.
	local braces = {}

	local function push(kind, value, atLine, start)
		count += 1
		kinds[count] = kind
		values[count] = value
		lines[count] = atLine or line
		offsets[count] = start or pos
	end

	-- Moves pos to `to`, counting the lines passed.
	local function advance(to)
		local _, newlines = gsub(sub(src, pos, to - 1), "\n", "")
		line += newlines
		pos = to
	end

	-- Reads [[...]] or [==[...]==] starting at `start` (the first '[').
	-- Returns the contents, false if the string never ends, or nil if there
	-- is no long bracket there.
	local function readLong(start)
		local _, openEnd, equals = find(src, "^%[(=*)%[", start)
		if not openEnd then
			return nil
		end
		local closeStart, closeEnd = find(src, "]" .. equals .. "]", openEnd + 1, true)
		if not closeStart then
			advance(#src + 1)
			return false
		end
		local text = sub(src, openEnd + 1, closeStart - 1)
		advance(closeEnd + 1)
		-- A newline straight after the opening bracket is not part of the string.
		if byte(text, 1) == 13 then
			text = sub(text, byte(text, 2) == 10 and 3 or 2)
		elseif byte(text, 1) == 10 then
			text = sub(text, 2)
		end
		return text
	end

	-- The escape sequence whose letter or digit is at `at` (just after a
	-- backslash), as Luau decodes it: its value and where it ends (just
	-- after), or nil if it is malformed.
	local function escape(at)
		local e = sub(src, at, at)
		local simple = ESCAPES[e]
		if simple then
			if e == "\n" then
				line += 1
			end
			return simple, at + 1
		elseif e == "\r" then
			if byte(src, at + 1) == 10 then
				line += 1
				return "\n", at + 2
			end
			return "\n", at + 1
		elseif e == "z" then
			local _, spaceEnd, space = find(src, "^([ \t\r\n\v\f]*)", at + 1)
			if find(space, "\n", 1, true) then
				local _, newlines = gsub(space, "\n", "")
				line += newlines
			end
			return "", spaceEnd + 1
		elseif e == "x" then
			local hex = match(src, "^%x%x", at + 1)
			if hex then
				return char(tonumber(hex, 16)), at + 3
			end
			return nil
		elseif e == "u" then
			local digits = match(src, "^{(%x*)}", at + 1)
			if not digits or #digits == 0 or #digits > 16 then
				return nil
			end
			local code = 0
			for i = 1, #digits do
				code = (code * 16 + tonumber(sub(digits, i, i), 16)) % 4294967296 -- as a 32-bit number
			end
			if code >= 0x110000 then
				return nil
			end
			return utf8Char(code), at + #digits + 3
		elseif find(e, "^%d") then
			local digits = match(src, "^%d%d?%d?", at)
			local value = tonumber(digits)
			if value > 255 then
				return nil
			end
			return char(value), at + #digits
		elseif e == "" then
			return nil
		end
		return e, at + 1 -- Luau keeps the character of an escape it does not know: "\(" is "("
	end

	-- Reads a quoted string body from `start` up to one of the characters in
	-- `stopClass` (a pattern class with '\\', '\r' and '\n' in it). Returns
	-- the value (nil if an escape sequence is malformed) and the stop byte,
	-- and leaves pos just
	-- after the stop character. At the end of a line or of the source the
	-- string is unfinished: then the stop byte is nil and pos is left there.
	local function readQuoted(start, stopClass, interpolated)
		local parts, n = {}, 0
		local p = start
		local good = true
		while true do
			local s = find(src, stopClass, p)
			if not s then
				pos = #src + 1
				return nil
			end
			local c = byte(src, s)
			n += 1
			parts[n] = sub(src, p, s - 1)
			if c == 10 or c == 13 then
				pos = s
				return nil
			elseif c ~= 92 then -- not a backslash: we reached the stop character
				pos = s + 1
				if n == 1 then
					return parts[1], c -- no escape sequences: as written
				end
				return if good then concat(parts, "", 1, n) else nil, c
			end
			n += 1
			local d = byte(src, s + 1)
			if d and d >= 48 and d <= 57 then -- \ddd, the most common escape: decoded here
				local _, digitsEnd, digits = find(src, "^(%d%d?%d?)", s + 1)
				local code = tonumber(digits)
				if code <= 255 then
					parts[n] = char(code)
					p = digitsEnd + 1
					continue
				end
			end
			local value, after = escape(s + 1)
			if value then
				parts[n] = value
				p = after
			else
				good = false
				-- Read on as Luau's lexer does: the character after the
				-- backslash belongs to the string, whatever it is.
				local e = byte(src, s + 1)
				if e == nil then
					p = s + 1
				elseif e == 10 then
					line += 1
					p = s + 2
				elseif interpolated and e == 117 and byte(src, s + 2) == 123 then -- \u{
					p = s + 3
				else
					p = s + 2
				end
			end
		end
	end

	-- Reads one piece of an interpolated string, starting just after the '`'
	-- (isFirst) or the '}' that closed an expression, at `tokenStart`.
	local function readInterpolated(start, isFirst, startLine, tokenStart)
		local text, stop = readQuoted(start, "[\\`{\r\n]", true)
		if stop == nil then
			push("broken", braces[#braces] == "interpolation", startLine, tokenStart)
		elseif stop == 96 then -- '`': the string ends here
			push(isFirst and "interpSimple" or "interpEnd", text, startLine, tokenStart)
		elseif byte(src, pos) == 123 then -- '{{'
			braces[#braces + 1] = "interpolation"
			push("doubleBrace", nil, startLine, tokenStart)
			pos += 1
		else -- '{': an expression follows
			push(isFirst and "interpBegin" or "interpMid", text, startLine, tokenStart)
			braces[#braces + 1] = "interpolation"
		end
	end

	-- As Luau reads a number: digits, '.' and '_', then an optional exponent
	-- mark and sign, then any letters, digits and '_'. Every '_' is dropped
	-- (even in or after the exponent) before the text is converted. A number
	-- that does not convert has no value: Luau's parser reports it.
	local function readNumber()
		local _, e = find(src, "^[%d%._]*", pos)
		if find(src, "^[eE]", e + 1) then
			e += 1
			if find(src, "^[%+%-]", e + 1) then
				e += 1
			end
		end
		_, e = find(src, "^[%w_]*", e + 1)
		local text = sub(src, pos, e)
		local digits = gsub(text, "_", "")
		local prefix = sub(digits, 1, 2)
		local value
		if (prefix == "0x" or prefix == "0X") and #digits > 2 then
			value = tonumber(sub(digits, 3), 16)
		elseif (prefix == "0b" or prefix == "0B") and #digits > 2 then
			value = tonumber(sub(digits, 3), 2)
		elseif not find(digits, "[xXbB]") then
			value = tonumber(digits)
		end
		push("number", value)
		pos = e + 1
	end

	-- Skip a "#!" first line.
	if byte(src, 1) == 35 then
		pos = (find(src, "\n", 1, true) or #src + 1)
	end

	while true do
		local c = byte(src, pos)
		if c == nil then
			break
		end

		if c == 10 then
			line += 1
			pos += 1
			lineStarts[line] = pos
		elseif c == 32 or c == 9 or c == 13 or c == 11 or c == 12 then
			pos += 1
		elseif c == 45 and byte(src, pos + 1) == 45 then -- "--" comment
			local start, startLine = pos, line
			pos += 2
			local long = if byte(src, pos) == 91 then readLong(pos) else nil
			if long == nil then
				pos = find(src, "\n", pos, true) or #src + 1
			elseif long == false then
				push("brokenComment", nil, startLine, start) -- --[[ with no end
			end
		elseif (c >= 97 and c <= 122) or (c >= 65 and c <= 90) or c == 95 then -- name or keyword
			local _, e = find(src, "^[%w_]+", pos)
			local word = sub(src, pos, e)
			if KEYWORDS[word] then
				push(word)
			else
				push("name", word)
			end
			pos = e + 1
		elseif (c >= 48 and c <= 57) or (c == 46 and find(src, "^%d", pos + 1)) then
			readNumber()
		elseif c == 34 or c == 39 then -- "..." or '...'
			local start, startLine = pos, line
			local text, stop = readQuoted(pos + 1, c == 34 and '[\\"\r\n]' or "[\\'\r\n]")
			if stop then
				push("string", text, startLine, start)
			else
				push("broken", braces[#braces] == "interpolation", startLine, start)
			end
		elseif c == 96 then -- `interpolated`
			readInterpolated(pos + 1, true, line, pos)
		elseif c == 91 and find(src, "^%[=*%[", pos) then -- [[long string]]
			local start, startLine = pos, line
			local text = readLong(pos)
			if text then
				push("string", text, startLine, start)
			else
				push("broken", braces[#braces] == "interpolation", startLine, start)
			end
		elseif c == 91 and byte(src, pos + 1) == 61 then -- '[=' with no second '[': Luau's lexer gives up
			local _, e = find(src, "^%[=*", pos)
			push("broken", braces[#braces] == "interpolation", line, pos)
			pos = e + 1
		elseif c == 123 then -- '{'
			braces[#braces + 1] = "table"
			push("{")
			pos += 1
		elseif c == 125 then -- '}'
			local top = braces[#braces]
			braces[#braces] = nil
			if top == "interpolation" then
				readInterpolated(pos + 1, false, line, pos)
			else
				push("}")
				pos += 1
			end
		elseif c == 64 then -- '@'
			if byte(src, pos + 1) == 91 then
				push("@[")
				pos += 2
			else
				local _, e = find(src, "^[%a_][%w_]*", pos + 1)
				push("attribute", if e then sub(src, pos + 1, e) else "")
				pos = (e or pos) + 1
			end
		elseif c >= 128 then
			-- Not ASCII: Luau names the character (or says the UTF-8 is broken).
			local start = pos
			local size = if c >= 240 and c < 248 then 4 elseif c >= 224 then 3 elseif c >= 192 then 2 else 0
			local code = if size == 4 then c - 240 elseif size == 3 then c - 224 else c - 192
			pos += 1
			local text = "invalid UTF-8 sequence"
			if size > 0 then
				local whole = true
				for _ = 2, size do
					local b = byte(src, pos)
					if not b or b < 128 or b >= 192 then
						whole = false
						break
					end
					code = code * 64 + b - 128
					pos += 1
				end
				if whole then
					text = format("Unicode character U+%x", code)
				end
			end
			push("unicode", text, line, start)
		else
			local three, two, one = sub(src, pos, pos + 2), sub(src, pos, pos + 1), sub(src, pos, pos)
			if SYMBOLS3[three] then
				push(three)
				pos += 3
			elseif SYMBOLS2[two] then
				push(two)
				pos += 2
			else
				push(one) -- any other character is a token of its own, which Luau's parser rejects
				pos += 1
			end
		end
	end

	push("eof", braces[#braces] == "interpolation", line, #src + 1)
	return kinds, values, lines, offsets, lineStarts
end

--------------------------------------------------------------------------------
-- 2. Parser
--------------------------------------------------------------------------------

-- {left, right} binding power, as in the Lua 5.1 reference parser.
local BINARY_PRIORITY = {
	["or"] = { 1, 1 },
	["and"] = { 2, 2 },
	["<"] = { 3, 3 }, [">"] = { 3, 3 }, ["<="] = { 3, 3 }, [">="] = { 3, 3 }, ["~="] = { 3, 3 }, ["=="] = { 3, 3 },
	[".."] = { 5, 4 }, -- right associative
	["+"] = { 6, 6 }, ["-"] = { 6, 6 },
	["*"] = { 7, 7 }, ["/"] = { 7, 7 }, ["//"] = { 7, 7 }, ["%"] = { 7, 7 },
	["^"] = { 10, 9 }, -- right associative
}
local UNARY_PRIORITY = 8

local COMPOUND_OPS = {
	["+="] = "+", ["-="] = "-", ["*="] = "*", ["/="] = "/",
	["//="] = "//", ["%="] = "%", ["^="] = "^", ["..="] = "..",
}

local BLOCK_END = { ["end"] = true, ["else"] = true, ["elseif"] = true, ["until"] = true, eof = true }

-- If one of these follows a statement-leading `continue`, then `continue` is
-- an ordinary variable name (as in `continue = 5` or `continue()`).
local CONTINUE_IS_NAME = { ["="] = true, ["("] = true, ["."] = true, ["["] = true, [":"] = true, [","] = true, ["{"] = true, string = true }
for op in pairs(COMPOUND_OPS) do
	CONTINUE_IS_NAME[op] = true
end

-- Frame layout. Every running function gets one table `r` ("registers"):
--   r[1] = its upvalue boxes, r[2] = its extra arguments (...),
--   r[3] = the value(s) being returned, and r[4] onwards = its locals.
local UPVALUES, VARARGS, RESULT = 1, 2, 3
local FIRST_SLOT_OFFSET = 3

local ARITHMETIC_OPS = { ["+"] = true, ["-"] = true, ["*"] = true, ["/"] = true, ["//"] = true, ["%"] = true, ["^"] = true }

-- An empty table with room for `arrayCount` array items and `hashCount`
-- keyed ones (rounded up as Luau does). table.clear keeps a table's capacity
-- and table.clone copies it, so clones of this fill up without regrowing.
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
	clear(t)
	return t
end

local function isMultiValue(node)
	local k = node.k
	return k == "Call" or k == "Method" or k == "Vararg"
end

-- True if evaluating every node can neither fail nor change anything.
local function allSimple(nodes)
	for _, node in nodes do
		local k = node.k
		if not (k == "Const" or k == "LocalVar" or k == "Upvalue" or k == "Vararg") then
			return false
		end
	end
	return true
end

-- The function a script is about to call, set by the call right before it
-- calls. A script function that finds itself here knows a script called it
-- (see `entry`), which is cheaper than asking debug.info for its caller.
-- Arguments are evaluated after it is set, and a call among them sets it to
-- its own function, so the outer call then just takes the slower check.
local CALLEE = nil

-- Luau's error for o:name() when o has no method `name`.
local function missingMethod(o, name)
	error(format("attempt to call missing method '%s' of %s", name, typeof(o)))
end

-- o:name(...) once the object and the arguments have been evaluated.
local function invoke(o, name, ...)
	local f = o[name]
	if f == nil then
		missingMethod(o, name)
	end
	CALLEE = f
	return f(o, ...)
end

-- Names a script with class syntax reads through CLASS_SWAP.
local CLASS_SWAP_NAMES = {
	type = true, typeof = true, getmetatable = true, setmetatable = true, rawget = true,
	rawset = true, rawlen = true, next = true, pairs = true, ipairs = true, table = true,
	string = true, class = true,
}

local function parse(src: string, chunkName: string, forClosures: boolean?)
	local K, V, L, O, lineStarts = lex(src)
	local p = 1
	local fs -- the function currently being parsed

	local expr, block, statements, parseType

	-- Expressions with explicit type arguments (f<<T>>), which cannot be
	-- assigned to.
	local instantiated = {}
	-- The conditions that decide whether the code being parsed runs: each
	-- { condition, deadWhen } says Luau's compiler leaves the code out if the
	-- condition is constant and its truth is deadWhen (`if false then`).
	-- Whether a condition is constant is known once the whole script has
	-- parsed (a local is constant if nothing assigns to it), so what depends
	-- on it is checked then.
	local guards = {}
	local function guard(cond, deadWhen)
		guards[#guards + 1] = { cond, deadWhen }
	end
	local function unguard(count)
		for _ = 1, count or 1 do
			guards[#guards] = nil
		end
	end
	-- Plain locals' nodes -> their variable, for upvalues (see resolve).
	local upvalueVars = {}
	local localRefs = {} -- every read of a local, for the closure compiler (see parse's end)

	----------------------------------------------------------------- helpers

	-- An error worded exactly as Luau words it, on `line`.
	local function failAt(line, message)
		error(format("%s:%d: %s", chunkName, line, message), 0)
	end

	-- The text of number or string token `i` as written (a string's without
	-- its quotes), read again as the lexer read it: only messages need it.
	local function sourceText(i)
		local k, start = K[i], O[i]
		if k == "number" then
			local _, e = find(src, "^[%d%._]*", start)
			local _, exponentEnd = find(src, "^[eE][%+%-]?", e + 1)
			_, e = find(src, "^[%w_]*", (exponentEnd or e) + 1)
			return sub(src, start, e)
		elseif k == "string" and byte(src, start) == 91 then -- [[long string]]
			local _, openEnd, equals = find(src, "^%[(=*)%[", start)
			local closeStart = find(src, "]" .. equals .. "]", openEnd + 1, true)
			return sub(src, openEnd + 1, closeStart - 1)
		elseif k == "string" or k == "interpSimple" or k == "interpBegin" or k == "interpMid" or k == "interpEnd" then
			local stopClass = if k == "string" then "[\\\r\n" .. sub(src, start, start) .. "]" else "[\\`{\r\n]"
			local q = start + 1
			while true do
				local s = find(src, stopClass, q)
				if byte(src, s) ~= 92 then
					return sub(src, start + 1, s - 1)
				elseif k ~= "string" and sub(src, s + 1, s + 2) == "u{" then
					q = s + 3
				elseif sub(src, s + 1, s + 2) == "\r\n" then
					q = s + 3
				else
					q = s + 2
				end
			end
		end
		return nil
	end

	-- Token `i` as Luau's messages show it: 'then', 'x', '1e5', "text",
	-- `text`, <eof>, ...
	local function quoted(i)
		local k = K[i]
		local raw = sourceText(i)
		if k == "name" or k == "attribute" then
			return "'" .. V[i] .. "'"
		elseif k == "number" then
			return "'" .. raw .. "'"
		elseif k == "string" then
			return '"' .. raw .. '"'
		elseif k == "eof" then
			return "<eof>"
		elseif k == "interpSimple" then
			return "`" .. raw .. "`"
		elseif k == "interpBegin" then
			return "`" .. raw .. "{"
		elseif k == "interpMid" then
			return "}" .. raw .. "{"
		elseif k == "interpEnd" then
			return "}" .. raw .. "`"
		elseif k == "broken" then
			return "malformed string"
		elseif k == "brokenComment" then
			return "unfinished comment"
		elseif k == "doubleBrace" then
			return "'{{', which is invalid (did you mean '\\{'?)"
		elseif k == "unicode" then
			return V[i]
		end
		return "'" .. k .. "'"
	end

	-- The column (from 1) where token `i` starts. The `function` of `local
	-- function` counts as starting where its statement does (see
	-- functionOpener).
	local columnOverride = {}
	local function column(i)
		if columnOverride[i] then
			return columnOverride[i]
		end
		local offset = O[i]
		local lineStart = lineStarts[L[i]]
		if not lineStart then -- the line starts inside a long string or comment
			lineStart = offset
			while lineStart > 1 and byte(src, lineStart - 1) ~= 10 do
				lineStart -= 1
			end
		end
		return offset - lineStart + 1
	end

	-- Luau's error when `closing` does not close token `open` (a bracket or
	-- keyword): it names the opener's column when on the same line.
	local function failMatch(closing, open, extra)
		if L[p] == L[open] then
			failAt(L[p], format("Expected '%s' (to close '%s' at column %d), got %s%s", closing, K[open], column(open), quoted(p), extra or ""))
		end
		failAt(L[p], format("Expected '%s' (to close '%s' at line %d), got %s%s", closing, K[open], L[open], quoted(p), extra or ""))
	end

	-- Native Luau refuses code nested more than 1,000 levels deep, counting
	-- as its parser recurses: each statement being parsed, each expression,
	-- each binary operator and each suffix (.x, [k], (...)) in a chain.
	local depth = 0
	local function deeper(what)
		depth += 1
		if depth > 1000 then
			error(format("%s:%d: Exceeded allowed recursion depth; simplify your %s to make the code compile", chunkName, L[p], what), 0)
		end
	end

	local function accept(kind)
		if K[p] == kind then
			p += 1
			return true
		end
		return false
	end

	-- `kind`, or Luau's error naming what was being parsed (`context`).
	local function expect(kind, context)
		if K[p] ~= kind then
			if context then
				failAt(L[p], format("Expected '%s' when parsing %s, got %s", kind, context, quoted(p)))
			end
			failAt(L[p], format("Expected '%s', got %s", kind, quoted(p)))
		end
		p += 1
	end

	-- `kind` closing the bracket that is token `open`.
	local function expectMatch(kind, open)
		if K[p] ~= kind then
			failMatch(kind, open)
		end
		p += 1
	end

	-- Like Luau, remember the latest block whose `end` is on another line
	-- and column than what opened it (misleading indentation): a missing
	-- `end` later may belong there.
	local suspect, suspectLine = nil, 1
	-- `end` or `until` closing the block that token `open` started.
	local function expectEnd(kind, open)
		if K[p] ~= kind then
			local extra = nil
			if suspect and suspectLine > L[open] then
				extra = format("; did you forget to close '%s' at line %d?", K[suspect], suspectLine)
			end
			failMatch(kind, open, extra)
		end
		if L[p] ~= L[open] and suspectLine < L[open] and column(p) ~= column(open) then
			suspect, suspectLine = open, L[open]
		end
		p += 1
	end

	-- The first token of the statement being parsed (attributes included).
	local statementStart = 1
	-- The `function` keyword just read in `local function`, `const
	-- function` or `export function`: Luau reports a missing `end` as if it
	-- were where the statement starts, when on the same line.
	local function functionOpener()
		local open = p - 1
		if L[open] == L[statementStart] then
			columnOverride[open] = column(statementStart)
		end
		return open
	end

	-- A name, or Luau's error naming what was being parsed (`context`).
	local function expectName(context)
		if K[p] ~= "name" then
			if context then
				failAt(L[p], format("Expected identifier when parsing %s, got %s", context, quoted(p)))
			end
			failAt(L[p], format("Expected identifier, got %s", quoted(p)))
		end
		local name = V[p]
		p += 1
		return name
	end

	-------------------------------------------------------- variable scopes

	local function openFunction()
		fs = {
			parent = fs,
			active = {}, -- locals currently in scope, innermost last
			nactive = 0,
			maxSlot = FIRST_SLOT_OFFSET,
			upvals = {}, -- { fromParentLocal = bool, index = number }
			upvalLookup = {},
			isVararg = false,
			loops = 0, -- how many loops we are inside (for break/continue)
			loopStack = {}, -- those loops, innermost last (see loopBody)
		}
		return fs
	end

	local function newLocals(names)
		local vars = {}
		for i, name in names do
			vars[i] = { name = name, slot = FIRST_SLOT_OFFSET + fs.nactive + i, captured = false }
		end
		return vars
	end

	local function activate(vars)
		for _, var in vars do
			fs.nactive += 1
			fs.active[fs.nactive] = var
		end
		local top = FIRST_SLOT_OFFSET + fs.nactive
		if top > fs.maxSlot then
			fs.maxSlot = top
		end
	end

	local function findLocal(f, name)
		local active = f.active
		for i = f.nactive, 1, -1 do
			if active[i].name == name then
				return active[i]
			end
		end
		return nil
	end

	-- Finds `name` in an enclosing function and returns its upvalue index in
	-- `f`, adding upvalues to every function in between as needed.
	-- While the condition of a repeat..until loop that has a `continue` is
	-- parsed: the loop body's locals (var -> the index of the statement
	-- declaring it), and those the condition refers to, in order.
	local watched, watchedRefs = nil, nil

	local function findUpvalue(f, name)
		local parent = f.parent
		if not parent then
			return nil
		end
		local key, desc
		local var = findLocal(parent, name)
		if var then
			var.captured = true -- this local must now live in a shared box
			if var.defining then
				var.selfCaptured = true -- a local function referring to itself
			end
			key = var
			desc = { fromParentLocal = true, index = var.slot }
		else
			local parentIndex
			parentIndex, var = findUpvalue(parent, name)
			if not parentIndex then
				return nil
			end
			key = "upvalue" .. parentIndex
			desc = { fromParentLocal = false, index = parentIndex }
		end
		local index = f.upvalLookup[key]
		if not index then
			index = #f.upvals + 1
			f.upvals[index] = desc
			f.upvalLookup[key] = index
		end
		if watched and watched[var] then
			watchedRefs[#watchedRefs + 1] = { var = var, upvalue = true }
		end
		return index, var
	end

	-- The table exported values live in (see exportStatement), once the
	-- script exports one: { var = its hidden local, names = exported name ->
	-- its line, functions = the locals of exported functions }.
	local exports = nil
	local EXPORTS_NAME = "(exports)" -- not a valid name, so no script can refer to it

	-- Classes. classStack holds the class declarations around the code being
	-- parsed, innermost last; inMethodBody says a method's body is. There,
	-- x._name reads a private member (see privateAccess).
	local classStack, inMethodBody, usesClasses, classCount = {}, false, false, 0
	local privateNodes, swapGlobals = {}, {}

	local resolve
	resolve = function(name)
		if exports then
			-- An exported local lives in the export table: `x` is `exports.x`.
			local f, var = fs, nil
			while f and not var do
				var = findLocal(f, name)
				f = f.parent
			end
			if var and var.exported then
				local line = L[p - 1]
				return { k = "Index", obj = resolve(EXPORTS_NAME), key = { k = "Const", value = name }, line = line, constName = if var.const then name else nil }
			end
		end
		local var = findLocal(fs, name)
		if var then
			if watched and watched[var] then
				watchedRefs[#watchedRefs + 1] = { var = var, upvalue = false }
			end
			local node = { k = "LocalVar", var = var }
			if forClosures then
				localRefs[#localRefs + 1] = node
			end
			return node
		end
		local index, upvalueVar = findUpvalue(fs, name)
		if index then
			local node = { k = "Upvalue", index = index, constName = if upvalueVar.const then name else nil }
			upvalueVars[node] = upvalueVar
			return node
		end
		local node = { k = "Global", name = name }
		if CLASS_SWAP_NAMES[name] then
			swapGlobals[#swapGlobals + 1] = node
		end
		return node
	end

	------------------------------------------------- types (read and ignored)

	local function skipGenericParams()
		-- <T, U..., V = number>
		local open = p
		p += 1 -- '<'
		repeat
			expectName("generic name")
			accept("...")
			if accept("=") then
				parseType()
			end
		until not accept(",")
		expectMatch(">", open)
	end

	local function skipTypeArgs()
		local open = p
		p += 1 -- '<'
		if K[p] ~= ">" then
			repeat
				parseType()
			until not accept(",")
		end
		expectMatch(">", open)
	end

	-- <<T, U...>> after an expression or a method name. Each '>' closes
	-- one '<', the inner one first.
	local function skipTypeInstantiation()
		local first, second = p, p + 1
		p += 2
		if K[p] ~= ">" then
			repeat
				parseType()
			until not accept(",")
		end
		for _, open in { second, first } do
			if K[p] ~= ">" then
				failMatch(">", open)
			end
			p += 1
		end
	end

	local function skipTableType()
		local open = p
		p += 1 -- '{'
		while K[p] ~= "}" do
			if K[p] == "name" and (V[p] == "read" or V[p] == "write") and (K[p + 1] == "name" or K[p + 1] == "[") then
				p += 1
			end
			if K[p] == "[" then
				local bracket = p
				p += 1
				parseType()
				expectMatch("]", bracket)
				expect(":", "table field")
				parseType()
			elseif K[p] == "name" and K[p + 1] == ":" then
				p += 2
				parseType()
			else
				parseType() -- array shorthand: {number}
			end
			if not (accept(",") or accept(";")) then
				break
			end
		end
		expectMatch("}", open)
	end

	local function skipSimpleType()
		local k = K[p]
		if k == "nil" or k == "true" or k == "false" or k == "string" then
			if k == "string" and V[p] == nil then
				failAt(L[p], "String literal contains malformed escape sequence")
			end
			p += 1
		elseif k == "name" then
			if V[p] == "typeof" and K[p + 1] == "(" then
				local open = p + 1
				p += 2
				expr()
				expectMatch(")", open)
			else
				p += 1
				if accept(".") then
					expectName("field name")
				end
				if K[p] == "<" then
					skipTypeArgs()
				end
				accept("...") -- generic pack, e.g. T...
			end
		elseif k == "{" then
			skipTableType()
		elseif k == "(" or k == "<" then
			if k == "<" then
				skipGenericParams()
			end
			local open = p
			expect("(", "function parameters")
			if K[p] ~= ")" then
				repeat
					if K[p] == "name" and K[p + 1] == ":" then
						p += 2 -- named parameter in a function type
					end
					parseType()
				until not accept(",")
			end
			expectMatch(")", open)
			if accept("->") then
				parseType()
			end
		elseif k == "..." then
			p += 1
			parseType()
		else
			failAt(L[p], format("Expected type, got %s", quoted(p)))
		end
		while accept("?") do
		end
	end

	parseType = function()
		if not accept("|") then
			accept("&")
		end
		skipSimpleType()
		while K[p] == "|" or K[p] == "&" do
			p += 1
			skipSimpleType()
		end
	end

	local function skipOptionalAnnotation()
		if accept(":") then
			parseType()
		end
	end

	local skipAttributes -- see below; attribute arguments are expressions
	local recordItems = {} -- table constructor items written `name = value`

	------------------------------------------------------------- expressions

	local function exprList()
		local list = { expr() }
		while accept(",") do
			list[#list + 1] = expr()
		end
		return list
	end

	-- A function's parameters and body, after its name: token `open` is the
	-- `function` keyword, on `line`.
	local function funcBody(isMethod, name, line, open, classMethod)
		local f = openFunction()
		if K[p] == "<" then
			skipGenericParams()
		end
		local names = {}
		if isMethod then
			names[1] = "self"
		end
		local paren = p
		expect("(", "function")
		if K[p] ~= ")" then
			repeat
				if accept("...") then
					f.isVararg = true
					skipOptionalAnnotation()
					break
				end
				names[#names + 1] = expectName("variable name")
				if classMethod and #names == 1 and names[1] == "self" and K[p] == ":" then
					failAt(L[p], "The 'self' parameter cannot have a type annotation")
				end
				skipOptionalAnnotation()
			until not accept(",")
		end
		expectMatch(")", paren)
		skipOptionalAnnotation() -- return type
		local params = newLocals(names)
		activate(params)
		local body = block()
		expectEnd("end", open)
		fs = f.parent
		return {
			k = "Function",
			params = params,
			isVararg = f.isVararg,
			body = body,
			upvals = f.upvals,
			maxSlot = f.maxSlot,
			name = name,
			line = line,
		}
	end

	local function tableConstructor()
		local open = p
		p += 1 -- '{'
		local items = {}
		while K[p] ~= "}" do
			if K[p] == "[" then
				local bracket = p
				p += 1
				local key = expr()
				expectMatch("]", bracket)
				expect("=", "table field")
				items[#items + 1] = { key = key, value = expr() }
			elseif K[p] == "name" and K[p + 1] == "=" then
				local key = { k = "Const", value = V[p] }
				p += 2
				local value = expr()
				if value.k == "Function" and value.name == nil then
					value.name = key.value -- { update = function() end } is named "update"
				end
				local item = { key = key, value = value, record = true }
				recordItems[item] = true
				items[#items + 1] = item
			else
				items[#items + 1] = { value = expr() }
			end
			if not (accept(",") or accept(";")) then
				break
			end
		end
		expectMatch("}", open)
		return { k = "Table", items = items }
	end

	-- The arguments of a call whose function expression starts on
	-- `startLine` and ends on `funcEndLine`; `self` for a method call.
	local function callArgs(startLine, funcEndLine, self)
		local k = K[p]
		if k == "string" then
			local value = V[p]
			if value == nil then
				failAt(L[p], "String literal contains malformed escape sequence")
			end
			p += 1
			return { { k = "Const", value = value } }
		elseif k == "{" then
			return { tableConstructor() }
		end
		local open = p
		local line = L[p]
		if k ~= "(" then
			-- Only after a method name: anything else starts a call.
			if self and line ~= funcEndLine then
				failAt(startLine, "Expected function call arguments after '('")
			end
			failAt(startLine, format("Expected '(', '{' or <string> when parsing function call, got %s", quoted(p)))
		elseif line ~= funcEndLine then
			failAt(line, "Ambiguous syntax: this looks like an argument list for a function call, but could also be a start of new statement; use ';' to separate statements")
		end
		p += 1
		if accept(")") then
			return {}
		end
		local args = exprList()
		expectMatch(")", open)
		return args
	end

	local function primaryExpr()
		if K[p] == "name" then
			return resolve(expectName())
		elseif K[p] == "(" then
			local open = p
			p += 1
			local inner = expr()
			expectMatch(")", open)
			return { k = "Paren", inner = inner }
		end
		failAt(L[p], format("Expected identifier when parsing expression, got %s", quoted(p)))
	end

	local function isPrivateName(name)
		return sub(name, 1, 1) == "_" and sub(name, 2, 2) ~= "_"
	end

	-- obj._name in a method body: which class declares _name is known only
	-- once every class around it has been parsed (see parse's end), so the
	-- node keeps a reference to each of those classes.
	local function privateAccess(obj, name, line)
		local refs = {}
		for i = #classStack, 1, -1 do
			local info = classStack[i]
			refs[#refs + 1] = { info = info, ref = resolve(info.hidden) }
		end
		local node = { k = "Private", obj = obj, name = name, line = line, refs = refs }
		privateNodes[#privateNodes + 1] = node
		return node
	end

	local function suffixedExpr()
		local startLine = L[p]
		local e = primaryExpr()
		local outerDepth = depth
		while true do
			local k = K[p]
			local line = L[p]
			if k == "." then
				p += 1
				local key = expectName()
				if inMethodBody and isPrivateName(key) then
					e = privateAccess(e, key, line)
				else
					e = { k = "Index", obj = e, key = { k = "Const", value = key }, line = line }
				end
			elseif k == "[" then
				local open = p
				p += 1
				-- Luau reports a failed t[key] on the key's line, or on the line
				-- of the call that produced the key.
				local keyLine = L[p]
				local key = expr()
				expectMatch("]", open)
				if key.k == "Call" or key.k == "Method" then
					keyLine = key.line
				end
				e = { k = "Index", obj = e, key = key, line = keyLine, bracket = true }
			elseif k == ":" then
				p += 1
				line = L[p] -- the method name's line
				local name = expectName("method name")
				if K[p] == "<" and K[p + 1] == "<" then
					skipTypeInstantiation()
				end
				if inMethodBody and isPrivateName(name) then
					-- o:_m(...): read the private member, keeping `o` in a
					-- hidden local to pass as the first argument.
					local self = newLocals({ "\0self" })
					activate(self)
					local fn = privateAccess(e, name, line)
					fn.stash = self[1]
					local args = callArgs(startLine, line, true)
					table.insert(args, 1, { k = "LocalVar", var = self[1] })
					e = { k = "Call", fn = fn, args = args, line = line }
				else
					e = { k = "Method", obj = e, name = name, args = callArgs(startLine, line, true), line = line }
				end
			elseif k == "(" or k == "string" or k == "{" then
				e = { k = "Call", fn = e, args = callArgs(startLine, L[p - 1], false), line = line }
			elseif k == "<" and K[p + 1] == "<" then
				-- Explicit type arguments, f<<number>>: a type annotation only.
				-- The result is a single value that cannot be assigned to.
				skipTypeInstantiation()
				if isMultiValue(e) then
					e = { k = "Paren", inner = e }
				end
				instantiated[e] = true
			else
				depth = outerDepth
				return e
			end
			deeper("expression")
		end
	end

	local ifExpr

	-- `local x = value` or `const x = value` after `if`, `elseif` or `while`:
	-- one name, then the value. Returns the new local (not yet in scope) and
	-- the value. `what` names the construct in Luau's messages.
	local function conditionBinding(what)
		local isConst = K[p] == "name"
		p += 1 -- 'local' or 'const'
		local name = expectName("variable name")
		skipOptionalAnnotation()
		if K[p] == "," then
			failAt(L[p], format("Expected '=' after variable name in '%s local', got ','; only a single binding is allowed", what))
		elseif K[p] ~= "=" then
			failAt(L[p], format("Expected '=' when parsing %s local declaration, got %s", what, quoted(p)))
		end
		p += 1
		local valueLine = L[p]
		local value = expr()
		local var = newLocals({ name })[1]
		var.const = isConst
		return var, value, valueLine
	end

	-- Whether `if`, `elseif` or `while` is followed by a binding (at token
	-- `i`, by default the current one).
	local function bindingFollows(i)
		i = i or p
		local k = K[i]
		return k == "local" or (k == "name" and V[i] == "const" and K[i + 1] == "name")
	end

	-- `if local x = value then a else b`: x is visible only in `a`.
	local function ifLocalExpr()
		local var, value = conditionBinding("if")
		expect("then", "if then else expression")
		local saved = fs.nactive
		activate({ var })
		local thenValue = expr()
		fs.nactive = saved
		local elseValue
		if accept("elseif") then
			deeper("expression")
			elseValue = ifExpr()
		else
			expect("else", "if then else expression")
			elseValue = expr()
		end
		return { k = "IfLocalExpr", var = var, init = value, value = thenValue, elseValue = elseValue }
	end

	-- After `if` or `elseif`.
	ifExpr = function()
		local outerDepth = depth
		if bindingFollows() then
			local node = ifLocalExpr()
			depth = outerDepth
			return node
		end
		local conds, values = { expr() }, {}
		expect("then", "if then else expression")
		values[1] = expr()
		local elseValue
		while accept("elseif") do
			deeper("expression")
			if bindingFollows() then
				elseValue = ifLocalExpr()
				break
			end
			conds[#conds + 1] = expr()
			expect("then", "if then else expression")
			values[#values + 1] = expr()
		end
		if not elseValue then
			expect("else", "if then else expression")
			elseValue = expr()
		end
		local node = { k = "IfExpr", conds = conds, values = values, elseValue = elseValue }
		depth = outerDepth
		return node
	end

	-- `text {expression} text ...`, checked as Luau checks it.
	local function interpolatedString()
		local startLine = L[p]
		local strings, exprs = {}, {}
		while true do
			local piece = p
			if V[piece] == nil then
				if K[piece] == "interpSimple" then
					failAt(startLine, "String literal contains malformed escape sequence")
				end
				failAt(startLine, "Interpolated string literal contains malformed escape sequence")
			end
			strings[#strings + 1] = V[piece]
			p += 1
			local k = K[piece]
			if k == "interpEnd" or k == "interpSimple" then
				break
			end
			k = K[p]
			if k == "interpMid" or k == "interpEnd" then
				failAt(L[piece], "Malformed interpolated string, expected expression inside '{}'")
			elseif k == "broken" then
				failAt(L[piece], "Malformed interpolated string; did you forget to add a '`'?")
			end
			exprs[#exprs + 1] = expr()
			k = K[p]
			if k == "doubleBrace" then
				failAt(L[piece], "Double braces are not permitted within interpolated strings; did you mean '\\{'?")
			elseif k == "broken" or k == "eof" then
				-- An unfinished string, or the end: the lexer knows whether
				-- an `{expression}` was left open.
				failAt(L[p - 1], format("Malformed interpolated string; did you forget to add a '%s'?", if V[p] then "}" else "`"))
			elseif k ~= "interpMid" and k ~= "interpEnd" then
				failAt(L[piece], format("Malformed interpolated string, got %s", quoted(p)))
			end
		end
		if #exprs == 0 then
			return { k = "Const", value = strings[1] }
		end
		return { k = "Interpolated", strings = strings, exprs = exprs }
	end

	local function simpleExpr()
		local k = K[p]
		if k == "number" or k == "string" then
			local value = V[p]
			if value == nil then
				failAt(L[p], if k == "number" then "Malformed number" else "String literal contains malformed escape sequence")
			end
			p += 1
			return { k = "Const", value = value }
		elseif k == "nil" then
			p += 1
			return { k = "Const", value = nil }
		elseif k == "true" then
			p += 1
			return { k = "Const", value = true }
		elseif k == "false" then
			p += 1
			return { k = "Const", value = false }
		elseif k == "..." then
			if not fs.isVararg then
				failAt(L[p], "Cannot use '...' outside of a vararg function")
			end
			p += 1
			return { k = "Vararg" }
		elseif k == "{" then
			return tableConstructor()
		elseif k == "function" or k == "attribute" or k == "@[" then
			local line = L[p]
			skipAttributes()
			if K[p] ~= "function" then
				failAt(L[p], format("Expected 'function' declaration after attribute, but got %s instead", quoted(p)))
			end
			p += 1
			return funcBody(false, nil, line, p - 1)
		elseif k == "if" then
			p += 1
			return ifExpr()
		elseif k == "interpBegin" or k == "interpSimple" then
			return interpolatedString()
		elseif k == "broken" then
			failAt(L[p], "Malformed string; did you forget to finish it?")
		elseif k == "doubleBrace" then
			failAt(L[p], "Double braces are not permitted within interpolated strings; did you mean '\\{'?")
		end
		return suffixedExpr()
	end

	-- Values Luau accepts as attribute arguments: constants, and tables of them.
	local function isLiteral(e)
		if e.k == "Const" then
			return not e.folded -- `-1` is an expression, not a literal
		elseif e.k ~= "Table" then
			return false
		end
		for _, item in e.items do
			if (item.key and not recordItems[item]) or not isLiteral(item.value) then
				return false
			end
		end
		return true
	end

	local ATTRIBUTES = { checked = true, native = true, deprecated = true, noinline = true }

	-- @name and @[name, name(args), ...] before a function: read, checked as
	-- Luau checks them, and dropped.
	skipAttributes = function()
		local seen = {}
		local function validate(name, line, args, argsLine)
			if not ATTRIBUTES[name] then
				if name == "" then
					failAt(line, "Attribute name is missing")
				end
				failAt(line, format("Invalid attribute '@%s'", name))
			elseif seen[name] then
				failAt(line, format("Cannot duplicate attribute '@%s'", name))
			end
			seen[name] = true
			if name == "deprecated" and args and #args > 0 then
				if #args > 1 then
					failAt(line, "@deprecated can be parametrized only by 1 argument")
				elseif args[1].k ~= "Table" then
					failAt(argsLine, "Unknown argument type for @deprecated")
				end
				for _, item in args[1].items do
					if not recordItems[item] then
						failAt(argsLine, "Only constants keys 'use' and 'reason' are allowed for @deprecated attribute")
					end
					local key = item.key.value
					if key ~= "use" and key ~= "reason" then
						failAt(argsLine, format("Unknown argument '%s' for @deprecated. Only string constants for 'use' and 'reason' are allowed", key))
					elseif not (item.value.k == "Const" and type(item.value.value) == "string") then
						failAt(argsLine, format("Only constant string allowed as value for '%s'", key))
					end
				end
			end
		end
		while true do
			local k = K[p]
			if k == "attribute" then
				validate(V[p], L[p])
				p += 1
			elseif k == "@[" then
				local open = p
				p += 1
				if K[p] == "]" then
					failAt(L[open], "Attribute list cannot be empty")
				end
				repeat
					local line = L[p]
					local name = expectName("attribute name")
					local argKind = K[p]
					if argKind == "string" or argKind == "{" or argKind == "(" then
						local argsLine = L[p]
						local args
						if argKind == "string" then
							args = { simpleExpr() }
						elseif argKind == "{" then
							args = { tableConstructor() }
						else
							local paren = p
							p += 1
							args = if K[p] == ")" then {} else exprList()
							expectMatch(")", paren)
						end
						for _, arg in args do
							if not isLiteral(arg) then
								failAt(argsLine, "Only literals can be passed as arguments for attributes")
							end
						end
						validate(name, line, args, argsLine)
					else
						validate(name, line)
					end
				until not accept(",")
				expectMatch("]", open)
			else
				return
			end
		end
	end

	local function subExpr(limit)
		local outerDepth = depth
		deeper("expression")
		local e
		local k = K[p]
		local startLine = L[p]
		if k == "not" or k == "-" or k == "#" then
			p += 1
			local line = L[p] -- the operand's line, as native Luau reports it
			local operand = subExpr(UNARY_PRIORITY)
			if k == "-" and operand.k == "Const" and type(operand.value) == "number" then
				e = { k = "Const", value = -operand.value, folded = true } -- fold -5 into a constant
			else
				e = { k = "Unary", op = k, operand = operand, line = line }
			end
		else
			e = simpleExpr()
			while accept("::") do -- type cast, e.g. x :: number
				parseType()
			end
		end

		while true do
			local op = K[p]
			local priority = BINARY_PRIORITY[op]
			if not priority or priority[1] <= limit then
				break
			end
			p += 1
			local line = L[p] -- where the right operand starts: closest to native Luau's error lines
			local right = subExpr(priority[2])
			if right.k == "Const" and type(right.value) == "number" and ARITHMETIC_OPS[op] then
				line = startLine -- `x + 1` is one instruction, reported where the expression starts
			end
			e = { k = "Binary", op = op, left = e, right = right, line = line }
			deeper("expression")
		end
		depth = outerDepth
		return e
	end

	expr = function()
		return subExpr(0)
	end

	-------------------------------------------------------------- statements

	local function checkAssignable(e, line)
		local k = e.k
		if (k ~= "LocalVar" and k ~= "Upvalue" and k ~= "Global" and k ~= "Index" and k ~= "Private") or instantiated[e] then
			failAt(line, "Assigned expression must be a variable or a field")
		end
		if k == "Private" then
			e.assigned = true
		elseif k == "Global" then
			e.written = true
		end
	end

	-- Before an assignment to `e`, which starts on `line`. Luau refuses to
	-- assign to a const local (or an exported one), wherever the assignment
	-- is; any other local assigned to is not a constant (see constTruth).
	local function checkNotConst(e, line)
		local name = e.constName or (e.k == "LocalVar" and e.var.const and e.var.name)
		if name then
			failAt(line, format("Variable '%s' is constant and may not be reassigned", name))
		end
		local var = if e.k == "LocalVar" then e.var else upvalueVars[e]
		if var then
			var.reassigned = true
		end
		if e.k == "Global" then
			e.written = true
		end
	end

	-- What a constant condition always gives: true, false, or nil if it is
	-- not constant. Luau's compiler skips the branches this rules out. Call
	-- it once the whole script has parsed: a local whose value is constant
	-- counts only if nothing ever assigns to it.
	local constValue
	local function constTruth(e)
		local folds, value = constValue(e)
		if folds then
			return value ~= nil and value ~= false
		end
		local k = e.k
		if k == "Const" then
			return e.value ~= nil and e.value ~= false
		elseif k == "LocalVar" or k == "Upvalue" then
			local var = if k == "LocalVar" then e.var else upvalueVars[e]
			if var and var.parsedInit and not var.reassigned then
				return constTruth(var.parsedInit)
			end
		elseif k == "Paren" then
			return constTruth(e.inner)
		elseif k == "Unary" and e.op == "not" then
			local truth = constTruth(e.operand)
			if truth == nil then
				return nil
			end
			return not truth
		elseif k == "Binary" and (e.op == "and" or e.op == "or") then
			local left, right = constTruth(e.left), constTruth(e.right)
			if e.op == "and" then
				if left == false or right == false then
					return false
				elseif left == true then
					return right
				end
			elseif left == true then
				return true
			elseif left == false then
				return right
			end
		end
		return nil
	end

	-- Whether Luau's constant folding (at -O1, as loadstring compiles) gives
	-- `e` a constant value: true and the value, or false. Like constTruth,
	-- call it once the whole script has parsed. Tables never count here.
	local folding = {} -- locals being folded, so a cycle cannot recurse forever
	constValue = function(e)
		local k = e.k
		if k == "Const" then
			return true, e.value
		elseif k == "LocalVar" or k == "Upvalue" then
			local var = if k == "LocalVar" then e.var else upvalueVars[e]
			if not var or var.reassigned or var.exported or folding[var] then
				return false
			end
			if var.parsedInit then
				folding[var] = true
				local ok, value = constValue(var.parsedInit)
				folding[var] = nil
				return ok, value
			end
			return var.nilInit == true, nil
		elseif k == "Paren" then
			return constValue(e.inner)
		elseif k == "Unary" then
			local ok, v = constValue(e.operand)
			if not ok then
				return false
			elseif e.op == "not" then
				return true, not v
			elseif e.op == "-" and type(v) == "number" then
				return true, -v
			elseif e.op == "#" and type(v) == "string" then
				return true, #v
			end
			return false
		elseif k == "Binary" then
			local op = e.op
			local lok, l = constValue(e.left)
			if not lok then
				return false
			elseif op == "and" then
				if l then
					return constValue(e.right)
				end
				return true, l
			elseif op == "or" then
				if l then
					return true, l
				end
				return constValue(e.right)
			end
			local rok, r = constValue(e.right)
			if not rok then
				return false
			elseif op == "==" then
				return true, l == r
			elseif op == "~=" then
				return true, l ~= r
			elseif op == ".." then
				if type(l) == "string" and type(r) == "string" and #l + #r <= 4096 then
					return true, l .. r
				end
				return false
			elseif type(l) ~= "number" or type(r) ~= "number" then
				return false
			elseif op == "+" then
				return true, l + r
			elseif op == "-" then
				return true, l - r
			elseif op == "*" then
				return true, l * r
			elseif op == "/" then
				return true, l / r
			elseif op == "//" then
				return true, math.floor(l / r)
			elseif op == "%" then
				return true, l - math.floor(l / r) * r
			elseif op == "^" then
				return true, l ^ r
			elseif op == "<" then
				return true, l < r
			elseif op == "<=" then
				return true, l <= r
			elseif op == ">" then
				return true, l > r
			elseif op == ">=" then
				return true, l >= r
			end
			return false
		elseif k == "IfExpr" then
			for i, cond in e.conds do
				local ok, v = constValue(cond)
				if not ok then
					return false
				elseif v then
					return constValue(e.values[i])
				end
			end
			if e.elseValue == nil then
				return false
			end
			return constValue(e.elseValue)
		elseif k == "Interpolated" then
			local out = e.strings[1]
			for i, part in e.exprs do
				local ok, v = constValue(part)
				if not ok or type(v) ~= "string" then
					return false
				end
				out ..= v .. e.strings[i + 1]
			end
			return true, out
		end
		return false
	end

	-- Whether code parsed under the guards in `list` (see guards) is compiled.
	local function isLive(list)
		for _, g in list do
			if constTruth(g[1]) == g[2] then
				return false
			end
		end
		return true
	end

	-- Checks left until the whole script has parsed (see the repeat
	-- statement), and the guards of each top-level return.
	local repeatChecks, mainReturns = {}, {}

	-- Loops, innermost last, of the function being parsed: a repeat loop
	-- notes each `continue` in it (see the repeat statement).
	local function loopBody()
		fs.loops += 1
		local loops = fs.loopStack
		loops[#loops + 1] = { isRepeat = false }
		local body = block()
		loops[#loops] = nil
		fs.loops -= 1
		return body
	end

	-- Names with optional type annotations, and the line of each.
	local function nameList()
		local lines = { L[p] }
		local names = { expectName("variable name") }
		skipOptionalAnnotation()
		while accept(",") do
			lines[#lines + 1] = L[p]
			names[#names + 1] = expectName("variable name")
			skipOptionalAnnotation()
		end
		return names, lines
	end

	-- Luau needs enough values for every name of a const declaration (or a
	-- call or `...` last, which may give them).
	local function checkConstValues(names, exprs, line)
		local n = #exprs
		if not ((n > 0 and isMultiValue(exprs[n])) or n == #names) then
			failAt(line, "Missing initializer in const declaration")
		end
	end

	-- After `local` or `const` (which started on `line`): `function name
	-- body`, or names and values.
	local ALLOWED_METAMETHODS = {
		__init = true, __call = true, __concat = true, __unm = true, __add = true, __sub = true,
		__mul = true, __div = true, __mod = true, __pow = true, __tostring = true, __eq = true,
		__lt = true, __le = true, __iter = true, __len = true, __idiv = true,
	}
	local REFUSED_METAMETHODS = { __index = true, __newindex = true, __mode = true, __metatable = true, __type = true }

	-- Whether `class Name` or `open class` starts at token i.
	local function atClass(i)
		if K[i] ~= "name" or K[i + 1] ~= "name" then
			return false
		end
		return V[i] == "class" or (V[i] == "open" and V[i + 1] == "class")
	end

	-- A class declaration, with `class` (and `open`) just read. `mode` says
	-- what the class's name is: "assign" for a bare `class A` (it assigns
	-- the local or global A), or "local", "const" or "export".
	local function classDeclaration(line, mode, isOpen)
		usesClasses = true
		local name = expectName("class name")
		local super = nil
		if K[p] == "name" and V[p] == "extends" then
			p += 1
			if K[p] ~= "name" then
				failAt(L[p], format("Expected identifier when parsing class reference expression, got %s", quoted(p)))
			end
			super = resolve(expectName())
			local superLine = L[p]
			if accept(".") then
				local key = expectName()
				if inMethodBody and isPrivateName(key) then
					super = privateAccess(super, key, superLine)
				else
					super = { k = "Index", obj = super, key = { k = "Const", value = key }, line = superLine }
				end
			elseif K[p] == "[" then
				local open = p
				p += 1
				local key = expr()
				expectMatch("]", open)
				super = { k = "Index", obj = super, key = key, line = superLine }
			end
		end
		-- A hidden local holds the class for the private accesses in its
		-- methods; then the class's own name, which the methods can see.
		classCount += 1
		local hidden = newLocals({ "\0class" .. classCount })
		activate(hidden)
		local target, var = nil, nil
		if mode == "assign" then
			target = resolve(name)
			checkNotConst(target, line)
		else
			local vars = newLocals({ name })
			vars[1].const = mode ~= "local"
			activate(vars)
			var = vars[1]
		end

		local info = { name = name, hidden = hidden[1].name, privateFields = {}, privateMethods = {} }
		local members, memberNames, fields = {}, {}, {}
		local privateFieldCount, privateMethodCount = 0, 0
		classStack[#classStack + 1] = info
		while K[p] ~= "end" do
			local private, qualified = false, false
			if K[p] == "name" and (V[p] == "public" or V[p] == "private") then
				private = V[p] == "private"
				qualified = true
				p += 1
			end
			if K[p] == "function" then
				local open = p
				local methodLine = L[p]
				p += 1
				local nameLine = L[p]
				local method = expectName("method name")
				if private then
					if sub(method, 1, 1) ~= "_" then
						failAt(nameLine, "Private class properties must begin with '_'")
					elseif sub(method, 2, 2) == "_" then
						failAt(nameLine, "Private class properties cannot start with '__'")
					end
				elseif isPrivateName(method) then
					failAt(nameLine, "Public class properties cannot begin with '_'")
				elseif sub(method, 1, 2) == "__" and not ALLOWED_METAMETHODS[method] then
					if REFUSED_METAMETHODS[method] then
						failAt(nameLine, format("Classes cannot define '%s' as a metamethod", method))
					end
					failAt(nameLine, format("Cannot use '%s' as a method name: names starting with '__' are reserved", method))
				end
				if memberNames[method] then
					failAt(nameLine, format("Duplicate class member '%s'", method))
				end
				memberNames[method] = true
				local slot = nil
				if private then
					privateMethodCount += 1
					if privateMethodCount > 255 then
						failAt(nameLine, "Exceeded the maximum of 255 private methods in a class")
					end
					slot = privateMethodCount
					info.privateMethods[method] = slot
				end
				local outer = inMethodBody
				inMethodBody = true
				local func = funcBody(false, method, methodLine, open, true)
				inMethodBody = outer
				members[#members + 1] = { name = method, slot = slot, func = func }
			elseif qualified then
				local nameLine = L[p]
				local field = expectName("class property name")
				skipOptionalAnnotation()
				if private then
					if sub(field, 1, 1) ~= "_" then
						failAt(nameLine, "Private class properties must begin with '_'")
					elseif sub(field, 2, 2) == "_" then
						failAt(nameLine, "Private class properties cannot start with '__'")
					end
				elseif isPrivateName(field) then
					failAt(nameLine, "Public class properties cannot begin with '_'")
				elseif sub(field, 1, 2) == "__" then
					failAt(nameLine, "Class properties cannot start with '__'")
				end
				if memberNames[field] then
					failAt(nameLine, format("Duplicate class member '%s'", field))
				end
				memberNames[field] = true
				if private then
					privateFieldCount += 1
					if privateFieldCount > 255 then
						failAt(nameLine, "Exceeded the maximum of 255 private fields in a class")
					end
					info.privateFields[field] = privateFieldCount
				else
					fields[#fields + 1] = field
				end
			elseif K[p] == "eof" then
				failAt(L[p], "Expected 'end' when parsing class, got <eof>")
			else
				failAt(L[p], "Only class properties and functions can be declared within a class")
			end
		end
		p += 1 -- 'end'
		classStack[#classStack] = nil
		return {
			k = "Class",
			name = name,
			target = target,
			var = var,
			hidden = hidden[1],
			super = super,
			open = isOpen,
			fields = fields,
			memberNames = memberNames,
			privateFields = privateFieldCount,
			members = members,
			line = line,
		}
	end

	local function localDeclaration(line, isConst, hasAttributes)
		if atClass(p) then
			if hasAttributes then
				failAt(L[p], "Attributes are not supported on class declarations")
			end
			local isOpen = V[p] == "open"
			p += isOpen and 2 or 1
			return classDeclaration(line, isConst and "const" or "local", isOpen)
		end
		if accept("function") then
			local open = functionOpener()
			local name = expectName("variable name")
			local vars = newLocals({ name })
			vars[1].const = isConst
			activate(vars) -- visible inside its own body, for recursion
			vars[1].defining = true
			local func = funcBody(false, name, line, open)
			vars[1].defining = nil
			return { k = "LocalFunction", var = vars[1], func = func }
		end
		if hasAttributes then
			failAt(L[p], format("Expected 'function' after local declaration with attribute, but got %s instead", quoted(p)))
		end
		local names = nameList()
		local exprs = {}
		if accept("=") then
			exprs = exprList()
		end
		if isConst then
			checkConstValues(names, exprs, line)
		end
		local vars = newLocals(names)
		-- Locals past the last value are nil, unless that value is a call or
		-- `...` (which may give more values): Luau folds them as constants.
		local last = exprs[#exprs]
		local nilPast = not (last and (last.k == "Call" or last.k == "Method" or last.k == "Vararg"))
		for i, var in vars do
			var.const = isConst
			var.parsedInit = exprs[i] -- see constTruth
			var.nilInit = exprs[i] == nil and nilPast -- see constValue
		end
		activate(vars) -- activated after the values, so `local x = x` works
		return { k = "Local", vars = vars, exprs = exprs }
	end

	-- What exports need at the end of the main chunk: whether a top-level
	-- `return` was parsed, and whether one is compiled (not in code a
	-- constant condition skips); whether a top-level `export type` was seen.
	local mainFs, nesting = nil, 0
	local mainReturnParsed, typeExported = false, false

	local function exportTarget(name, line)
		return { k = "Index", obj = { k = "LocalVar", var = exports.var }, key = { k = "Const", value = name }, line = line }
	end

	-- export local / export const / export function, with `export` (on
	-- `line`) just read. An exported local lives in a table the main chunk
	-- creates at the first export: reading or writing it reads or writes the
	-- table (see resolve). An exported function is a const local, put in the
	-- table when the chunk ends; then the chunk returns the table, frozen.
	local function exportStatement(line, hasAttributes)
		if fs ~= mainFs or nesting ~= 1 then
			failAt(line, "'export' may only be applied to top-level statements")
		elseif mainReturnParsed then
			failAt(line, "Exporting values is not compatible with top-level return (export/return conflict)")
		elseif hasAttributes and K[p] ~= "function" then
			failAt(L[p], format("Expected 'function' after export declaration with attribute, but got %s instead", quoted(p)))
		end
		local isClass = atClass(p)
		local isConst = K[p] == "name" and not isClass -- export const
		if (K[p] == "local" or isConst) and atClass(p + 1) then
			failAt(line, format("'export' must be followed by an identifier, 'function', or a class declaration; try removing '%s'", K[p] == "local" and "local" or "const"))
		elseif K[p] == "local" and K[p + 1] == "function" then
			failAt(line, "'export' must be followed by an identifier or 'function'; try removing 'local'")
		elseif isConst and K[p + 1] == "function" then
			failAt(line, "'export' must be followed by an identifier or 'function'")
		end
		local prelude = nil
		if not exports then
			local vars = newLocals({ EXPORTS_NAME })
			activate(vars)
			exports = { var = vars[1], names = {}, functions = {}, order = {} }
			prelude = { k = "Local", vars = vars, exprs = { { k = "Table", items = {} } }, line = line }
		end
		local function claim(name, nameLine)
			if exports.names[name] then
				failAt(nameLine, format("Duplicate exported identifier '%s'", name))
			end
			exports.names[name] = true
		end

		local node
		if isClass then
			local isOpen = V[p] == "open"
			p += isOpen and 2 or 1
			local nameLine, name = L[p], V[p]
			if K[p] == "name" then
				claim(name, nameLine)
			end
			node = classDeclaration(line, "export", isOpen)
			exports.functions[#exports.functions + 1] = node.var
			exports.order[#exports.order + 1] = { line = nameLine, name = name }
		elseif accept("function") then
			local open = functionOpener()
			local nameLine = L[p]
			local name = expectName("variable name")
			local vars = newLocals({ name })
			vars[1].const = true
			activate(vars)
			node = { k = "LocalFunction", var = vars[1], func = funcBody(false, name, line, open) }
			claim(name, nameLine)
			exports.functions[#exports.functions + 1] = vars[1]
			exports.order[#exports.order + 1] = { line = nameLine, name = name }
		else
			p += 1 -- 'local' or 'const'
			local names, nameLines = nameList()
			local exprs = {}
			if accept("=") then
				exprs = exprList()
			end
			if isConst then
				checkConstValues(names, exprs, line)
			end
			local targets = {}
			for i, name in names do
				claim(name, nameLines[i])
				targets[i] = exportTarget(name, line)
			end
			exports.order[#exports.order + 1] = { line = line, count = #names }
			local vars = newLocals(names)
			for _, var in vars do
				var.exported = true -- see resolve
				var.const = isConst
			end
			activate(vars)
			node = { k = "Assign", targets = targets, exprs = exprs } -- with no values, each is nil
		end
		node.prelude = prelude
		return node
	end

	local ifStatement

	-- After an if statement's `then` block (`thenToken` is its `then`):
	-- `elseif ...`, `else block` or nothing, then `end`. Returns the else
	-- block.
	local function elsePart(line, thenToken)
		local elseBlock = nil
		if K[p] == "elseif" then
			p += 1
			deeper("elseif") -- Luau parses each elseif as an if inside the last
			local nestedLine = L[p]
			local nested = ifStatement(line)
			nested.line = nestedLine
			elseBlock = { nested }
		else
			local open = thenToken
			if accept("else") then
				open = p - 1
				elseBlock = block()
			end
			expectEnd("end", open)
		end
		return elseBlock
	end

	-- After `if` or `elseif`, up to and including `end`. The if statement
	-- started on `line`.
	ifStatement = function(line)
		if bindingFollows() then
			-- `if local x = value then ... else ... end` is
			-- `do local x = value if x then ... else ... end end`, with x
			-- visible only in the then block.
			local var, value, valueLine = conditionBinding("if")
			local thenToken = p
			expect("then", "if statement")
			local saved = fs.nactive
			activate({ var })
			guard(value, false)
			local thenBlock = block()
			unguard()
			fs.nactive = saved
			guard(value, true)
			local elseBlock = elsePart(line, thenToken)
			unguard()
			return {
				k = "Do",
				body = {
					{ k = "Local", vars = { var }, exprs = { value }, line = valueLine },
					{ k = "If", conds = { { k = "LocalVar", var = var } }, blocks = { thenBlock }, elseBlock = elseBlock, line = valueLine },
				},
				line = valueLine,
			}
		end

		local conds, blocks = {}, {}
		local elseBlock = nil
		local endOpen
		repeat
			local cond = expr()
			endOpen = p
			expect("then", "if statement")
			conds[#conds + 1] = cond
			guard(cond, false)
			blocks[#blocks + 1] = block()
			unguard()
			guard(cond, true) -- what follows runs only if this is not constant true
			if K[p] == "elseif" and bindingFollows(p + 1) then
				p += 1
				deeper("elseif")
				local nestedLine = L[p]
				local nested = ifStatement(line)
				nested.line = nestedLine
				unguard(#conds)
				return { k = "If", conds = conds, blocks = blocks, elseBlock = { nested } }
			end
		until not (accept("elseif") and (deeper("elseif") or true))
		if accept("else") then
			endOpen = p - 1
			elseBlock = block()
		end
		unguard(#conds)
		expectEnd("end", endOpen)
		return { k = "If", conds = conds, blocks = blocks, elseBlock = elseBlock }
	end

	local function statement()
		local hasAttributes = false
		statementStart = p
		if K[p] == "attribute" or K[p] == "@[" then
			skipAttributes() -- e.g. @native function f() / @native local function f()
			hasAttributes = true
			local k = K[p]
			if not (k == "function" or k == "local" or (k == "name" and (V[p] == "export" or V[p] == "const"))) then
				failAt(
					L[p],
					format(
						"Expected 'function', 'local function', 'const function', 'declare function' or a function type declaration after attribute, but got %s instead",
						quoted(p)
					)
				)
			end
		end
		local line = L[p]
		local k = K[p]

		if k == ";" then
			failAt(L[p], "Expected identifier when parsing expression, got ';'")
		elseif k == "if" then
			p += 1
			return ifStatement(line)
		elseif k == "while" then
			p += 1
			if bindingFollows() then
				-- `while local x = value do ... end` is `while true do local
				-- x = value if not x then break end ... end`: the value is
				-- read again each time round, and each time is a new local.
				local var, value, valueLine = conditionBinding("while")
				local open = p
				expect("do", "while loop")
				local saved = fs.nactive
				activate({ var })
				guard(value, false)
				local body = loopBody()
				unguard()
				fs.nactive = saved
				expectEnd("end", open)
				local test = { k = "Unary", op = "not", operand = { k = "LocalVar", var = var }, line = valueLine }
				table.insert(body, 1, { k = "Local", vars = { var }, exprs = { value }, line = valueLine })
				table.insert(body, 2, { k = "If", conds = { test }, blocks = { { { k = "Break", line = valueLine } } }, line = valueLine })
				return { k = "While", cond = { k = "Const", value = true }, body = body, line = valueLine }
			end
			local cond = expr()
			local open = p
			expect("do", "while loop")
			guard(cond, false)
			local body = loopBody()
			unguard()
			expectEnd("end", open)
			return { k = "While", cond = cond, body = body }
		elseif k == "do" then
			local open = p
			p += 1
			local body = block()
			expectEnd("end", open)
			return { k = "Do", body = body }
		elseif k == "for" then
			p += 1
			local names = nameList()
			if #names == 1 and accept("=") then
				local start = expr()
				expect(",", "index range")
				local errorLine = L[p] -- Luau reports a bad bound on the last bound's line
				local limit = expr()
				local step = nil
				if accept(",") then
					errorLine = L[p]
					step = expr()
				end
				local open = p
				expect("do", "for loop")
				local saved = fs.nactive
				local vars = newLocals(names)
				activate(vars)
				local body = loopBody()
				fs.nactive = saved
				expectEnd("end", open)
				return { k = "NumericFor", var = vars[1], start = start, limit = limit, step = step, body = body, errorLine = errorLine }
			end
			expect("in", "for loop")
			local errorLine = L[p] -- "attempt to iterate over a nil value" names this line
			local exprs = exprList()
			local open = p
			expect("do", "for loop")
			local saved = fs.nactive
			local vars = newLocals(names)
			activate(vars)
			local body = loopBody()
			fs.nactive = saved
			expectEnd("end", open)
			return { k = "GenericFor", vars = vars, exprs = exprs, body = body, errorLine = errorLine }
		elseif k == "repeat" then
			local open = p
			p += 1
			local saved = fs.nactive
			fs.loops += 1
			local loops = fs.loopStack
			local loop = { isRepeat = true, index = 0, continues = {} }
			loops[#loops + 1] = loop
			local body = statements(loop) -- `until` can see the body's locals
			loops[#loops] = nil
			fs.loops -= 1
			expectEnd("until", open)
			-- Luau's compiler refuses a condition that reads a local the first
			-- `continue` it compiles skips: one declared after the statement
			-- holding it. Note what the condition reads; check once it is
			-- known which continue that is.
			local outerWatched, outerRefs = watched, watchedRefs
			local condLine = L[p]
			if #loop.continues > 0 then
				watched, watchedRefs = {}, {}
				for i, s in body do
					if s.k == "Local" then
						for _, var in s.vars do
							watched[var] = i
						end
					elseif s.k == "LocalFunction" then
						watched[s.var] = i
					end
				end
				repeatChecks[#repeatChecks + 1] = { continues = loop.continues, declaredAt = watched, refs = watchedRefs, line = condLine }
			end
			local cond = expr()
			watched, watchedRefs = outerWatched, outerRefs
			fs.nactive = saved
			return { k = "Repeat", body = body, cond = cond }
		elseif k == "function" then
			local open = p
			p += 1
			local name = expectName("function name")
			local fullName = name
			local target = resolve(name)
			local isMethod = false
			while K[p] == "." or K[p] == ":" do
				isMethod = K[p] == ":"
				p += 1
				local key = expectName(if isMethod then "method name" else "field name")
				fullName ..= (isMethod and ":" or ".") .. key
				target = { k = "Index", obj = target, key = { k = "Const", value = key } }
				if isMethod then
					break
				end
			end
			checkNotConst(target, line)
			return { k = "Assign", targets = { target }, exprs = { funcBody(isMethod, fullName, line, open) } }
		elseif k == "local" then
			p += 1
			return localDeclaration(line, false, hasAttributes)
		elseif k == "break" then
			if fs.loops == 0 then
				failAt(L[p], "break statement must be inside a loop")
			end
			p += 1
			return { k = "Break" }
		elseif k == "name" then
			local word = V[p]
			local nextKind = K[p + 1]
			local isName = CONTINUE_IS_NAME[nextKind] or (nextKind == "<" and K[p + 2] == "<")
			if word == "continue" and not isName then
				if fs.loops == 0 then
					failAt(L[p], "continue statement must be inside a loop")
				end
				p += 1
				local loop = fs.loopStack[#fs.loopStack]
				if loop.isRepeat then
					loop.continues[#loop.continues + 1] = { index = loop.index, line = line, guards = clone(guards) }
				end
				return { k = "Continue" }
			elseif word == "const" and (hasAttributes or not isName) then
				p += 1
				return localDeclaration(line, true, hasAttributes)
			elseif not hasAttributes and atClass(p) then
				local isOpen = word == "open"
				p += isOpen and 2 or 1
				return classDeclaration(line, "assign", isOpen)
			elseif word == "export" and (hasAttributes or nextKind == "local" or nextKind == "function" or (nextKind == "name" and V[p + 1] == "const") or atClass(p + 1)) then
				p += 1
				return exportStatement(line, hasAttributes)
			end
			-- type declarations: [export] type Name<T> = ...   /   type function ...
			local isExport = word == "export" and K[p + 1] == "name" and V[p + 1] == "type"
			if isExport or (word == "type" and not isName) then
				p += isExport and 2 or 1
				if accept("function") then
					-- A type function runs only during type checking: parse it and drop it.
					local open = p - 1
					local typeFunctionLine = L[p]
					expectName("type function name")
					local savedFs = fs
					funcBody(false, nil, typeFunctionLine, open)
					fs = savedFs
				else
					expectName("type name")
					if K[p] == "<" then
						skipGenericParams()
					end
					expect("=", "type alias")
					parseType()
					-- A module that exports types and returns nothing returns an
					-- empty frozen table (see parse's end).
					if isExport and fs == mainFs and nesting == 1 then
						typeExported = true
					end
				end
				return nil
			end
		end

		-- Expression statement: a call, or an assignment.
		local e = suffixedExpr()
		if e.k == "Call" or e.k == "Method" then
			return { k = "CallStatement", call = e } -- a call ends the statement, even before `=`
		end
		if K[p] == "=" or K[p] == "," then
			checkNotConst(e, line)
			checkAssignable(e, line)
			local targets = { e }
			while accept(",") do
				local targetLine = L[p]
				local target = suffixedExpr()
				checkNotConst(target, targetLine)
				checkAssignable(target, targetLine)
				targets[#targets + 1] = target
			end
			if K[p] ~= "=" then
				failAt(L[p], format("Expected '=' when parsing assignment, got %s", quoted(p)))
			end
			p += 1
			local exprs = exprList()
			return { k = "Assign", targets = targets, exprs = exprs }
		end
		local op = COMPOUND_OPS[K[p]]
		if op then
			checkNotConst(e, line)
			checkAssignable(e, line)
			p += 1
			return { k = "CompoundAssign", target = e, op = op, value = expr() }
		end
		if K[statementStart] == "name" and p == statementStart + 1 then
			if V[statementStart] == "open" then
				failAt(line, "Incomplete statement: expected a class definition after 'open'")
			elseif V[statementStart] == "class" then
				failAt(L[p], format("Expected identifier when parsing class name, got %s", quoted(p)))
			end
		end
		failAt(line, "Incomplete statement: expected assignment or a function call")
	end

	-- `loop`, if given, is the repeat loop whose body this is: it learns
	-- the index of each statement as it is parsed.
	statements = function(loop)
		local list = {}
		local outerDepth = depth
		nesting += 1
		while not BLOCK_END[K[p]] do
			local line = L[p]
			depth = outerDepth
			deeper("block")
			if K[p] == "return" then
				p += 1
				local exprs = {}
				if not BLOCK_END[K[p]] and K[p] ~= ";" then
					exprs = exprList()
				end
				if fs == mainFs then
					if exports then
						failAt(line, "Exporting values is not compatible with top-level return (export/return conflict)")
					end
					mainReturnParsed = true
					mainReturns[#mainReturns + 1] = clone(guards)
				end
				accept(";")
				list[#list + 1] = { k = "Return", exprs = exprs, line = line }
				break -- nothing may follow it: the block's end must
			end
			if loop then
				loop.index = #list + 1
			end
			local s = statement()
			accept(";")
			if s then
				s.line = s.errorLine or s.line or line -- used to put the script's line in runtime errors
				if s.prelude then
					list[#list + 1] = s.prelude
					s.prelude = nil
				end
				list[#list + 1] = s
				-- As after return, nothing may follow break or continue.
				if s.k == "Break" or s.k == "Continue" then
					break
				end
			end
		end
		nesting -= 1
		depth = outerDepth
		return list
	end

	block = function()
		local saved = fs.nactive
		local list = statements()
		fs.nactive = saved
		return list
	end

	-- The whole chunk is the body of a vararg function.
	local main = openFunction()
	main.isVararg = true
	mainFs = main
	local body = block()
	if K[p] ~= "eof" then
		failAt(L[p], format("Expected <eof>, got %s", quoted(p)))
	end
	-- Private accesses: the innermost class around each that declares the
	-- name is the one it reads.
	for _, node in privateNodes do
		for _, entry in node.refs do
			local info = entry.info
			local slot = info.privateFields[node.name]
			local static = false
			if not slot then
				slot = info.privateMethods[node.name]
				static = true
			end
			if slot then
				node.owner, node.slot, node.static = entry.ref, slot, static
				break
			end
		end
		if not node.owner then
			failAt(node.line, "Attempt to access undefined private field")
		elseif node.assigned and node.static then
			failAt(node.line, "Attempt to assign static field of a class")
		end
		node.refs = nil
	end
	if usesClasses then
		for _, node in swapGlobals do
			if not node.written then
				node.k = "ClassGlobal"
			end
		end
	end
	local foldedLocals = {} -- constant locals a continue skips, read by closures in the condition
	for _, check in repeatChecks do
		for _, cont in check.continues do
			if isLive(cont.guards) then
				for _, ref in check.refs do
					local var = ref.var
					-- A closure reads a constant local's value, not the
					-- local, so it captures only a local that is not:
					-- the value is there even when `continue` skipped the
					-- declaration.
					if check.declaredAt[var] <= cont.index then
						continue
					elseif ref.upvalue and constValue({ k = "LocalVar", var = var }) then
						foldedLocals[var] = true
					else
						error(
							format(
								"%s:%d: Local %s used in the repeat..until condition is undefined because continue statement on line %d jumps over it",
								chunkName,
								check.line,
								var.name,
								cont.line
							),
							0
						)
					end
				end
				break
			end
		end
	end
	if next(foldedLocals) then
		for node, var in upvalueVars do
			if foldedLocals[var] then
				local _, value = constValue(node)
				node.k, node.index, node.value = "Const", nil, value
			end
		end
	end
	if forClosures and not usesClasses and not exports then
		-- For the closure compiler. A captured local that nothing assigns to
		-- after its declaration is captured by value: no box to allocate and
		-- none to read through. (A local function that refers to itself is
		-- captured before it has its value, so it keeps its box.) And a
		-- local that is a constant is read as that constant.
		for node, var in upvalueVars do
			if node.k == "Upvalue" and not var.reassigned and not var.selfCaptured then
				local folds, value = constValue(node)
				if folds then
					node.k, node.index, node.value = "Const", nil, value
				else
					node.direct = true
				end
				var.captured = false
			end
		end
		for _, node in localRefs do
			if node.k == "LocalVar" and not node.var.reassigned then
				local folds, value = constValue(node)
				if folds then
					node.k, node.var, node.value = "Const", nil, value
				end
			end
		end
	end
	if exports then
		-- Luau keeps every export in a register of the main chunk: an
		-- exported function as a local (at most 200 locals), an exported
		-- local only in a register (at most 255), and the export table as a
		-- local made at the first exported local, or else at the end.
		local registers, locals, tableMade = 0, 0, false
		local function outOfRegisters(count, line)
			if registers + count > 255 then
				failAt(line, format("Out of registers when trying to allocate %d registers: exceeded limit 255", count))
			end
			registers += count
		end
		local function pushLocal(name, line)
			if locals >= 200 then
				failAt(line, format("Out of local registers when trying to allocate %s: exceeded limit 200", name))
			end
			locals += 1
		end
		local function makeTable(line)
			if not tableMade then
				tableMade = true
				outOfRegisters(1, line)
				pushLocal("__EXP", 1)
			end
		end
		for _, entry in exports.order do
			if entry.name then
				outOfRegisters(1, entry.line)
				pushLocal(entry.name, entry.line)
			else
				outOfRegisters(entry.count, entry.line)
				makeTable(entry.line)
			end
		end
		makeTable(L[p])
		outOfRegisters(2, 1) -- for the call to table.freeze, at the main chunk's start
	end
	local mainReturnCompiled = false
	for _, list in mainReturns do
		mainReturnCompiled = mainReturnCompiled or isLive(list)
	end

	-- A module that exports values returns them in a frozen table when it
	-- reaches its end, as does one that exports types and has no top-level
	-- return (with an empty table).
	local exportTable = nil
	local lastLine = L[p]
	if exports then
		for _, var in exports.functions do
			body[#body + 1] = { k = "Assign", targets = { exportTarget(var.name, lastLine) }, exprs = { { k = "LocalVar", var = var } }, line = lastLine }
		end
		exportTable = { k = "LocalVar", var = exports.var }
	elseif typeExported and not mainReturnCompiled then
		exportTable = { k = "Table", items = {} }
	end
	if exportTable then
		local freeze = { k = "Index", obj = { k = "Global", name = "table" }, key = { k = "Const", value = "freeze" }, line = lastLine }
		body[#body + 1] = { k = "Return", exprs = { { k = "Call", fn = freeze, args = { exportTable }, line = lastLine } }, line = lastLine }
	end
	return {
		k = "Function",
		params = {},
		isVararg = true,
		body = body,
		upvals = {},
		maxSlot = main.maxSlot,
		name = "main chunk",
		line = 0,
		source = chunkName,
		usesExport = exportTable ~= nil or nil,
		usesClasses = usesClasses or nil,
	}
end

--------------------------------------------------------------------------------
-- 3. Compiler: syntax tree -> Luau closures
--------------------------------------------------------------------------------

-- What a statement returns, to tell enclosing code how control should flow.
-- nil means "carry on with the next statement".
local BREAK, CONTINUE, RETURN_ONE, RETURN_MANY = 1, 2, 3, 4
local NO_VALUES = { n = 0 }

--[[
	Runtime error locations
	-----------------------
	Every closure the compiler makes is recorded in SITES: its value is
	"ChunkName:line" when the closure belongs to a statement, call or index
	with a known line, and `true` otherwise. That costs nothing while the
	script runs.

	When a script function is entered from outside the script (by the host,
	pcall, task.spawn, an event, ...), it runs under xpcall. If an error
	happens, the handler walks up the stack, which is still intact, to the
	innermost recorded closure, and swaps this module's "Module:123:" prefix
	for the script's own "ChunkName:line:". Calls from script to script run
	directly, so recursion depth and speed are barely affected.
]]
local SITES = setmetatable({}, { __mode = "k" })
local CLASS_COMPARE = { ["<"] = "__lt", [">"] = "__lt", ["<="] = "__le", [">="] = "__le" }
local info = debug.info
local MODULE_SOURCE = info(1, "s")

local lastErrorLine = nil -- script line of the most recent error

local SITE_LINES, siteLineCount = {}, 0 -- site -> its line number, parsed once

local function siteLine(site)
	local line = SITE_LINES[site]
	if line == nil then
		line = tonumber(match(site, ":(%d+)$"))
		if siteLineCount >= 50000 then
			clear(SITE_LINES)
			siteLineCount = 0
		end
		SITE_LINES[site] = line
		siteLineCount += 1
	end
	return line
end

-- thread -> its frames when an error ended it. The key is weak, but Luau
-- keeps a weak key alive while its own value leads back to it, and a
-- script function often does (`co = coroutine.create(function() ... co ...)`).
-- So the saved frames hold only names, sources and lines; their functions
-- are in a weak-valued table, `fns`.
local DEAD_FRAMES = setmetatable({}, { __mode = "k" })
local noteFatalError -- set with the stand-ins below

-- Rewrites an error message that names this module's line to name the
-- script's. `level` is the stack level of the function that raised it.
local function relocate(message, level)
	if type(message) ~= "string" or sub(message, 1, #MODULE_SOURCE + 1) ~= MODULE_SOURCE .. ":" then
		return message
	end
	while true do
		local fn = info(level, "f")
		if fn == nil then
			return message
		end
		local site = SITES[fn]
		if site and site ~= true then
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

local function locateError(message)
	CALLEE = nil -- an error between setting it and the call it was for
	noteFatalError()
	return relocate(message, 3)
end

-- The same for an error that a script's own pcall is catching: it is not
-- fatal to the thread, so there are no frames to keep.
local function locateCaught(message)
	CALLEE = nil
	return relocate(message, 3)
end

local function finishProtected(ok, ...)
	if ok then
		return ...
	end
	error((...), 0)
end

local function protect(run, ...)
	return finishProtected(xpcall(run, locateError, ...))
end

local FINISH_LINE = info(finishProtected, "l")

--[[
	getfenv / setfenv
	-----------------
	Each script function instance keeps its environment in its own upvalue
	table, so setfenv can change one function, even while it runs, and the
	functions it creates afterwards inherit the change, as in native Luau.

	A script function is recognised by where it is defined (ENTRY_LINES and
	RUN_LINE below), so nothing extra is stored per closure. Its environment
	is read or written by calling it with ENV_SENTINEL, which scripts cannot
	reach.

	Scripts that look up getfenv/setfenv get stand-ins that understand
	script functions and levels. When the environment holds the real
	getfenv/setfenv, non-script functions and level 0 go to them; otherwise
	those raise an error, so a sandboxed script cannot reach host
	environments. This module never names getfenv/setfenv as globals, which
	keeps Luau's optimisations on for it.
]]
local ENV_SENTINEL = {}
local ENTRY_LINES, ENTRY_KNOWN, RUN_LINE = {}, {}, nil -- filled in as script functions are made (entry has several forms)

-- What a function on the stack is, cached per function so that walking the
-- stack costs one debug.info call a frame: one of the KIND_ numbers for this
-- module's own functions, or the source of any other function.
local KIND_OTHER, KIND_ENTRY, KIND_RUN, KIND_FINISH = 0, 1, 2, 3
local FRAME_KINDS = setmetatable({}, { __mode = "k" })

local function frameKind(fn)
	local kind = FRAME_KINDS[fn]
	if kind == nil then
		local source, defined = info(fn, "sl")
		if source ~= MODULE_SOURCE then
			kind = source
		elseif ENTRY_LINES[defined] then
			kind = KIND_ENTRY
		elseif defined == RUN_LINE then
			kind = KIND_RUN
		elseif defined == FINISH_LINE then
			kind = KIND_FINISH
		else
			kind = KIND_OTHER
		end
		if RUN_LINE ~= nil then -- before the first script function, entry and run are unknown
			FRAME_KINDS[fn] = kind
		end
	end
	return kind
end

local function isScriptFunction(fn)
	return type(fn) == "function" and frameKind(fn) == KIND_ENTRY
end

-- Finds the function `level` levels above the caller of a stand-in, counting
-- each script function call once and every other frame once. Returns the
-- function and whether it is a script function, or nil past the stack's end.
local function frameAtLevel(level)
	local count = 0
	-- After a `run` frame (a script function entered from outside the
	-- script, whose body runs under xpcall), the frames up to and including
	-- its own entry function belong to the same call: "skip" them, or "want"
	-- the entry function if this call is the requested level.
	local pending = nil
	local i = 3 -- 1 is this function and 2 the stand-in that called it
	while true do
		local fn = info(i, "f")
		if fn == nil then
			return nil
		end
		local kind = frameKind(fn)
		if pending then
			if kind == KIND_ENTRY then
				if pending == "want" then
					return fn, true
				end
				pending = nil
			end
		elseif type(kind) == "number" then
			if kind == KIND_RUN then
				count += 1
				pending = if count == level then "want" else "skip"
			elseif kind == KIND_ENTRY then
				count += 1
				if count == level then
					return fn, true
				end
			end
		else
			count += 1
			if count == level then
				return fn, false
			end
		end
		i += 1
	end
end

--[[
	error, debug.traceback, debug.info
	----------------------------------
	The real ones would describe this module's closures. Scripts get stand-ins
	that describe the script instead: its own functions, names and lines,
	with the host's frames below them, as native Luau would show.
]]
local INFO_SENTINEL = {}

-- Lists the frames above the stand-in that called this, innermost first, up
-- to `limit` of them, or from stack level `start` if given, or the frames of
-- `thread` (another coroutine) from its innermost one. A script function call
-- is one frame, { fn, line }; every other function is
-- { host = true, fn, source, line, name }.
local function collectFrames(limit, thread, start)
	local frames, count = {}, 0
	local pendingLine = nil -- line of the innermost script closure since the last frame
	local inRun = false -- between a `run` frame and the entry function it belongs to
	local unwound = false -- passed finishProtected: the failing frames are gone
	local i = if thread then 0 else start or 3 -- 1 is this function and 2 the stand-in that called it
	while count < limit do
		local fn = if thread then info(thread, i, "f") else info(i, "f")
		if fn == nil then
			break
		end
		local kind = frameKind(fn)
		if kind == KIND_OTHER then
			if pendingLine == nil then
				local site = SITES[fn]
				if site and site ~= true then
					pendingLine = siteLine(site)
				end
			end
		elseif kind == KIND_ENTRY then
			count += 1
			frames[count] = { fn = fn, line = pendingLine or (unwound and lastErrorLine) or -1 }
			pendingLine, inRun, unwound = nil, false, false
		elseif kind == KIND_RUN then
			inRun = true
		elseif kind == KIND_FINISH then
			unwound = true
		elseif not inRun then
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
	local inRun, unwound = false, false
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
				if site and site ~= true then
					pendingLine = siteLine(site)
				end
			end
		elseif kind == KIND_ENTRY then
			count += 1
			if count == level then
				return fn, nil, pendingLine or (unwound and lastErrorLine) or -1, i - 1
			end
			pendingLine, inRun, unwound = nil, false, false
		elseif kind == KIND_RUN then
			inRun = true
		elseif kind == KIND_FINISH then
			unwound = true
		elseif not inRun then
			count += 1
			if count == level then
				return fn, kind, info(i, "l"), i - 1
			end
		end
		i += 1
	end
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

-- Called by the error handler, locateError: when nothing on this thread
-- will catch the error, the thread dies with it. Native Luau keeps a dead
-- thread's frames where the error happened, for debug.traceback(thread) and
-- debug.info(thread, ...), but here they unwind to the outermost script call
-- first, so they are listed now. A caught error costs a walk up to the
-- pcall that catches it.
noteFatalError = function()
	-- 1 is this function, 2 locateError and 3 the function that raised the error.
	if info(3, "f") == error and info(4, "f") == finishProtected then
		return -- the error raised again on its way out: listed when first raised
	end
	local i, protecting = 4, false
	while true do
		local fn = info(i, "f")
		if fn == nil then
			break
		elseif protecting then
			if fn ~= protect then
				return -- a pcall or xpcall of the script's or the host's catches it
			end
			protecting = false
		end
		if fn == pcall or fn == xpcall then
			protecting = true -- unless it is this module's own, called by protect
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

local ARITHMETIC = {
	["+"] = function(a, b) return a + b end,
	["-"] = function(a, b) return a - b end,
	["*"] = function(a, b) return a * b end,
	["/"] = function(a, b) return a / b end,
	["//"] = function(a, b) return a // b end,
	["%"] = function(a, b) return a % b end,
	["^"] = function(a, b) return a ^ b end,
	[".."] = function(a, b) return a .. b end,
}

-- What __iter gave: Luau calls it, so nil is not something to iterate over
-- but something that cannot be called.
local function checkIterator(f, ...)
	if f == nil then
		error("attempt to call a nil value")
	end
	return f, ...
end

-- Luau iterates a table directly (`for k, v in t do`). Resolve that here
-- so the loops below always get a normal iterator function.
local function getIterator(f, s, c)
	if type(f) == "table" then
		local mt = getmetatable(f)
		if type(mt) == "table" then
			if mt.__iter then
				return checkIterator(mt.__iter(f))
			elseif mt.__call then
				return f, s, c
			end
		end
		return next, f, nil
	end
	return f, s, c
end

-- Creates a compiler whose global reads and writes go to `env`. With a
-- limiter's state, every script function's start and every loop's turn
-- runs `check` (see "Execution limits" in the sandbox code); without one,
-- the closures are exactly those of an unlimited load.
local function newCompiler(chunkName, usesClasses, limitState)
	local compileExpr, compileMulti, compileBlock, compileFunction

	local check = if limitState then newTick(limitState) else nil
	-- How a script function called from outside the script runs its body:
	-- under protect, and with a limiter, a stop the script caught is raised
	-- again on the way out.
	local enter = if limitState
		then function(run, ...)
			return reraise(limitState, protect(run, ...))
		end
		else protect
	local CHECK_NODE = { k = "Check" }
	-- A loop body with the check first. Never changes `nodes`, which belongs
	-- to the proto and may be loaded again without a limiter.
	local function withCheck(nodes)
		if not check then
			return nodes
		end
		local out = { CHECK_NODE }
		table.move(nodes, 1, #nodes, 2, out)
		return out
	end

	-- A statement list with each `do ... end` (and what `if local` and the
	-- like are parsed into) spliced into it. Locals already have their
	-- slots, so this changes nothing but the closures nested per block:
	-- recursion through such code then takes no extra Luau stack frames.
	local function flatten(nodes)
		local hasDo = false
		for _, node in nodes do
			if node.k == "Do" then
				hasDo = true
				break
			end
		end
		if not hasDo then
			return nodes
		end
		local out = {}
		local function add(list)
			for _, node in list do
				if node.k == "Do" then
					add(node.body)
				else
					out[#out + 1] = node
				end
			end
		end
		add(nodes)
		return out
	end

	-- Where the function being compiled keeps its environment: index
	-- `envIndex` of its upvalue table (just after its upvalue boxes).
	local envIndex = 1

	-- Records a closure in SITES (see "Runtime error locations" above). The
	-- innermost node wins, because it is compiled, and so recorded, first.
	local function mark(fn, line)
		local old = SITES[fn]
		if line and (old == nil or old == true) then
			SITES[fn] = chunkName .. ":" .. line
		elseif old == nil then
			SITES[fn] = true
		end
		return fn
	end

	-- The frame slot of a plain (not captured) local, or nil.
	-- Field names read through `adapt` (see compileIndex).
	local FENV_KEYS = FENV_NAMES -- getfenv, setfenv, error, debug

	local function localSlot(node)
		if node.k == "LocalVar" and not node.var.captured then
			return node.var.slot
		end
		return nil
	end

	-- `d = a op b` where `a` is a plain local and `b` a plain local or a
	-- constant: the operator and the store in one closure (nil if the value
	-- is not of that shape).
	local function fusedStore(slot, valueNode)
		if valueNode.k ~= "Binary" then
			return nil
		end
		local a, op, right = localSlot(valueNode.left), valueNode.op, valueNode.right
		if not a then
			return nil
		end
		local fn
		if right.k == "Const" then
			local c = right.value
			if op == "+" then fn = function(r) r[slot] = r[a] + c end
			elseif op == "-" then fn = function(r) r[slot] = r[a] - c end
			elseif op == "*" then fn = function(r) r[slot] = r[a] * c end
			elseif op == "/" then fn = function(r) r[slot] = r[a] / c end
			elseif op == "//" then fn = function(r) r[slot] = r[a] // c end
			elseif op == "%" then fn = function(r) r[slot] = r[a] % c end
			elseif op == "^" then fn = function(r) r[slot] = r[a] ^ c end
			elseif op == ".." then fn = function(r) r[slot] = r[a] .. c end
			end
		else
			local b = localSlot(right)
			if not b then
				return nil
			end
			if op == "+" then fn = function(r) r[slot] = r[a] + r[b] end
			elseif op == "-" then fn = function(r) r[slot] = r[a] - r[b] end
			elseif op == "*" then fn = function(r) r[slot] = r[a] * r[b] end
			elseif op == "/" then fn = function(r) r[slot] = r[a] / r[b] end
			elseif op == "//" then fn = function(r) r[slot] = r[a] // r[b] end
			elseif op == "%" then fn = function(r) r[slot] = r[a] % r[b] end
			elseif op == "^" then fn = function(r) r[slot] = r[a] ^ r[b] end
			elseif op == ".." then fn = function(r) r[slot] = r[a] .. r[b] end
			end
		end
		return fn and mark(fn, valueNode.line)
	end

	-- Compiles a list of expressions where the last one may expand to many
	-- values (as in call arguments, `return a, f()` or `local a, b = f()`).
	-- The result returns a table of the values, and how many there are.
	local function compileList(nodes)
		local n = #nodes
		local items = {}
		for i, node in nodes do
			items[i] = if i == n then compileMulti(node) else compileExpr(node)
		end
		if n > 0 and isMultiValue(nodes[n]) then
			local last = items[n]
			if n == 1 then
				return function(r)
					local values = pack(last(r))
					return values, values.n
				end
			end
			local fixed = n - 1
			return function(r)
				local values = create(n)
				for i = 1, fixed do
					values[i] = items[i](r)
				end
				local rest = pack(last(r))
				local restCount = rest.n
				for j = 1, restCount do
					values[fixed + j] = rest[j]
				end
				return values, fixed + restCount
			end
		end
		if n == 0 then
			return function()
				return NO_VALUES, 0
			end
		end

		-- Plain locals and constants are copied in without a closure call
		-- each: constants come with a copy of `template`, locals are read
		-- from the frame. (No expression in the list can assign to a plain
		-- local, so reading those first changes nothing.)
		local template = create(n, false)
		local localIndex, localSlots, exprIndex, exprs = {}, {}, {}, {}
		for i, node in nodes do
			local slot = localSlot(node)
			if slot then
				localIndex[#localIndex + 1], localSlots[#localSlots + 1] = i, slot
			elseif node.k == "Const" then
				template[i] = node.value
			else
				exprIndex[#exprIndex + 1], exprs[#exprs + 1] = i, items[i]
			end
		end
		local localCount, exprCount = #localIndex, #exprs
		if exprCount == 0 and localCount == n then
			return function(r)
				local values = create(n)
				for i = 1, n do
					values[i] = r[localSlots[i]]
				end
				return values, n
			end
		elseif exprCount == 0 then
			return function(r)
				local values = clone(template)
				for j = 1, localCount do
					values[localIndex[j]] = r[localSlots[j]]
				end
				return values, n
			end
		elseif exprCount < n then
			return function(r)
				local values = clone(template)
				for j = 1, localCount do
					values[localIndex[j]] = r[localSlots[j]]
				end
				for j = 1, exprCount do
					values[exprIndex[j]] = exprs[j](r)
				end
				return values, n
			end
		end

		local i1, i2, i3, i4, i5, i6, i7, i8 = unpack(items, 1, 8)
		if n == 1 then
			return function(r)
				return { (i1(r)) }, 1
			end
		elseif n == 2 then
			return function(r)
				return { i1(r), i2(r) }, 2
			end
		elseif n == 3 then
			return function(r)
				return { i1(r), i2(r), i3(r) }, 3
			end
		elseif n == 4 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r) }, 4
			end
		elseif n == 5 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r), i5(r) }, 5
			end
		elseif n == 6 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r), i5(r), i6(r) }, 6
			end
		elseif n == 7 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r), i5(r), i6(r), i7(r) }, 7
			end
		elseif n == 8 then
			return function(r)
				return { i1(r), i2(r), i3(r), i4(r), i5(r), i6(r), i7(r), i8(r) }, 8
			end
		end
		return function(r)
			local values = create(n)
			for i = 1, n do
				values[i] = items[i](r)
			end
			return values, n
		end
	end

	-- Returns f(r) that stores the values of `e` (a call or `...`) in the
	-- plain local slots `slots`, without building a table when there are few.
	local function storeMulti(slots, e)
		local count = #slots
		local s1, s2, s3, s4, s5, s6, s7, s8, s9, s10, s11, s12 = unpack(slots, 1, 12)
		if count == 2 then
			return function(r)
				r[s1], r[s2] = e(r)
			end
		elseif count == 3 then
			return function(r)
				r[s1], r[s2], r[s3] = e(r)
			end
		elseif count == 4 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4] = e(r)
			end
		elseif count == 5 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5] = e(r)
			end
		elseif count == 6 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6] = e(r)
			end
		elseif count == 7 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7] = e(r)
			end
		elseif count == 8 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8] = e(r)
			end
		elseif count == 9 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9] = e(r)
			end
		elseif count == 10 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10] = e(r)
			end
		elseif count == 11 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10], r[s11] = e(r)
			end
		elseif count == 12 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10], r[s11], r[s12] = e(r)
			end
		end
		return function(r)
			local values = { e(r) }
			for i = 1, count do
				r[slots[i]] = values[i]
			end
		end
	end

	-- Like storeMulti, for one expression per slot (2 to 6 of them). Every
	-- expression is evaluated before any slot is written.
	local function storeEach(slots, exprs)
		local count = #slots
		local s1, s2, s3, s4, s5, s6 = unpack(slots, 1, 6)
		local e1, e2, e3, e4, e5, e6 = unpack(exprs, 1, 6)
		if count == 2 then
			return function(r)
				r[s1], r[s2] = e1(r), (e2(r))
			end
		elseif count == 3 then
			return function(r)
				r[s1], r[s2], r[s3] = e1(r), e2(r), (e3(r))
			end
		elseif count == 4 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4] = e1(r), e2(r), e3(r), (e4(r))
			end
		elseif count == 5 then
			return function(r)
				r[s1], r[s2], r[s3], r[s4], r[s5] = e1(r), e2(r), e3(r), e4(r), (e5(r))
			end
		end
		return function(r)
			r[s1], r[s2], r[s3], r[s4], r[s5], r[s6] = e1(r), e2(r), e3(r), e4(r), e5(r), (e6(r))
		end
	end

	-- The frame slots of `vars` if none of them is captured, else nil.
	local function plainSlots(vars)
		local slots = {}
		for i, var in vars do
			if var.captured then
				return nil
			end
			slots[i] = var.slot
		end
		return slots
	end

	---------------------------------------------------------------- expressions

	-- Describes `t[k]` when it can be read without calling a closure:
	--   1, tableSlot, keySlot     plain local indexed by a plain local
	--   2, tableSlot, constant    plain local indexed by a constant
	--   3, upvalueIndex, keySlot  upvalue indexed by a plain local
	-- Returns nil for anything else.
	local function simpleIndex(node)
		if node.k ~= "Index" or (node.key.k == "Const" and FENV_KEYS[node.key.value]) then
			return nil
		end
		local tableSlot, keySlot = localSlot(node.obj), localSlot(node.key)
		if tableSlot and keySlot then
			return 1, tableSlot, keySlot
		elseif tableSlot and node.key.k == "Const" then
			return 2, tableSlot, node.key.value
		elseif node.obj.k == "Upvalue" and not node.obj.direct and keySlot then
			return 3, node.obj.index, keySlot
		end
		return nil
	end

	local function compileIndex(node)
		local objNode, keyNode = node.obj, node.key
		if keyNode.k == "Const" and FENV_KEYS[keyNode.value] then
			-- env.getfenv, _G.debug: the real built-ins do not know script
			-- functions, so these give the stand-ins, as the bare names do.
			local obj, key = compileExpr(objNode), keyNode.value
			return function(r)
				return adapt(key, obj(r)[key])
			end
		end
		local objSlot = localSlot(objNode)
		if keyNode.k == "Const" then
			local key = keyNode.value
			if objSlot then
				return function(r)
					return r[objSlot][key]
				end
			elseif objNode.k == "Global" and not FENV_NAMES[objNode.name] then
				local name, ei = objNode.name, envIndex
				return function(r)
					return r[UPVALUES][ei][name][key]
				end
			elseif objNode.k == "Upvalue" and objNode.direct then
				local index = objNode.index
				return function(r)
					return r[UPVALUES][index][key]
				end
			elseif objNode.k == "Upvalue" then -- e.g. a module-level table used inside a function
				local index = objNode.index
				return function(r)
					return r[UPVALUES][index][1][key]
				end
			elseif objNode.k == "LocalVar" then -- captured local
				local slot = objNode.var.slot
				return function(r)
					return r[slot][1][key]
				end
			end
			local obj = compileExpr(objNode)
			return function(r)
				return obj(r)[key]
			end
		end
		local keySlot = localSlot(keyNode)
		if objSlot and keySlot then
			return function(r)
				return r[objSlot][r[keySlot]]
			end
		elseif objSlot then
			-- registers[code[pc]], as interpreters written in Luau do.
			local kind, a, b = simpleIndex(keyNode)
			if kind == 1 then
				return function(r)
					return r[objSlot][r[a][r[b]]]
				end
			elseif kind == 2 then
				return function(r)
					return r[objSlot][r[a][b]]
				end
			elseif kind == 3 then
				return function(r)
					return r[objSlot][r[UPVALUES][a][1][r[b]]]
				end
			end
			local key = compileExpr(keyNode)
			return function(r)
				return r[objSlot][key(r)]
			end
		elseif objNode.k == "Upvalue" and objNode.direct then
			local index = objNode.index
			if keySlot then
				return function(r)
					return r[UPVALUES][index][r[keySlot]]
				end
			end
			local key = compileExpr(keyNode)
			return function(r)
				return r[UPVALUES][index][key(r)]
			end
		elseif objNode.k == "Upvalue" then
			local index = objNode.index
			if keySlot then
				return function(r)
					return r[UPVALUES][index][1][r[keySlot]]
				end
			end
			local key = compileExpr(keyNode)
			return function(r)
				return r[UPVALUES][index][1][key(r)]
			end
		end
		local obj, key = compileExpr(objNode), compileExpr(keyNode)
		return function(r)
			return obj(r)[key(r)]
		end
	end

	-- Calls are specialised by argument count so that the common cases never
	-- build an argument table. When the last argument is a call or `...`, Luau
	-- already spreads it out because it is in the last position.
	local function compileCall(node)
		local argNodes = node.args
		local n = #argNodes
		local a1, a2, a3, collect
		if n > 3 then
			collect = compileList(argNodes)
		else
			local args = {}
			for i, arg in argNodes do
				args[i] = if i == n then compileMulti(arg) else compileExpr(arg)
			end
			a1, a2, a3 = args[1], args[2], args[3]
		end

		if node.k == "Method" then
			local name = node.name
			local objSlot = localSlot(node.obj)
			-- Luau evaluates the arguments before it looks the method up, so
			-- `missing:method(f())` calls f and then fails. When an argument can
			-- do something, the lookup has to wait for it.
			if n >= 1 and n <= 3 and not allSimple(argNodes) then
				local spread = isMultiValue(argNodes[n])
				if objSlot then
					if spread then
						if n == 1 then
							return function(r)
								return invoke(r[objSlot], name, a1(r))
							end
						elseif n == 2 then
							return function(r)
								return invoke(r[objSlot], name, a1(r), a2(r))
							end
						elseif n == 3 then
							return function(r)
								return invoke(r[objSlot], name, a1(r), a2(r), a3(r))
							end
						end
					end
					if n == 1 then
						return function(r)
							local o = r[objSlot]
							local v1 = a1(r)
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, v1)
						end
					elseif n == 2 then
						return function(r)
							local o = r[objSlot]
							local v1 = a1(r)
							local v2 = a2(r)
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, v1, v2)
						end
					elseif n == 3 then
						return function(r)
							local o = r[objSlot]
							local v1 = a1(r)
							local v2 = a2(r)
							local v3 = a3(r)
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, v1, v2, v3)
						end
					end
				else
					local obj = compileExpr(node.obj)
					if spread then
						if n == 1 then
							return function(r)
								return invoke(obj(r), name, a1(r))
							end
						elseif n == 2 then
							return function(r)
								return invoke(obj(r), name, a1(r), a2(r))
							end
						elseif n == 3 then
							return function(r)
								return invoke(obj(r), name, a1(r), a2(r), a3(r))
							end
						end
					end
					if n == 1 then
						return function(r)
							local o = obj(r)
							local v1 = a1(r)
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, v1)
						end
					elseif n == 2 then
						return function(r)
							local o = obj(r)
							local v1 = a1(r)
							local v2 = a2(r)
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, v1, v2)
						end
					elseif n == 3 then
						return function(r)
							local o = obj(r)
							local v1 = a1(r)
							local v2 = a2(r)
							local v3 = a3(r)
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, v1, v2, v3)
						end
					end
				end
			end
			if objSlot and n <= 3 then
				if n == 0 then
					return function(r)
						local o = r[objSlot]
						local f = o[name]
						if f == nil then
							missingMethod(o, name)
						end
						CALLEE = f
						return f(o)
					end
				elseif n == 1 then
					return function(r)
						local o = r[objSlot]
						local f = o[name]
						if f == nil then
							missingMethod(o, name)
						end
						CALLEE = f
						return f(o, a1(r))
					end
				elseif n == 2 then
					return function(r)
						local o = r[objSlot]
						local f = o[name]
						if f == nil then
							missingMethod(o, name)
						end
						CALLEE = f
						return f(o, a1(r), a2(r))
					end
				end
				return function(r)
					local o = r[objSlot]
					local f = o[name]
					if f == nil then
						missingMethod(o, name)
					end
					CALLEE = f
					return f(o, a1(r), a2(r), a3(r))
				end
			end
			local obj = compileExpr(node.obj)
			if n == 0 then
				return function(r)
					local o = obj(r)
					local f = o[name]
					if f == nil then
						missingMethod(o, name)
					end
					CALLEE = f
					return f(o)
				end
			elseif n == 1 then
				return function(r)
					local o = obj(r)
					local f = o[name]
					if f == nil then
						missingMethod(o, name)
					end
					CALLEE = f
					return f(o, a1(r))
				end
			elseif n == 2 then
				return function(r)
					local o = obj(r)
					local f = o[name]
					if f == nil then
						missingMethod(o, name)
					end
					CALLEE = f
					return f(o, a1(r), a2(r))
				end
			elseif n == 3 then
				return function(r)
					local o = obj(r)
					local f = o[name]
					if f == nil then
						missingMethod(o, name)
					end
					CALLEE = f
					return f(o, a1(r), a2(r), a3(r))
				end
			end
			if objSlot and n <= 12 then
				local slots, allLocals = {}, true
				for i, arg in argNodes do
					local slot = localSlot(arg)
					if not slot then
						allLocals = false
						break
					end
					slots[i] = slot
				end
				if allLocals then
					local s1, s2, s3, s4, s5, s6, s7, s8, s9, s10, s11, s12 = unpack(slots, 1, 12)
					if n == 4 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4])
						end
					elseif n == 5 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5])
						end
					elseif n == 6 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6])
						end
					elseif n == 7 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7])
						end
					elseif n == 8 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8])
						end
					elseif n == 9 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9])
						end
					elseif n == 10 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10])
						end
					elseif n == 11 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10], r[s11])
						end
					elseif n == 12 then
						return function(r)
							local o = r[objSlot]
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							return f(o, r[s1], r[s2], r[s3], r[s4], r[s5], r[s6], r[s7], r[s8], r[s9], r[s10], r[s11], r[s12])
						end
					end
				end
			end
			if objSlot then
				return function(r)
					local o = r[objSlot]
					local values, count = collect(r)
					local f = o[name]
					if f == nil then
						missingMethod(o, name)
					end
					CALLEE = f
					return f(o, unpack(values, 1, count))
				end
			end
			return function(r)
				local o = obj(r)
				local values, count = collect(r)
				local f = o[name]
				if f == nil then
					missingMethod(o, name)
				end
				CALLEE = f
				return f(o, unpack(values, 1, count))
			end
		end

		-- Callee is a global (print, ipairs, ...) or a plain local: no closure call to fetch it.
		local fnNode = node.fn
		local fnSlot = localSlot(fnNode)
		if fnNode.k == "Global" and n <= 3 and not FENV_NAMES[fnNode.name] then
			local name, ei = fnNode.name, envIndex
			-- pcall(f, ...) where pcall is Luau's own: the script function
			-- it calls would start an xpcall of its own to place errors, so
			-- make that xpcall here and enter the function directly.
			local lastArg = argNodes[n]
			if name == "pcall" and n >= 1 and lastArg.k ~= "Call" and lastArg.k ~= "Method" and lastArg.k ~= "Vararg" then
				if n == 1 then
					return function(r)
						local f = r[UPVALUES][ei].pcall
						local target = a1(r)
						if f == pcall then
							CALLEE = target
							return xpcall(target, locateCaught)
						end
						CALLEE = f
						return f(target)
					end
				elseif n == 2 then
					return function(r)
						local f = r[UPVALUES][ei].pcall
						local target, x = a1(r), a2(r)
						if f == pcall then
							CALLEE = target
							return xpcall(target, locateCaught, x)
						end
						CALLEE = f
						return f(target, x)
					end
				end
				return function(r)
					local f = r[UPVALUES][ei].pcall
					local target, x, y = a1(r), a2(r), a3(r)
					if f == pcall then
						CALLEE = target
						return xpcall(target, locateCaught, x, y)
					end
					CALLEE = f
					return f(target, x, y)
				end
			end
			if n == 0 then
				return function(r)
					local f = r[UPVALUES][ei][name]
					CALLEE = f
					return f()
				end
			elseif n == 1 then
				return function(r)
					local f = r[UPVALUES][ei][name]
					CALLEE = f
					return f(a1(r))
				end
			elseif n == 2 then
				return function(r)
					local f = r[UPVALUES][ei][name]
					CALLEE = f
					return f(a1(r), a2(r))
				end
			end
			return function(r)
				local f = r[UPVALUES][ei][name]
				CALLEE = f
				return f(a1(r), a2(r), a3(r))
			end
		elseif fnSlot and n <= 3 then
			if n == 0 then
				return function(r)
					local f = r[fnSlot]
					CALLEE = f
					return f()
				end
			elseif n == 1 then
				return function(r)
					local f = r[fnSlot]
					CALLEE = f
					return f(a1(r))
				end
			elseif n == 2 then
				return function(r)
					local f = r[fnSlot]
					CALLEE = f
					return f(a1(r), a2(r))
				end
			end
			return function(r)
				local f = r[fnSlot]
				CALLEE = f
				return f(a1(r), a2(r), a3(r))
			end
		end

		-- Callee is an upvalue (a function local to an enclosing function).
		if fnNode.k == "Upvalue" and fnNode.direct and n <= 3 then
			local index = fnNode.index
			if n == 0 then
				return function(r)
					local f = r[UPVALUES][index]
					CALLEE = f
					return f()
				end
			elseif n == 1 then
				local s1 = localSlot(argNodes[1])
				if s1 then
					return function(r)
						local f = r[UPVALUES][index]
						CALLEE = f
						return f(r[s1])
					end
				end
				return function(r)
					local f = r[UPVALUES][index]
					CALLEE = f
					return f(a1(r))
				end
			elseif n == 2 then
				-- bit32.band(x, 255)-style calls: plain locals and constants
				-- are passed without a closure call each.
				local s1, s2 = localSlot(argNodes[1]), localSlot(argNodes[2])
				local second = argNodes[2]
				if second.k == "Const" then
					local c = second.value
					if s1 then
						return function(r)
							local f = r[UPVALUES][index]
							CALLEE = f
							return f(r[s1], c)
						end
					end
					return function(r)
						local f = r[UPVALUES][index]
						CALLEE = f
						return f(a1(r), c)
					end
				elseif s1 and s2 then
					return function(r)
						local f = r[UPVALUES][index]
						CALLEE = f
						return f(r[s1], r[s2])
					end
				elseif s1 then
					return function(r)
						local f = r[UPVALUES][index]
						CALLEE = f
						return f(r[s1], a2(r))
					end
				elseif s2 then
					return function(r)
						local f = r[UPVALUES][index]
						CALLEE = f
						return f(a1(r), r[s2])
					end
				end
				return function(r)
					local f = r[UPVALUES][index]
					CALLEE = f
					return f(a1(r), a2(r))
				end
			end
			return function(r)
				local f = r[UPVALUES][index]
				CALLEE = f
				return f(a1(r), a2(r), a3(r))
			end
		elseif fnNode.k == "Upvalue" and n <= 3 then
			local index = fnNode.index
			if n == 0 then
				return function(r)
					local f = r[UPVALUES][index][1]
					CALLEE = f
					return f()
				end
			elseif n == 1 then
				local s1 = localSlot(argNodes[1])
				if s1 then
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(r[s1])
					end
				end
				return function(r)
					local f = r[UPVALUES][index][1]
					CALLEE = f
					return f(a1(r))
				end
			elseif n == 2 then
				-- bit32.band(x, 255)-style calls: plain locals and constants
				-- are passed without a closure call each.
				local s1, s2 = localSlot(argNodes[1]), localSlot(argNodes[2])
				local second = argNodes[2]
				if second.k == "Const" then
					local c = second.value
					if s1 then
						return function(r)
							local f = r[UPVALUES][index][1]
							CALLEE = f
							return f(r[s1], c)
						end
					end
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(a1(r), c)
					end
				elseif s1 and s2 then
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(r[s1], r[s2])
					end
				elseif s1 then
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(r[s1], a2(r))
					end
				elseif s2 then
					return function(r)
						local f = r[UPVALUES][index][1]
						CALLEE = f
						return f(a1(r), r[s2])
					end
				end
				return function(r)
					local f = r[UPVALUES][index][1]
					CALLEE = f
					return f(a1(r), a2(r))
				end
			end
			return function(r)
				local f = r[UPVALUES][index][1]
				CALLEE = f
				return f(a1(r), a2(r), a3(r))
			end
		end

		-- Callee is a constant field of a local or upvalue table: lib.f(x), t[1](x).
		if fnNode.k == "Index" and fnNode.key.k == "Const" and n >= 1 and n <= 3 and not FENV_KEYS[fnNode.key.value] then
			local key = fnNode.key.value
			local tableSlot = localSlot(fnNode.obj)
			if tableSlot then
				local s1 = localSlot(argNodes[1])
				if n == 1 then
					if s1 then
						return function(r)
							local f = r[tableSlot][key]
							CALLEE = f
							return f(r[s1])
						end
					end
					return function(r)
						local f = r[tableSlot][key]
						CALLEE = f
						return f(a1(r))
					end
				elseif n == 2 then
					local s2 = localSlot(argNodes[2])
					if s1 and s2 then
						return function(r)
							local f = r[tableSlot][key]
							CALLEE = f
							return f(r[s1], r[s2])
						end
					elseif s1 then
						return function(r)
							local f = r[tableSlot][key]
							CALLEE = f
							return f(r[s1], a2(r))
						end
					end
					return function(r)
						local f = r[tableSlot][key]
						CALLEE = f
						return f(a1(r), a2(r))
					end
				end
				return function(r)
					local f = r[tableSlot][key]
					CALLEE = f
					return f(a1(r), a2(r), a3(r))
				end
			elseif fnNode.obj.k == "Upvalue" and fnNode.obj.direct then
				local index = fnNode.obj.index
				if n == 1 then
					return function(r)
						local f = r[UPVALUES][index][key]
						CALLEE = f
						return f(a1(r))
					end
				elseif n == 2 then
					return function(r)
						local f = r[UPVALUES][index][key]
						CALLEE = f
						return f(a1(r), a2(r))
					end
				end
				return function(r)
					local f = r[UPVALUES][index][key]
					CALLEE = f
					return f(a1(r), a2(r), a3(r))
				end
			elseif fnNode.obj.k == "Upvalue" then
				local index = fnNode.obj.index
				if n == 1 then
					return function(r)
						local f = r[UPVALUES][index][1][key]
						CALLEE = f
						return f(a1(r))
					end
				elseif n == 2 then
					return function(r)
						local f = r[UPVALUES][index][1][key]
						CALLEE = f
						return f(a1(r), a2(r))
					end
				end
				return function(r)
					local f = r[UPVALUES][index][1][key]
					CALLEE = f
					return f(a1(r), a2(r), a3(r))
				end
			end
		end

		local fn = compileExpr(fnNode)
		if n == 0 then
			return function(r)
				local f = fn(r)
				CALLEE = f
				return f()
			end
		elseif n == 1 then
			return function(r)
				local f = fn(r)
				CALLEE = f
				return f(a1(r))
			end
		elseif n == 2 then
			return function(r)
				local f = fn(r)
				CALLEE = f
				return f(a1(r), a2(r))
			end
		elseif n == 3 then
			return function(r)
				local f = fn(r)
				CALLEE = f
				return f(a1(r), a2(r), a3(r))
			end
		end
		-- Four to eight arguments, written out: no table of values to
		-- build and unpack.
		if n <= 8 then
			local b = {}
			for i = 1, n do
				b[i] = if i == n then compileMulti(argNodes[i]) else compileExpr(argNodes[i])
			end
			local b1, b2, b3, b4, b5, b6, b7, b8 = b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8]
			if n == 4 then
				return function(r)
					local f = fn(r)
					CALLEE = f
					return f(b1(r), b2(r), b3(r), b4(r))
				end
			elseif n == 5 then
				return function(r)
					local f = fn(r)
					CALLEE = f
					return f(b1(r), b2(r), b3(r), b4(r), b5(r))
				end
			elseif n == 6 then
				return function(r)
					local f = fn(r)
					CALLEE = f
					return f(b1(r), b2(r), b3(r), b4(r), b5(r), b6(r))
				end
			elseif n == 7 then
				return function(r)
					local f = fn(r)
					CALLEE = f
					return f(b1(r), b2(r), b3(r), b4(r), b5(r), b6(r), b7(r))
				end
			elseif n == 8 then
				return function(r)
					local f = fn(r)
					CALLEE = f
					return f(b1(r), b2(r), b3(r), b4(r), b5(r), b6(r), b7(r), b8(r))
				end
			end
		end
		return function(r)
			local f = fn(r)
			local values, count = collect(r)
			CALLEE = f
			return f(unpack(values, 1, count))
		end
	end

	-- Binary operators are specialised on their operands: a plain local is
	-- read straight from the frame and a constant is inlined, so `i % 7`,
	-- `s + x` and `n <= 10` each run as one closure with no nested calls.
	-- `a .. b .. c ...`: native Luau evaluates every part, left to right, then
	-- joins them in one step, from the right. Joining pair by pair instead
	-- would copy each partial string again, which grows with the square of
	-- the chain's length. A closure that writes out up to six parts is joined
	-- by Luau in one step; up to 48 parts, the last of those six is a closure
	-- for the rest of the chain, which gives the same result, __concat calls
	-- included, as joining from the right is what native Luau does. Longer
	-- chains are joined with table.concat when every part is a string or
	-- number, and otherwise pair by pair from the right.
	local function joinParts(parts, from, n)
		local count = n - from + 1
		local a, b, c, d, e, f = parts[from], parts[from + 1], parts[from + 2], parts[from + 3], parts[from + 4], parts[from + 5]
		if count == 2 then
			return function(r) return a(r) .. b(r) end
		elseif count == 3 then
			return function(r) return a(r) .. b(r) .. c(r) end
		elseif count == 4 then
			return function(r) return a(r) .. b(r) .. c(r) .. d(r) end
		elseif count == 5 then
			return function(r) return a(r) .. b(r) .. c(r) .. d(r) .. e(r) end
		elseif count == 6 then
			return function(r) return a(r) .. b(r) .. c(r) .. d(r) .. e(r) .. f(r) end
		end
		local rest = joinParts(parts, from + 5, n)
		return function(r) return a(r) .. b(r) .. c(r) .. d(r) .. e(r) .. rest(r) end
	end

	local function compileConcatChain(node)
		local parts, n = {}, 0
		local last = node
		while node.k == "Binary" and node.op == ".." do
			n += 1
			parts[n] = compileExpr(node.left)
			last = node
			node = node.right
		end
		n += 1
		parts[n] = compileExpr(node)
		local fn
		if n <= 48 then
			fn = joinParts(parts, 1, n)
		else
			fn = function(r)
				local values, plain = table.create(n), true
				for i = 1, n do
					local value = parts[i](r)
					values[i] = value
					if plain then
						local kind = type(value)
						plain = kind == "string" or kind == "number"
					end
				end
				if plain then
					return concat(values, "", 1, n)
				end
				local joined = values[n]
				for i = n - 1, 1, -1 do
					joined = values[i] .. joined
				end
				return joined
			end
		end
		-- An error is reported on the line of the last part, as native Luau
		-- does. The inner closures of a long chain need no line of their own:
		-- the outermost marked closure on the stack names it.
		return mark(fn, last.line)
	end

	local function compileBinary(node)
		local op, left, right = node.op, node.left, node.right

		if usesClasses and CLASS_COMPARE[op] then
			-- A class or an object compares as Luau's own would.
			local a, b = compileExpr(left), compileExpr(right)
			local event, swap = CLASS_COMPARE[op], op == ">" or op == ">="
			if swap then
				return function(r)
					local x, y = a(r), b(r)
					if type(x) == "table" or type(y) == "table" then
						return classCompare(y, x, event)
					elseif event == "__lt" then
						return x > y
					end
					return x >= y
				end
			end
			return function(r)
				local x, y = a(r), b(r)
				if type(x) == "table" or type(y) == "table" then
					return classCompare(x, y, event)
				elseif event == "__lt" then
					return x < y
				end
				return x <= y
			end
		end

		if op == "and" or op == "or" then
			-- x or 0, x and y, x and f(): a plain local or a constant is read
			-- here instead of through a closure of its own.
			local s, isAnd = localSlot(left), op == "and"
			local t = localSlot(right)
			if right.k == "Const" then
				local c = right.value
				if s then
					if isAnd then return function(r) return r[s] and c end end
					return function(r) return r[s] or c end
				end
				local a = compileExpr(left)
				if isAnd then return function(r) return a(r) and c end end
				return function(r) return a(r) or c end
			elseif s and t then
				if isAnd then return function(r) return r[s] and r[t] end end
				return function(r) return r[s] or r[t] end
			elseif s then
				local b = compileExpr(right)
				if isAnd then return function(r) return r[s] and b(r) end end
				return function(r) return r[s] or b(r) end
			elseif t then
				local a = compileExpr(left)
				if isAnd then return function(r) return a(r) and r[t] end end
				return function(r) return a(r) or r[t] end
			end
			local a, b = compileExpr(left), compileExpr(right)
			if isAnd then
				return function(r)
					return a(r) and b(r)
				end
			end
			return function(r)
				return a(r) or b(r)
			end
		elseif op == ".." and right.k == "Binary" and right.op == ".." then
			return compileConcatChain(node)
		end

		-- One side is a call such as `fib(n - 1)` or `f(x)`: the operator closure
		-- makes the call itself, so the call uses one Luau stack frame less
		-- (deeper recursion) and one closure call less (faster).
		local function fusable(e)
			if e.k == "Call" then
				return #e.args <= 3
			end
			return e.k == "Method" and #e.args <= 2 and not (#e.args > 0 and isMultiValue(e.args[#e.args]))
		end
		local callNode, callOnRight = nil, false
		if fusable(right) then
			callNode, callOnRight = right, true
		elseif fusable(left) then
			callNode = left
		end
		if callNode and (op == "+" or op == "-" or op == "*" or op == "/" or op == "..") then
			local other = compileExpr(if callOnRight then left else right)
			local args = callNode.args
			local n = #args
			if callNode.k == "Call" then
				local fn = compileExpr(callNode.fn)
				local a1, a2, a3
				for i, arg in args do
					local e = if i == n then compileMulti(arg) else compileExpr(arg)
					if i == 1 then a1 = e elseif i == 2 then a2 = e else a3 = e end
				end
				if n == 0 then
					if callOnRight then
						if op == "+" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x + f() end
						elseif op == "-" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x - f() end
						elseif op == "*" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x * f() end
						elseif op == "/" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x / f() end
						elseif op == ".." then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x .. f() end
						end
					end
					if op == "+" then return function(r) local f = fn(r) CALLEE = f local y = f() return y + other(r) end
					elseif op == "-" then return function(r) local f = fn(r) CALLEE = f local y = f() return y - other(r) end
					elseif op == "*" then return function(r) local f = fn(r) CALLEE = f local y = f() return y * other(r) end
					elseif op == "/" then return function(r) local f = fn(r) CALLEE = f local y = f() return y / other(r) end
					elseif op == ".." then return function(r) local f = fn(r) CALLEE = f local y = f() return y .. other(r) end
					end
				elseif n == 1 then
					if callOnRight then
						if op == "+" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x + f(a1(r)) end
						elseif op == "-" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x - f(a1(r)) end
						elseif op == "*" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x * f(a1(r)) end
						elseif op == "/" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x / f(a1(r)) end
						elseif op == ".." then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x .. f(a1(r)) end
						end
					end
					if op == "+" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y + other(r) end
					elseif op == "-" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y - other(r) end
					elseif op == "*" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y * other(r) end
					elseif op == "/" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y / other(r) end
					elseif op == ".." then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r)) return y .. other(r) end
					end
				elseif n == 2 then
					if callOnRight then
						if op == "+" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x + f(a1(r), a2(r)) end
						elseif op == "-" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x - f(a1(r), a2(r)) end
						elseif op == "*" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x * f(a1(r), a2(r)) end
						elseif op == "/" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x / f(a1(r), a2(r)) end
						elseif op == ".." then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x .. f(a1(r), a2(r)) end
						end
					end
					if op == "+" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y + other(r) end
					elseif op == "-" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y - other(r) end
					elseif op == "*" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y * other(r) end
					elseif op == "/" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y / other(r) end
					elseif op == ".." then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r)) return y .. other(r) end
					end
				elseif n == 3 then
					if callOnRight then
						if op == "+" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x + f(a1(r), a2(r), a3(r)) end
						elseif op == "-" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x - f(a1(r), a2(r), a3(r)) end
						elseif op == "*" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x * f(a1(r), a2(r), a3(r)) end
						elseif op == "/" then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x / f(a1(r), a2(r), a3(r)) end
						elseif op == ".." then return function(r) local x = other(r) local f = fn(r) CALLEE = f return x .. f(a1(r), a2(r), a3(r)) end
						end
					end
					if op == "+" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r), a3(r)) return y + other(r) end
					elseif op == "-" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r), a3(r)) return y - other(r) end
					elseif op == "*" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r), a3(r)) return y * other(r) end
					elseif op == "/" then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r), a3(r)) return y / other(r) end
					elseif op == ".." then return function(r) local f = fn(r) CALLEE = f local y = f(a1(r), a2(r), a3(r)) return y .. other(r) end
					end
				end
			else
				-- A method call: the arguments are worked out before the
				-- method is looked up, as Luau does.
				local name, obj = callNode.name, compileExpr(callNode.obj)
				local a1, a2 = args[1] and compileExpr(args[1]), args[2] and compileExpr(args[2])
				if n == 0 then
					if callOnRight then
						if op == "+" then return function(r) local x = other(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x + f(o) end
						elseif op == "-" then return function(r) local x = other(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x - f(o) end
						elseif op == "*" then return function(r) local x = other(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x * f(o) end
						elseif op == "/" then return function(r) local x = other(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x / f(o) end
						elseif op == ".." then return function(r) local x = other(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x .. f(o) end
						end
					end
					if op == "+" then return function(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o) return y + other(r) end
					elseif op == "-" then return function(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o) return y - other(r) end
					elseif op == "*" then return function(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o) return y * other(r) end
					elseif op == "/" then return function(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o) return y / other(r) end
					elseif op == ".." then return function(r) local o = obj(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o) return y .. other(r) end
					end
				elseif n == 1 then
					if callOnRight then
						if op == "+" then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x + f(o, v1) end
						elseif op == "-" then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x - f(o, v1) end
						elseif op == "*" then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x * f(o, v1) end
						elseif op == "/" then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x / f(o, v1) end
						elseif op == ".." then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x .. f(o, v1) end
						end
					end
					if op == "+" then return function(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1) return y + other(r) end
					elseif op == "-" then return function(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1) return y - other(r) end
					elseif op == "*" then return function(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1) return y * other(r) end
					elseif op == "/" then return function(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1) return y / other(r) end
					elseif op == ".." then return function(r) local o = obj(r) local v1 = a1(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1) return y .. other(r) end
					end
				elseif n == 2 then
					if callOnRight then
						if op == "+" then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x + f(o, v1, v2) end
						elseif op == "-" then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x - f(o, v1, v2) end
						elseif op == "*" then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x * f(o, v1, v2) end
						elseif op == "/" then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x / f(o, v1, v2) end
						elseif op == ".." then return function(r) local x = other(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f return x .. f(o, v1, v2) end
						end
					end
					if op == "+" then return function(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1, v2) return y + other(r) end
					elseif op == "-" then return function(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1, v2) return y - other(r) end
					elseif op == "*" then return function(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1, v2) return y * other(r) end
					elseif op == "/" then return function(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1, v2) return y / other(r) end
					elseif op == ".." then return function(r) local o = obj(r) local v1 = a1(r) local v2 = a2(r) local f = o[name] if f == nil then missingMethod(o, name) end CALLEE = f local y = f(o, v1, v2) return y .. other(r) end
					end
				end
			end
		end

		local s, t = localSlot(left), localSlot(right)
		local rightIsConst = right.k == "Const"
		if s and rightIsConst then
			local c = right.value
			if op == "+" then return function(r) return r[s] + c end
			elseif op == "-" then return function(r) return r[s] - c end
			elseif op == "*" then return function(r) return r[s] * c end
			elseif op == "/" then return function(r) return r[s] / c end
			elseif op == "//" then return function(r) return r[s] // c end
			elseif op == "%" then return function(r) return r[s] % c end
			elseif op == "^" then return function(r) return r[s] ^ c end
			elseif op == ".." then return function(r) return r[s] .. c end
			elseif op == "==" then return function(r) return r[s] == c end
			elseif op == "~=" then return function(r) return r[s] ~= c end
			elseif op == "<" then return function(r) return r[s] < c end
			elseif op == "<=" then return function(r) return r[s] <= c end
			elseif op == ">" then return function(r) return r[s] > c end
			elseif op == ">=" then return function(r) return r[s] >= c end
			end
		elseif s and t then
			if op == "+" then return function(r) return r[s] + r[t] end
			elseif op == "-" then return function(r) return r[s] - r[t] end
			elseif op == "*" then return function(r) return r[s] * r[t] end
			elseif op == "/" then return function(r) return r[s] / r[t] end
			elseif op == "//" then return function(r) return r[s] // r[t] end
			elseif op == "%" then return function(r) return r[s] % r[t] end
			elseif op == "^" then return function(r) return r[s] ^ r[t] end
			elseif op == ".." then return function(r) return r[s] .. r[t] end
			elseif op == "==" then return function(r) return r[s] == r[t] end
			elseif op == "~=" then return function(r) return r[s] ~= r[t] end
			elseif op == "<" then return function(r) return r[s] < r[t] end
			elseif op == "<=" then return function(r) return r[s] <= r[t] end
			elseif op == ">" then return function(r) return r[s] > r[t] end
			elseif op == ">=" then return function(r) return r[s] >= r[t] end
			end
		elseif s then
			local b = compileExpr(right)
			if op == "+" then return function(r) return r[s] + b(r) end
			elseif op == "-" then return function(r) return r[s] - b(r) end
			elseif op == "*" then return function(r) return r[s] * b(r) end
			elseif op == "/" then return function(r) return r[s] / b(r) end
			elseif op == "//" then return function(r) return r[s] // b(r) end
			elseif op == "%" then return function(r) return r[s] % b(r) end
			elseif op == "^" then return function(r) return r[s] ^ b(r) end
			elseif op == ".." then return function(r) return r[s] .. b(r) end
			elseif op == "==" then return function(r) return r[s] == b(r) end
			elseif op == "~=" then return function(r) return r[s] ~= b(r) end
			elseif op == "<" then return function(r) return r[s] < b(r) end
			elseif op == "<=" then return function(r) return r[s] <= b(r) end
			elseif op == ">" then return function(r) return r[s] > b(r) end
			elseif op == ">=" then return function(r) return r[s] >= b(r) end
			end
		end

		local a = compileExpr(left)
		if rightIsConst then
			local c = right.value
			if op == "+" then return function(r) return a(r) + c end
			elseif op == "-" then return function(r) return a(r) - c end
			elseif op == "*" then return function(r) return a(r) * c end
			elseif op == "/" then return function(r) return a(r) / c end
			elseif op == "//" then return function(r) return a(r) // c end
			elseif op == "%" then return function(r) return a(r) % c end
			elseif op == "^" then return function(r) return a(r) ^ c end
			elseif op == ".." then return function(r) return a(r) .. c end
			elseif op == "==" then return function(r) return a(r) == c end
			elseif op == "~=" then return function(r) return a(r) ~= c end
			elseif op == "<" then return function(r) return a(r) < c end
			elseif op == "<=" then return function(r) return a(r) <= c end
			elseif op == ">" then return function(r) return a(r) > c end
			elseif op == ">=" then return function(r) return a(r) >= c end
			end
		elseif t then
			if op == "+" then return function(r) return a(r) + r[t] end
			elseif op == "-" then return function(r) return a(r) - r[t] end
			elseif op == "*" then return function(r) return a(r) * r[t] end
			elseif op == "/" then return function(r) return a(r) / r[t] end
			elseif op == "//" then return function(r) return a(r) // r[t] end
			elseif op == "%" then return function(r) return a(r) % r[t] end
			elseif op == "^" then return function(r) return a(r) ^ r[t] end
			elseif op == ".." then return function(r) return a(r) .. r[t] end
			elseif op == "==" then return function(r) return a(r) == r[t] end
			elseif op == "~=" then return function(r) return a(r) ~= r[t] end
			elseif op == "<" then return function(r) return a(r) < r[t] end
			elseif op == "<=" then return function(r) return a(r) <= r[t] end
			elseif op == ">" then return function(r) return a(r) > r[t] end
			elseif op == ">=" then return function(r) return a(r) >= r[t] end
			end
		end

		local b = compileExpr(right)
		if op == "+" then return function(r) return a(r) + b(r) end
		elseif op == "-" then return function(r) return a(r) - b(r) end
		elseif op == "*" then return function(r) return a(r) * b(r) end
		elseif op == "/" then return function(r) return a(r) / b(r) end
		elseif op == "//" then return function(r) return a(r) // b(r) end
		elseif op == "%" then return function(r) return a(r) % b(r) end
		elseif op == "^" then return function(r) return a(r) ^ b(r) end
		elseif op == ".." then return function(r) return a(r) .. b(r) end
		elseif op == "==" then return function(r) return a(r) == b(r) end
		elseif op == "~=" then return function(r) return a(r) ~= b(r) end
		elseif op == "<" then return function(r) return a(r) < b(r) end
		elseif op == "<=" then return function(r) return a(r) <= b(r) end
		elseif op == ">" then return function(r) return a(r) > b(r) end
		elseif op == ">=" then return function(r) return a(r) >= b(r) end
		end
		error("unknown operator " .. tostring(op))
	end

	local function compileTable(node)
		local items = node.items
		local count = #items
		if count == 0 then
			return function()
				return {}
			end
		end

		local keys, constKeys, values = {}, {}, {}
		local allPositional, allConstKeys = true, true
		for i, item in items do
			local key = item.key
			if key then
				allPositional = false
				if key.k == "Const" and key.value ~= nil and key.value == key.value then
					constKeys[i] = key.value -- written directly, no closure call
				else
					allConstKeys = false
					keys[i] = compileExpr(key)
				end
			else
				allConstKeys = false
			end
			values[i] = if i == count and not key then compileMulti(item.value) else compileExpr(item.value)
		end
		local lastSpreads = not items[count].key and isMultiValue(items[count].value)

		-- Tables with keys start as a copy of an empty table that already has
		-- room for every item, as Luau's own constructor does. Besides saving
		-- the regrowing, that makes `pairs` and `next` visit the keys in the
		-- order they do in native Luau, which some scripts rely on.
		local template = nil
		if not allPositional and clone and clear then
			local arrayCount, hashCount, sequence = 0, 0, 0
			for i, item in items do
				if not item.key then
					arrayCount += 1
				else
					hashCount += 1
					if constKeys[i] == sequence + 1 then
						sequence += 1 -- { [1] = a, [2] = b } goes to the array part
					end
				end
			end
			if lastSpreads then
				arrayCount -= 1
			end
			if arrayCount == 0 and sequence > 0 then
				arrayCount, hashCount = sequence, hashCount - sequence
			end
			if hashCount <= 4096 then
				template = sizedTable(arrayCount, hashCount)
			end
		end

		if allConstKeys and template then
			return function(r)
				local t = clone(template)
				for i = 1, count do
					t[constKeys[i]] = values[i](r)
				end
				return t
			end
		end

		if allPositional and not lastSpreads then
			return function(r)
				local t = create(count)
				for i = 1, count do
					t[i] = values[i](r)
				end
				return t
			end
		end

		return function(r)
			local t = if template then clone(template) else {}
			local index = 0
			for i = 1, count do
				local constKey, key = constKeys[i], keys[i]
				if constKey ~= nil then
					t[constKey] = values[i](r)
				elseif key then
					t[key(r)] = values[i](r)
				elseif i == count and lastSpreads then
					local rest = pack(values[i](r))
					for j = 1, rest.n do
						t[index + j] = rest[j]
					end
				else
					index += 1
					t[index] = values[i](r)
				end
			end
			return t
		end
	end

	-- Returns a closure `f(r)` that evaluates `node`. For calls and `...` it
	-- may return several values; every other kind returns exactly one.
	local function compileExprRaw(node)
		local k = node.k

		if k == "Const" then
			local value = node.value
			return function()
				return value
			end
		elseif k == "LocalVar" then
			local slot = node.var.slot
			if node.var.captured then
				return function(r)
					return r[slot][1]
				end
			end
			return function(r)
				return r[slot]
			end
		elseif k == "Upvalue" then
			local index = node.index
			if node.direct then -- never assigned after it is declared: the value itself is captured
				return function(r)
					return r[UPVALUES][index]
				end
			end
			return function(r)
				return r[UPVALUES][index][1]
			end
		elseif k == "Global" then
			local name, ei = node.name, envIndex
			if FENV_NAMES[name] then
				return function(r)
					return adapt(name, r[UPVALUES][ei][name])
				end
			end
			return function(r)
				return r[UPVALUES][ei][name]
			end
		elseif k == "Index" then
			return compileIndex(node)
		elseif k == "ClassGlobal" then
			local name, ei = node.name, envIndex
			return function(r)
				return classGlobal(name, r[UPVALUES][ei][name])
			end
		elseif k == "Private" then
			local owner, obj = compileExpr(node.owner), compileExpr(node.obj)
			local slot, static = node.slot, node.static
			if node.stash then
				local stash = node.stash.slot
				return mark(function(r)
					local o = obj(r)
					r[stash] = o
					return privateGet(owner(r), slot, static, o)
				end, node.line)
			end
			return mark(function(r)
				return privateGet(owner(r), slot, static, obj(r))
			end, node.line)
		elseif k == "Call" or k == "Method" then
			return compileCall(node)
		elseif k == "Vararg" then
			return function(r)
				return r[VARARGS][1]
			end
		elseif k == "Function" then
			return compileFunction(node)
		elseif k == "Paren" then
			local inner = node.inner
			if isMultiValue(inner) then
				local e = compileExpr(inner)
				return function(r)
					return (e(r)) -- parentheses keep only the first value
				end
			end
			return compileExpr(inner)
		elseif k == "Binary" then
			return compileBinary(node)
		elseif k == "Unary" then
			local e = compileExpr(node.operand)
			if node.op == "not" then
				return function(r)
					return not e(r)
				end
			elseif node.op == "-" then
				return function(r)
					return -e(r)
				end
			elseif node.op == "#" then
				return function(r)
					return #e(r)
				end
			end
			error("unknown operator " .. tostring(node.op))
		elseif k == "Table" then
			return compileTable(node)
		elseif k == "IfExpr" then
			local conds, values = {}, {}
			for i, cond in node.conds do
				conds[i] = compileExpr(cond)
				values[i] = compileExpr(node.values[i])
			end
			local elseValue = compileExpr(node.elseValue)
			local n = #conds
			if n == 1 then
				local cond, value = conds[1], values[1]
				return function(r)
					if cond(r) then
						return (value(r))
					end
					return (elseValue(r))
				end
			end
			return function(r)
				for i = 1, n do
					if conds[i](r) then
						return (values[i](r))
					end
				end
				return (elseValue(r))
			end
		elseif k == "IfLocalExpr" then
			-- if local x = init then value else elseValue: x holds init's
			-- first value, and only `value` sees it.
			local init, value, elseValue = compileExpr(node.init), compileExpr(node.value), compileExpr(node.elseValue)
			local slot = node.var.slot
			if node.var.captured then
				return function(r)
					local x = init(r)
					if x then
						r[slot] = { x }
						return (value(r))
					end
					return (elseValue(r))
				end
			end
			return function(r)
				local x = init(r)
				if x then
					r[slot] = x
					return (value(r))
				end
				return (elseValue(r))
			end
		elseif k == "Interpolated" then
			local strings, exprs = node.strings, {}
			for i, e in node.exprs do
				exprs[i] = compileExpr(e)
			end
			local n = #exprs
			if n == 1 then
				local before, e, after = strings[1], exprs[1], strings[2]
				return function(r)
					return before .. tostring((e(r))) .. after
				end
			end
			-- Up to four values: one string.format call, as Luau's own
			-- compiler does ("%*" formats a value as tostring would).
			if n <= 4 then
				local pieces = {}
				for i, text in strings do
					pieces[i] = gsub(text, "%%", "%%%%")
				end
				local fmt = concat(pieces, "%*")
				local e1, e2, e3, e4 = exprs[1], exprs[2], exprs[3], exprs[4]
				if n == 2 then
					return function(r)
						return format(fmt, (e1(r)), (e2(r)))
					end
				elseif n == 3 then
					return function(r)
						return format(fmt, (e1(r)), (e2(r)), (e3(r)))
					end
				end
				return function(r)
					return format(fmt, (e1(r)), (e2(r)), (e3(r)), (e4(r)))
				end
			end
			return function(r)
				local parts = { strings[1] }
				for i = 1, n do
					parts[2 * i] = tostring((exprs[i](r)))
					parts[2 * i + 1] = strings[i + 1]
				end
				return concat(parts)
			end
		end
		error("unknown expression " .. tostring(k))
	end

	compileExpr = function(node)
		return mark(compileExprRaw(node), node.line)
	end

	-- Like compileExpr, but `...` returns all of its values.
	compileMulti = function(node)
		if node.k == "Vararg" then
			return function(r)
				local va = r[VARARGS]
				return unpack(va, 1, va.n)
			end
		end
		return compileExpr(node)
	end

	----------------------------------------------------------------- statements

	-- Returns f(r, value) that declares a local (a fresh box if it is captured,
	-- so each loop iteration gets its own variable).
	local function localDeclarer(var)
		local slot = var.slot
		if var.captured then
			return function(r, value)
				r[slot] = { value }
			end
		end
		return function(r, value)
			r[slot] = value
		end
	end

	-- Returns f(r, value) that assigns to an existing local, upvalue or global.
	local function variableAssigner(target)
		if target.k == "LocalVar" then
			local slot = target.var.slot
			if target.var.captured then
				return function(r, value)
					r[slot][1] = value
				end
			end
			return function(r, value)
				r[slot] = value
			end
		elseif target.k == "Upvalue" then
			local index = target.index
			return function(r, value)
				r[UPVALUES][index][1] = value
			end
		elseif target.k == "Private" then
			local owner, obj, slot = compileExpr(target.owner), compileExpr(target.obj), target.slot
			return function(r, value)
				privateSet(owner(r), slot, obj(r), value)
			end
		elseif target.k == "Index" then
			local obj, key = compileExpr(target.obj), compileExpr(target.key)
			return function(r, value)
				obj(r)[key(r)] = value
			end
		end
		local name, ei = target.name, envIndex
		return function(r, value)
			r[UPVALUES][ei][name] = value
		end
	end

	local function compileLocal(node)
		local vars, exprs = node.vars, node.exprs
		if #vars == 1 and #exprs <= 1 then
			local slot, captured = vars[1].slot, vars[1].captured
			if #exprs == 0 then
				if captured then
					return function(r)
						r[slot] = {}
					end
				end
				return function(r)
					r[slot] = nil
				end
			end
			-- local x = f(a, b): make the call here, one stack frame less.
			local valueNode = exprs[1]
			if not captured and valueNode.k == "Call" and #valueNode.args <= 2 then
				local fn, args = compileExpr(valueNode.fn), valueNode.args
				if #args == 0 then
					return mark(function(r)
						local f = fn(r)
						CALLEE = f
						r[slot] = f()
					end, valueNode.line)
				elseif #args == 1 then
					local a1 = compileMulti(args[1])
					return mark(function(r)
						local f = fn(r)
						CALLEE = f
						r[slot] = f(a1(r))
					end, valueNode.line)
				end
				local a1, a2 = compileExpr(args[1]), compileMulti(args[2])
				return mark(function(r)
					local f = fn(r)
					CALLEE = f
					r[slot] = f(a1(r), a2(r))
				end, valueNode.line)
			end
			local e = compileExpr(valueNode)
			if captured then
				return function(r)
					r[slot] = { (e(r)) }
				end
			end
			local fused = fusedStore(slot, valueNode)
			if fused then
				return fused
			end
			local kind, a, b = simpleIndex(valueNode)
			if kind == 1 then
				return mark(function(r) r[slot] = r[a][r[b]] end, valueNode.line)
			elseif kind == 2 then
				return mark(function(r) r[slot] = r[a][b] end, valueNode.line)
			elseif kind == 3 then
				return mark(function(r) r[slot] = r[UPVALUES][a][1][r[b]] end, valueNode.line)
			end
			return function(r)
				r[slot] = e(r)
			end
		end

		-- local a, b = f() and local a, b = x, y with plain locals: store
		-- straight into the frame.
		local count = #vars
		local slots = plainSlots(vars)
		if slots and #exprs == 1 and isMultiValue(exprs[1]) then
			return mark(storeMulti(slots, compileMulti(exprs[1])), exprs[1].line)
		elseif slots and #exprs == count and count <= 6 and not isMultiValue(exprs[count]) then
			local each = {}
			for i, e in exprs do
				each[i] = compileExpr(e)
			end
			return storeEach(slots, each)
		end

		local list = compileList(exprs)
		if slots then
			return function(r)
				local values = list(r)
				for i = 1, count do
					r[slots[i]] = values[i]
				end
			end
		end
		local declarers = {}
		for i, var in vars do
			declarers[i] = localDeclarer(var)
		end
		return function(r)
			local values = list(r)
			for i = 1, count do
				declarers[i](r, values[i])
			end
		end
	end

	local function compileAssign(node)
		local targets, exprs = node.targets, node.exprs

		if #targets == 1 and #exprs == 1 then
			local target = targets[1]
			local value = compileExpr(exprs[1])
			if target.k == "Index" then
				local objSlot, keySlot = localSlot(target.obj), localSlot(target.key)
				if objSlot and target.key.k == "Const" then
					local key = target.key.value
					return function(r)
						r[objSlot][key] = value(r)
					end
				elseif objSlot and keySlot then
					return function(r)
						r[objSlot][r[keySlot]] = value(r)
					end
				elseif objSlot then
					local kind, a, b = simpleIndex(target.key)
					if kind == 1 then
						return function(r)
							r[objSlot][r[a][r[b]]] = value(r)
						end
					elseif kind == 2 then
						return function(r)
							r[objSlot][r[a][b]] = value(r)
						end
					elseif kind == 3 then
						return function(r)
							r[objSlot][r[UPVALUES][a][1][r[b]]] = value(r)
						end
					end
					local key = compileExpr(target.key)
					return function(r)
						r[objSlot][key(r)] = value(r)
					end
				end
				local obj = compileExpr(target.obj)
				if target.key.k == "Const" then
					local key = target.key.value
					return function(r)
						local o = obj(r)
						o[key] = value(r)
					end
				end
				local key = compileExpr(target.key)
				return function(r)
					local o, kk = obj(r), key(r)
					o[kk] = value(r)
				end
			elseif target.k == "LocalVar" and not target.var.captured then
				local slot = target.var.slot
				-- x = y + 1, s = s .. part: do the operator and the store in one closure.
				local valueNode = exprs[1]
				local fused = fusedStore(slot, valueNode)
				if fused then
					return fused
				end
				local leftSlot = valueNode.k == "Binary" and localSlot(valueNode.left)
				local op = valueNode.op
				if leftSlot and (op == "+" or op == "-" or op == "*" or op == "/" or op == "..") then
					if valueNode.right.k == "Const" then
						local c = valueNode.right.value
						if op == "+" then return mark(function(r) r[slot] = r[leftSlot] + c end, valueNode.line)
						elseif op == "-" then return mark(function(r) r[slot] = r[leftSlot] - c end, valueNode.line)
						elseif op == "*" then return mark(function(r) r[slot] = r[leftSlot] * c end, valueNode.line)
						elseif op == "/" then return mark(function(r) r[slot] = r[leftSlot] / c end, valueNode.line)
						end
						return mark(function(r) r[slot] = r[leftSlot] .. c end, valueNode.line)
					end
					local b = compileExpr(valueNode.right)
					if op == "+" then return mark(function(r) r[slot] = r[leftSlot] + b(r) end, valueNode.line)
					elseif op == "-" then return mark(function(r) r[slot] = r[leftSlot] - b(r) end, valueNode.line)
					elseif op == "*" then return mark(function(r) r[slot] = r[leftSlot] * b(r) end, valueNode.line)
					elseif op == "/" then return mark(function(r) r[slot] = r[leftSlot] / b(r) end, valueNode.line)
					end
					return mark(function(r) r[slot] = r[leftSlot] .. b(r) end, valueNode.line)
				end
				local kind, a, b = simpleIndex(valueNode)
				if kind == 1 then
					return mark(function(r) r[slot] = r[a][r[b]] end, valueNode.line)
				elseif kind == 2 then
					return mark(function(r) r[slot] = r[a][b] end, valueNode.line)
				elseif kind == 3 then
					return mark(function(r) r[slot] = r[UPVALUES][a][1][r[b]] end, valueNode.line)
				end
				return function(r)
					r[slot] = value(r)
				end
			elseif target.k == "Global" then
				local name, ei = target.name, envIndex
				return function(r)
					r[UPVALUES][ei][name] = value(r)
				end
			end
			local assign = variableAssigner(target)
			return function(r)
				assign(r, (value(r)))
			end
		end

		-- a, t[i] = x, y: work out the targets, then the values, then assign.
		local count = #targets

		-- a, b = f() and a, b = x, y with plain locals: store straight into
		-- the frame.
		local slots = {}
		for i, target in targets do
			local slot = localSlot(target)
			if slot == nil or table.find(slots, slot) then
				slots = nil
				break
			end
			slots[i] = slot
		end
		if slots and #exprs == 1 and isMultiValue(exprs[1]) then
			return mark(storeMulti(slots, compileMulti(exprs[1])), exprs[1].line)
		elseif slots and #exprs == count and count <= 6 and not isMultiValue(exprs[count]) then
			local each = {}
			for i, e in exprs do
				each[i] = compileExpr(e)
			end
			return storeEach(slots, each)
		end

		local objs, keys, assigners = {}, {}, {}
		local anyIndex = false
		for i, target in targets do
			if target.k == "Index" then
				anyIndex = true
				objs[i] = compileExpr(target.obj)
				keys[i] = compileExpr(target.key)
			else
				assigners[i] = variableAssigner(target)
			end
		end
		-- t[i], t[j] = t[j], t[i]: no tables for the targets and values.
		if count == 2 and #exprs == 2 and objs[1] and objs[2] and not isMultiValue(exprs[2]) then
			local o1, k1, o2, k2 = objs[1], keys[1], objs[2], keys[2]
			local e1, e2 = compileExpr(exprs[1]), compileExpr(exprs[2])
			return function(r)
				local a, ka, b, kb = o1(r), k1(r), o2(r), k2(r)
				local v1, v2 = e1(r), e2(r)
				a[ka] = v1
				b[kb] = v2
			end
		end
		local list = compileList(exprs)
		if slots then
			return function(r)
				local values = list(r)
				for i = 1, count do
					r[slots[i]] = values[i]
				end
			end
		elseif not anyIndex then
			return function(r)
				local values = list(r)
				for i = 1, count do
					assigners[i](r, values[i])
				end
			end
		end
		return function(r)
			local objValues, keyValues = {}, {}
			for i = 1, count do
				if objs[i] then
					objValues[i] = objs[i](r)
					keyValues[i] = keys[i](r)
				end
			end
			local values = list(r)
			for i = 1, count do
				if objs[i] then
					objValues[i][keyValues[i]] = values[i]
				else
					assigners[i](r, values[i])
				end
			end
		end
	end

	local function compileCompoundAssign(node)
		local target, op = node.target, node.op
		local value = compileExpr(node.value)
		local arithmetic = ARITHMETIC[op]

		if target.k == "Index" then
			local obj, key = compileExpr(target.obj), compileExpr(target.key)
			return function(r)
				local o, kk = obj(r), key(r)
				o[kk] = arithmetic(o[kk], value(r))
			end
		elseif target.k == "LocalVar" and not target.var.captured then
			local slot = target.var.slot
			-- x += 1, x *= y: the operator and the store in one closure.
			local valueNode = node.value
			local other = localSlot(valueNode)
			if valueNode.k == "Const" then
				local c = valueNode.value
				if op == "+" then return function(r) r[slot] += c end
				elseif op == "-" then return function(r) r[slot] -= c end
				elseif op == "*" then return function(r) r[slot] *= c end
				elseif op == "/" then return function(r) r[slot] /= c end
				elseif op == "//" then return function(r) r[slot] //= c end
				elseif op == "%" then return function(r) r[slot] %= c end
				elseif op == "^" then return function(r) r[slot] ^= c end
				elseif op == ".." then return function(r) r[slot] ..= c end
				end
			elseif other then
				if op == "+" then return function(r) r[slot] += r[other] end
				elseif op == "-" then return function(r) r[slot] -= r[other] end
				elseif op == "*" then return function(r) r[slot] *= r[other] end
				elseif op == "/" then return function(r) r[slot] /= r[other] end
				elseif op == "//" then return function(r) r[slot] //= r[other] end
				elseif op == "%" then return function(r) r[slot] %= r[other] end
				elseif op == "^" then return function(r) r[slot] ^= r[other] end
				elseif op == ".." then return function(r) r[slot] ..= r[other] end
				end
			else
				if op == "+" then return function(r) r[slot] += value(r) end
				elseif op == "-" then return function(r) r[slot] -= value(r) end
				elseif op == "*" then return function(r) r[slot] *= value(r) end
				elseif op == "/" then return function(r) r[slot] /= value(r) end
				elseif op == "//" then return function(r) r[slot] //= value(r) end
				elseif op == "%" then return function(r) r[slot] %= value(r) end
				elseif op == "^" then return function(r) r[slot] ^= value(r) end
				elseif op == ".." then return function(r) r[slot] ..= value(r) end
				end
			end
			if op == "+" then
				return function(r)
					r[slot] += value(r)
				end
			elseif op == "-" then
				return function(r)
					r[slot] -= value(r)
				end
			elseif op == ".." then
				return function(r)
					r[slot] ..= value(r)
				end
			end
			return function(r)
				r[slot] = arithmetic(r[slot], value(r))
			end
		end

		if target.k == "Private" then
			local owner, obj, slot = compileExpr(target.owner), compileExpr(target.obj), target.slot
			return function(r)
				local c, o = owner(r), obj(r)
				privateSet(c, slot, o, arithmetic(privateGet(c, slot, false, o), value(r)))
			end
		end
		local get = compileExpr(target)
		local set = variableAssigner(target)
		return function(r)
			set(r, arithmetic(get(r), value(r)))
		end
	end

	-- A loop body of two or three statements: the loop runs them itself, one
	-- closure call less per turn than going through the block. Returns the
	-- statements, or the whole block as `body`.
	local function loopBody(nodes)
		local flat = flatten(nodes)
		local n = #flat
		if (n == 2 or n == 3) and flat[n].k ~= "Return" then
			-- (compileBlock of one statement is that statement's closure)
			return nil, compileBlock({ flat[1] }), compileBlock({ flat[2] }), flat[3] and compileBlock({ flat[3] })
		end
		return compileBlock(nodes)
	end

	local function compileNumericFor(node)
		local start, limit = compileExpr(node.start), compileExpr(node.limit)
		local step = node.step and compileExpr(node.step)
		local slot, captured = node.var.slot, node.var.captured
		local body, s1, s2, s3
		if captured then
			body = compileBlock(withCheck(node.body))
		else
			body, s1, s2, s3 = loopBody(withCheck(node.body))
		end

		local function bounds(r)
			local a0, b0, c0 = start(r), limit(r), 1
			if step then
				c0 = step(r)
			end
			local a, b, c = tonumber(a0), tonumber(b0), tonumber(c0)
			if not a then
				error("invalid 'for' initial value (number expected, got " .. typeof(a0) .. ")")
			elseif not b then
				error("invalid 'for' limit (number expected, got " .. typeof(b0) .. ")")
			elseif not c then
				error("invalid 'for' step (number expected, got " .. typeof(c0) .. ")")
			end
			return a, b, c
		end

		if captured then
			return function(r)
				local a, b, c = bounds(r)
				for i = a, b, c do
					r[slot] = { i }
					local signal = body(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				end
				return nil
			end
		end
		if s3 then
			return function(r)
				local a, b, c = bounds(r)
				for i = a, b, c do
					r[slot] = i
					local signal = s1(r) or s2(r) or s3(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				end
				return nil
			end
		elseif s2 then
			return function(r)
				local a, b, c = bounds(r)
				for i = a, b, c do
					r[slot] = i
					local signal = s1(r) or s2(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				end
				return nil
			end
		end
		return function(r)
			local a, b, c = bounds(r)
			for i = a, b, c do
				r[slot] = i
				local signal = body(r)
				if signal and signal ~= CONTINUE then
					if signal == BREAK then
						break
					end
					return signal
				end
			end
			return nil
		end
	end

	local function compileGenericFor(node)
		local exprs, vars = node.exprs, node.vars
		local body, s1, s2, s3
		if #vars > 2 or vars[1].captured or (vars[2] and vars[2].captured) then
			body = compileBlock(withCheck(node.body))
		else
			body, s1, s2, s3 = loopBody(withCheck(node.body))
		end

		local first3
		if #exprs == 1 then
			first3 = compileMulti(exprs[1]) -- e.g. pairs(t): returns f, s, c directly
		else
			local list = compileList(exprs)
			first3 = function(r)
				local values = list(r)
				return values[1], values[2], values[3] -- (list's count is dropped)
			end
		end

		local count = #vars
		local anyCaptured = false
		for _, var in vars do
			anyCaptured = anyCaptured or var.captured
		end

		if count <= 2 and not anyCaptured then
			local slot1 = vars[1].slot
			local slot2 = vars[2] and vars[2].slot or slot1
			if s3 then
				return function(r)
					for a, b in getIterator(first3(r)) do
						r[slot2] = b
						r[slot1] = a
						local signal = s1(r) or s2(r) or s3(r)
						if signal and signal ~= CONTINUE then
							if signal == BREAK then
								break
							end
							return signal
						end
					end
					return nil
				end
			elseif s2 then
				return function(r)
					for a, b in getIterator(first3(r)) do
						r[slot2] = b
						r[slot1] = a
						local signal = s1(r) or s2(r)
						if signal and signal ~= CONTINUE then
							if signal == BREAK then
								break
							end
							return signal
						end
					end
					return nil
				end
			end
			return function(r)
				for a, b in getIterator(first3(r)) do
					r[slot2] = b
					r[slot1] = a -- written last, so slot1 wins if there is only one variable
					local signal = body(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				end
				return nil
			end
		end

		local declarers = {}
		for i, var in vars do
			declarers[i] = localDeclarer(var)
		end
		return function(r)
			local f, s, control = getIterator(first3(r))
			while true do
				CALLEE = f
				local values = pack(f(s, control))
				local firstValue = values[1]
				if firstValue == nil then
					break
				end
				control = firstValue
				for i = 1, count do
					declarers[i](r, values[i])
				end
				local signal = body(r)
				if signal and signal ~= CONTINUE then
					if signal == BREAK then
						break
					end
					return signal
				end
			end
			return nil
		end
	end

	local function compileReturn(node)
		local exprs = node.exprs
		if #exprs == 0 then
			return function(r)
				r[RESULT] = NO_VALUES
				return RETURN_MANY
			end
		elseif #exprs == 1 and not isMultiValue(exprs[1]) then
			local e = compileExpr(exprs[1])
			return function(r)
				r[RESULT] = e(r)
				return RETURN_ONE
			end
		elseif #exprs == 1 then
			local e = compileMulti(exprs[1])
			return function(r)
				r[RESULT] = pack(e(r))
				return RETURN_MANY
			end
		end
		local list = compileList(exprs)
		return function(r)
			local values, count = list(r)
			values.n = count
			r[RESULT] = values
			return RETURN_MANY
		end
	end

	-- `if <cond> then return thenFn(r) else return elseFn(r) end` (elseFn may
	-- be nil). Comparing a plain local with a constant, or testing a plain
	-- local, happens in the same closure instead of in one of its own.
	local function compileIf(condNode, thenFn, elseFn)
		if usesClasses and condNode.k == "Binary" and CLASS_COMPARE[condNode.op] then
			local cond = compileExpr(condNode)
			if elseFn then
				return function(r) if cond(r) then return thenFn(r) end return elseFn(r) end
			end
			return function(r) if cond(r) then return thenFn(r) end return end
		end
		local s = localSlot(condNode)
		if s then
			if elseFn then
				return function(r) if r[s] then return thenFn(r) end return elseFn(r) end
			end
			return function(r) if r[s] then return thenFn(r) end return end
		end
		s = condNode.k == "Binary" and condNode.right.k == "Const" and localSlot(condNode.left)
		if s then
			local op, c = condNode.op, condNode.right.value
			local fn
			if elseFn then
				if op == "<=" then fn = function(r) if r[s] <= c then return thenFn(r) end return elseFn(r) end
				elseif op == "<" then fn = function(r) if r[s] < c then return thenFn(r) end return elseFn(r) end
				elseif op == ">=" then fn = function(r) if r[s] >= c then return thenFn(r) end return elseFn(r) end
				elseif op == ">" then fn = function(r) if r[s] > c then return thenFn(r) end return elseFn(r) end
				elseif op == "==" then fn = function(r) if r[s] == c then return thenFn(r) end return elseFn(r) end
				elseif op == "~=" then fn = function(r) if r[s] ~= c then return thenFn(r) end return elseFn(r) end
				end
			else
				if op == "<=" then fn = function(r) if r[s] <= c then return thenFn(r) end return end
				elseif op == "<" then fn = function(r) if r[s] < c then return thenFn(r) end return end
				elseif op == ">=" then fn = function(r) if r[s] >= c then return thenFn(r) end return end
				elseif op == ">" then fn = function(r) if r[s] > c then return thenFn(r) end return end
				elseif op == "==" then fn = function(r) if r[s] == c then return thenFn(r) end return end
				elseif op == "~=" then fn = function(r) if r[s] ~= c then return thenFn(r) end return end
				end
			end
			if fn then
				return mark(fn, condNode.line)
			end
		end
		-- if a < b then, with two plain locals.
		s = condNode.k == "Binary" and localSlot(condNode.left)
		local t = s and localSlot(condNode.right)
		if t then
			local op = condNode.op
			local fn
			if elseFn then
				if op == "<=" then fn = function(r) if r[s] <= r[t] then return thenFn(r) end return elseFn(r) end
				elseif op == "<" then fn = function(r) if r[s] < r[t] then return thenFn(r) end return elseFn(r) end
				elseif op == ">=" then fn = function(r) if r[s] >= r[t] then return thenFn(r) end return elseFn(r) end
				elseif op == ">" then fn = function(r) if r[s] > r[t] then return thenFn(r) end return elseFn(r) end
				elseif op == "==" then fn = function(r) if r[s] == r[t] then return thenFn(r) end return elseFn(r) end
				elseif op == "~=" then fn = function(r) if r[s] ~= r[t] then return thenFn(r) end return elseFn(r) end
				end
			else
				if op == "<=" then fn = function(r) if r[s] <= r[t] then return thenFn(r) end return end
				elseif op == "<" then fn = function(r) if r[s] < r[t] then return thenFn(r) end return end
				elseif op == ">=" then fn = function(r) if r[s] >= r[t] then return thenFn(r) end return end
				elseif op == ">" then fn = function(r) if r[s] > r[t] then return thenFn(r) end return end
				elseif op == "==" then fn = function(r) if r[s] == r[t] then return thenFn(r) end return end
				elseif op == "~=" then fn = function(r) if r[s] ~= r[t] then return thenFn(r) end return end
				end
			end
			if fn then
				return mark(fn, condNode.line)
			end
		end
		local cond = compileExpr(condNode)
		if elseFn then
			return function(r)
				if cond(r) then
					return thenFn(r)
				end
				return elseFn(r)
			end
		end
		return function(r)
			if cond(r) then
				return thenFn(r)
			end
			return
		end
	end

	-- Decision trees. In
	--     if op <= 40 then if op <= 20 then A else B end elseif op <= 60 then C else D end
	-- every condition compares the same plain local with a constant and
	-- nothing runs between the tests, so the branch reached depends only on
	-- that local's value. Such a tree becomes one closure that walks the tree
	-- for a value the first time and remembers the branch, so later runs
	-- cost one table lookup however deep the tree is.
	local DECISION_OPS = { ["<="] = 1, ["<"] = 2, [">="] = 3, [">"] = 4, ["=="] = 5, ["~="] = 6 }
	local DECISION_MEMORY = 512 -- values remembered per tree

	local function decisionSlot(ifNode)
		local first = ifNode.conds[1]
		return first.k == "Binary" and DECISION_OPS[first.op] and first.right.k == "Const" and localSlot(first.left) or nil
	end

	-- Returns a tree node for `ifNode`, or nil if a condition does not fit.
	-- `compileBranch` compiles the blocks at the leaves. `counter[1]` counts
	-- the conditions.
	local function decisionNode(ifNode, s, compileBranch, counter)
		local n = #ifNode.conds
		for _, cond in ifNode.conds do
			local op = cond.k == "Binary" and DECISION_OPS[cond.op]
			if not op or cond.right.k ~= "Const" or localSlot(cond.left) ~= s then
				return nil
			elseif op <= 4 and type(cond.right.value) ~= "number" then
				return nil
			end
		end
		local function branch(nodes)
			if nodes == nil then
				return function()
					return
				end
			elseif #nodes == 1 and nodes[1].k == "If" then
				local inner = decisionNode(nodes[1], s, compileBranch, counter)
				if inner then
					return inner
				end
			end
			return compileBranch(nodes)
		end
		local node = { n = n, ops = create(n), consts = create(n), branches = create(n), line = ifNode.line }
		for i, cond in ifNode.conds do
			node.ops[i] = DECISION_OPS[cond.op]
			node.consts[i] = cond.right.value
			node.branches[i] = branch(ifNode.blocks[i])
		end
		node.elseBranch = branch(ifNode.elseBlock)
		counter[1] += n
		return node
	end

	-- Walks the tree for value `v` and returns the leaf closure.
	local function decide(node, v)
		while true do
			local ops, consts = node.ops, node.consts
			local nextNode = node.elseBranch
			for i = 1, node.n do
				local op, c = ops[i], consts[i]
				local hit
				if op == 1 then
					hit = v <= c
				elseif op == 2 then
					hit = v < c
				elseif op == 3 then
					hit = v >= c
				elseif op == 4 then
					hit = v > c
				elseif op == 5 then
					hit = v == c
				else
					hit = v ~= c
				end
				if hit then
					nextNode = node.branches[i]
					break
				end
			end
			if type(nextNode) == "function" then
				return nextNode
			end
			node = nextNode
		end
	end

	-- Returns the closure for a decision tree rooted at `ifNode`, or nil if
	-- it is not one (or has fewer than two conditions).
	local function compileDecision(ifNode, compileBranch)
		local s = decisionSlot(ifNode)
		if not s then
			return nil
		end
		-- Cheap check before compiling anything: two conditions at least.
		if #ifNode.conds < 2 then
			local function nested(nodes)
				return nodes ~= nil and #nodes == 1 and nodes[1].k == "If" and decisionSlot(nodes[1]) == s
			end
			if not nested(ifNode.blocks[1]) and not nested(ifNode.elseBlock) then
				return nil
			end
		end
		local counter = { 0 }
		local root = decisionNode(ifNode, s, compileBranch, counter)
		if not root then
			return nil
		end
		local memory, remembered = {}, 0
		return mark(function(r)
			local v = r[s]
			local leaf = memory[v]
			if leaf == nil then
				leaf = decide(root, v)
				local kind = type(v)
				if (kind == "number" and v == v or kind == "string") and remembered < DECISION_MEMORY then
					remembered += 1
					memory[v] = leaf
				end
			end
			return leaf(r)
		end, ifNode.line)
	end

	-- Every statement closure returns nil, or one of the signals above.
	-- If `nodes` is exactly `return <one expression>`, returns RETURN_ONE or
	-- RETURN_MANY and a closure for that expression; otherwise nil.
	local function branchReturn(nodes)
		if nodes == nil or #nodes ~= 1 or nodes[1].k ~= "Return" or #nodes[1].exprs ~= 1 then
			return nil
		end
		local e = nodes[1].exprs[1]
		if isMultiValue(e) then
			return RETURN_MANY, mark(compileMulti(e), nodes[1].line)
		end
		return RETURN_ONE, mark(compileExpr(e), nodes[1].line)
	end

	-- A class declaration: build the class (see declareClass), then make
	-- each method and hand it over.
	local function compileClass(node)
		local shape = { name = node.name, fields = node.fields, privateFields = node.privateFields, members = node.memberNames }
		local super = node.super and compileExpr(node.super)
		local open = node.open
		local hiddenSlot, hiddenCaptured = node.hidden.slot, node.hidden.captured
		local slot, captured = nil, false
		local assign = nil
		if node.var then
			slot, captured = node.var.slot, node.var.captured
		else
			assign = variableAssigner(node.target)
		end
		local count = #node.members
		local makers, names, slots = {}, {}, {}
		for i, member in node.members do
			makers[i] = compileFunction(member.func)
			names[i] = member.name
			slots[i] = member.slot or false
		end
		local cached = nil -- one class per declaration, unless it extends
		return mark(function(r)
			local rec
			if super then
				rec = declareClass(shape, nil, super(r), true, open)
			else
				rec = declareClass(shape, cached, nil, false, open)
				cached = rec
			end
			r[hiddenSlot] = if hiddenCaptured then { rec } else rec
			if slot then
				r[slot] = if captured then { rec.proxy } else rec.proxy
			end
			for i = 1, count do
				local fn = makers[i](r)
				if slots[i] then
					rec.privateMethods[slots[i]] = fn
				else
					addClassMethod(rec, names[i], fn)
				end
			end
			if assign then
				assign(r, rec.proxy)
			end
		end, node.line)
	end

	local function compileStatementRaw(node)
		local k = node.k
		if node == CHECK_NODE then
			return check
		elseif k == "Local" then
			return compileLocal(node)
		elseif k == "LocalFunction" then
			local slot, captured = node.var.slot, node.var.captured
			local make = compileFunction(node.func)
			if captured then
				return function(r)
					local box = {}
					r[slot] = box -- the box exists first, so the function can see itself
					box[1] = make(r)
				end
			end
			return function(r)
				r[slot] = make(r)
			end
		elseif k == "Class" then
			return compileClass(node)
		elseif k == "Assign" then
			return compileAssign(node)
		elseif k == "CompoundAssign" then
			return compileCompoundAssign(node)
		elseif k == "CallStatement" then
			-- f(a, b) and o:m(a, b) as statements: make the call here, one stack
			-- frame less. (A statement closure must return nil, so it cannot
			-- simply be the call closure.)
			local callNode = node.call
			local args = callNode.args
			if #args <= 2 then
				local a1, a2
				if #args == 1 then
					a1 = compileMulti(args[1])
				elseif #args == 2 then
					a1, a2 = compileExpr(args[1]), compileMulti(args[2])
				end
				if callNode.k == "Method" and not allSimple(args) then
					local call = compileExpr(callNode)
					return function(r)
						call(r)
					end
				elseif callNode.k == "Method" then
					local obj, name = compileExpr(callNode.obj), callNode.name
					if #args == 0 then
						return mark(function(r)
							local o = obj(r)
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							f(o)
						end, callNode.line)
					elseif #args == 1 then
						return mark(function(r)
							local o = obj(r)
							local f = o[name]
							if f == nil then
								missingMethod(o, name)
							end
							CALLEE = f
							f(o, a1(r))
						end, callNode.line)
					end
					return mark(function(r)
						local o = obj(r)
						local f = o[name]
						if f == nil then
							missingMethod(o, name)
						end
						CALLEE = f
						f(o, a1(r), a2(r))
					end, callNode.line)
				end
				local fn = compileExpr(callNode.fn)
				if #args == 0 then
					return mark(function(r)
						local f = fn(r)
						CALLEE = f
						f()
					end, callNode.line)
				elseif #args == 1 then
					return mark(function(r)
						local f = fn(r)
						CALLEE = f
						f(a1(r))
					end, callNode.line)
				end
				return mark(function(r)
					local f = fn(r)
					CALLEE = f
					f(a1(r), a2(r))
				end, callNode.line)
			end
			local call = compileExpr(callNode)
			return function(r)
				call(r)
			end
		elseif k == "Do" then
			return compileBlock(node.body)
		elseif k == "While" then
			local cond = compileExpr(node.cond)
			local condSlot = localSlot(node.cond)
			local plain = not condSlot and not (node.cond.k == "Const" and node.cond.value)
			local body, s1, s2, s3
			if plain then
				body, s1, s2, s3 = loopBody(withCheck(node.body))
			else
				body = compileBlock(withCheck(node.body))
			end
			if s3 then
				return function(r)
					while cond(r) do
						local signal = s1(r) or s2(r) or s3(r)
						if signal and signal ~= CONTINUE then
							if signal == BREAK then
								break
							end
							return signal
						end
					end
					return nil
				end
			elseif s2 then
				return function(r)
					while cond(r) do
						local signal = s1(r) or s2(r)
						if signal and signal ~= CONTINUE then
							if signal == BREAK then
								break
							end
							return signal
						end
					end
					return nil
				end
			end
			if node.cond.k == "Const" and node.cond.value then -- while true do
				return function(r)
					while true do
						local signal = body(r)
						if signal and signal ~= CONTINUE then
							if signal == BREAK then
								break
							end
							return signal
						end
					end
					return nil
				end
			elseif condSlot then
				return function(r)
					while r[condSlot] do
						local signal = body(r)
						if signal and signal ~= CONTINUE then
							if signal == BREAK then
								break
							end
							return signal
						end
					end
					return nil
				end
			end
			return function(r)
				while cond(r) do
					local signal = body(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				end
				return nil
			end
		elseif k == "Repeat" then
			local body, cond = compileBlock(withCheck(node.body)), compileExpr(node.cond)
			return function(r)
				repeat
					local signal = body(r)
					if signal and signal ~= CONTINUE then
						if signal == BREAK then
							break
						end
						return signal
					end
				until cond(r)
				return nil
			end
		elseif k == "If" then
			-- A lone `if c then return x [else return y] end` keeps its own
			-- path below (it saves a stack frame for recursive calls).
			local simple = #node.conds == 1 and (branchReturn(node.blocks[1]) or branchReturn(node.elseBlock))
			if not simple then
				local decision = compileDecision(node, compileBlock)
				if decision then
					return decision
				end
			end
			local conds, blocks = {}, {}
			for i, cond in node.conds do
				conds[i] = compileExpr(cond)
				blocks[i] = compileBlock(node.blocks[i])
			end
			local elseBlock = node.elseBlock and compileBlock(node.elseBlock)
			if #conds == 1 then
				local cond, thenBlock = conds[1], blocks[1]
				-- A branch that is just `return <one expression>` is evaluated
				-- here, so a recursive call in it uses one stack frame less.
				local thenKind, thenValue = branchReturn(node.blocks[1])
				local elseKind, elseValue = branchReturn(node.elseBlock)
				if thenKind or elseKind then
					return function(r)
						if cond(r) then
							if thenKind == RETURN_ONE then
								r[RESULT] = thenValue(r)
								return RETURN_ONE
							elseif thenKind == RETURN_MANY then
								r[RESULT] = pack(thenValue(r))
								return RETURN_MANY
							end
							return thenBlock(r)
						end
						if elseKind == RETURN_ONE then
							r[RESULT] = elseValue(r)
							return RETURN_ONE
						elseif elseKind == RETURN_MANY then
							r[RESULT] = pack(elseValue(r))
							return RETURN_MANY
						elseif elseBlock then
							return elseBlock(r)
						end
						return nil
					end
				end
				return compileIf(node.conds[1], thenBlock, elseBlock)
			end
			local n = #conds
			return function(r)
				for i = 1, n do
					if conds[i](r) then
						return blocks[i](r)
					end
				end
				if elseBlock then
					return elseBlock(r)
				end
				return nil
			end
		elseif k == "NumericFor" then
			return compileNumericFor(node)
		elseif k == "GenericFor" then
			return compileGenericFor(node)
		elseif k == "Return" then
			return compileReturn(node)
		elseif k == "Break" then
			return function()
				return BREAK
			end
		elseif k == "Continue" then
			return function()
				return CONTINUE
			end
		end
		error("unknown statement " .. tostring(k))
	end

	local function compileStatement(node)
		return mark(compileStatementRaw(node), node.line)
	end

	compileBlock = function(nodes)
		nodes = flatten(nodes)
		local count = #nodes
		local last = nodes[count]
		-- A block ending in `return <one expression>` evaluates that expression
		-- itself instead of calling a separate return closure. Recursive
		-- calls such as `return f(n - 1)` then use one Luau stack frame less,
		-- so scripts can recurse deeper.
		if count >= 2 and last.k == "Return" and #last.exprs == 1 then
			local list = {}
			for i = 1, count - 1 do
				list[i] = compileStatement(nodes[i])
			end
			local tailNode = last.exprs[1]
			local many = isMultiValue(tailNode)
			local tail = if many then compileMulti(tailNode) else compileExpr(tailNode)
			local n = count - 1
			if n == 1 then
				local first = list[1]
				if many then
					return mark(function(r)
						local signal = first(r)
						if signal then
							return signal
						end
						r[RESULT] = pack(tail(r))
						return RETURN_MANY
					end, last.line)
				end
				return mark(function(r)
					local signal = first(r)
					if signal then
						return signal
					end
					r[RESULT] = tail(r)
					return RETURN_ONE
				end, last.line)
			end
			if many then
				return mark(function(r)
					for i = 1, n do
						local signal = list[i](r)
						if signal then
							return signal
						end
					end
					r[RESULT] = pack(tail(r))
					return RETURN_MANY
				end, last.line)
			end
			return mark(function(r)
				for i = 1, n do
					local signal = list[i](r)
					if signal then
						return signal
					end
				end
				r[RESULT] = tail(r)
				return RETURN_ONE
			end, last.line)
		end

		local list = {}
		for i, node in nodes do
			list[i] = compileStatement(node)
		end
		local n = #list
		if n == 0 then
			return function()
				return nil
			end
		elseif n == 1 then
			return list[1]
		elseif n == 2 then
			local first, second = list[1], list[2]
			return function(r)
				local signal = first(r)
				if signal then
					return signal
				end
				return second(r)
			end
		elseif n == 3 then
			local first, second, third = list[1], list[2], list[3]
			return function(r)
				local signal = first(r) or second(r)
				if signal then
					return signal
				end
				return third(r)
			end
		elseif n == 4 then
			local first, second, third, fourth = list[1], list[2], list[3], list[4]
			return function(r)
				local signal = first(r) or second(r) or third(r)
				if signal then
					return signal
				end
				return fourth(r)
			end
		end
		return function(r)
			for i = 1, n do
				local signal = list[i](r)
				if signal then
					return signal
				end
			end
			return nil
		end
	end

	-- `return a, b, c` as a closure that returns the values themselves.
	local function compileReturnValues(node)
		local exprs = node.exprs
		local n = #exprs
		if n > 6 then
			local list = compileList(exprs)
			return function(r)
				local values, count = list(r)
				return unpack(values, 1, count)
			end
		end
		local items = {}
		for i, e in exprs do
			items[i] = if i == n then compileMulti(e) else compileExpr(e)
		end
		local e1, e2, e3, e4, e5, e6 = unpack(items, 1, 6)
		if n == 0 then
			return function()
				return
			end
		elseif n == 1 then
			return e1
		elseif n == 2 then
			return function(r)
				return e1(r), e2(r)
			end
		elseif n == 3 then
			return function(r)
				return e1(r), e2(r), e3(r)
			end
		elseif n == 4 then
			return function(r)
				return e1(r), e2(r), e3(r), e4(r)
			end
		elseif n == 5 then
			return function(r)
				return e1(r), e2(r), e3(r), e4(r), e5(r)
			end
		elseif n == 6 then
			return function(r)
				return e1(r), e2(r), e3(r), e4(r), e5(r), e6(r)
			end
		end
		return nil
	end

	-- Compiles a block that is the last thing its function does (the
	-- function's final statement, or a branch of a final `if`). Unlike a
	-- statement closure, the result returns the function's return values
	-- directly, so `if a then return x, y else return z end` at the end of a
	-- function builds no table of results.
	local compileTail
	compileTail = function(nodes)
		nodes = flatten(nodes)
		local count = #nodes
		local last = nodes[count]
		local final
		if last and last.k == "Return" then
			final = mark(compileReturnValues(last), last.line)
		elseif last and last.k == "If" then
			final = compileDecision(last, compileTail)
		end
		if final then
			-- done
		elseif last and last.k == "If" then
			local elseTail = last.elseBlock and compileTail(last.elseBlock)
			if #last.conds == 1 then
				final = compileIf(last.conds[1], compileTail(last.blocks[1]), elseTail)
			else
				local conds, tails = {}, {}
				for i, cond in last.conds do
					conds[i] = compileExpr(cond)
					tails[i] = compileTail(last.blocks[i])
				end
				local n = #conds
				final = function(r)
					for i = 1, n do
						if conds[i](r) then
							return tails[i](r)
						end
					end
					if elseTail then
						return elseTail(r)
					end
					return
				end
			end
		elseif last and last.k == "Do" then
			final = compileTail(last.body)
		end

		local n = if final then count - 1 else count
		if n == 0 then
			return final or function()
				return
			end
		end
		local list = {}
		for i = 1, n do
			list[i] = compileStatement(nodes[i])
		end
		if n == 1 and final then
			local first = list[1]
			return function(r)
				local signal = first(r)
				if signal == RETURN_ONE then
					return r[RESULT]
				elseif signal == RETURN_MANY then
					local values = r[RESULT]
					return unpack(values, 1, values.n)
				end
				return final(r)
			end
		end
		return function(r)
			for i = 1, n do
				local signal = list[i](r)
				if signal == RETURN_ONE then
					return r[RESULT]
				elseif signal == RETURN_MANY then
					local values = r[RESULT]
					return unpack(values, 1, values.n)
				end
			end
			if final then
				return final(r)
			end
			return
		end
	end

	-- Returns make(parentFrame), which creates the real Luau function. Each
	-- call of that function gets a fresh frame table `r`.
	compileFunction = function(proto)
		local upvalueCount = #proto.upvals
		local parentEnvIndex = envIndex
		local myEnvIndex = upvalueCount + 1
		envIndex = myEnvIndex
		-- The body's statements run straight from the function's own frame
		-- (not through a block closure), and a final `return <expression>`
		-- is returned directly. A script call then takes two Luau stack frames:
		-- the closure making the call and this function.
		-- Likewise a final `if c then return a else return b end`.
		local body = flatten(proto.body)
		local statements, statementCount, tail = {}, #body, nil
		local tailCond, thenValue, elseValue
		local last = body[statementCount]
		if last and last.k == "Return" and #last.exprs == 1 then
			statementCount -= 1
			tail = mark(compileMulti(last.exprs[1]), last.line)
		elseif last and last.k == "If" and #last.conds == 1 and branchReturn(last.blocks[1]) and branchReturn(last.elseBlock) then
			statementCount -= 1
			tailCond = compileExpr(last.conds[1])
			thenValue = select(2, branchReturn(last.blocks[1]))
			elseValue = select(2, branchReturn(last.elseBlock))
		elseif last and (last.k == "Return" or last.k == "If" or last.k == "Do") then
			-- Any other final return or `if`: see compileTail.
			statementCount -= 1
			tail = compileTail({ last })
		end
		for i = 1, statementCount do
			statements[i] = compileStatement(body[i])
		end
		if check then
			-- Every call, from the script or the host, runs the statements:
			-- the check goes first. (A function that is only a final return
			-- now has one statement.)
			table.insert(statements, 1, check)
			statementCount += 1
		end
		envIndex = parentEnvIndex
		local paramCount = #proto.params
		local isVararg = proto.isVararg
		-- What debug.info reports: `function a.b:c()` is named "c", the main chunk "".
		local shortName = if proto.name == nil or proto.name == "main chunk" then "" else match(proto.name, "[^.:]*$")
		local definedLine = if proto.line and proto.line > 0 then proto.line else 1

		local capturedParams = {}
		for _, var in proto.params do
			if var.captured then
				capturedParams[#capturedParams + 1] = var.slot
			end
		end
		local capturedCount = #capturedParams

		local fromParentLocal, sourceIndex = {}, {}
		for i, desc in proto.upvals do
			fromParentLocal[i] = desc.fromParentLocal
			sourceIndex[i] = desc.index
		end

		-- The body as entered from outside the script, under xpcall (see
		-- protect). One per function, not per closure: it is given the
		-- closure's upvalues.
		local function run(upvalues, ...)
			-- Arguments land straight in their slots (4, 5, ...). Any
			-- extra ones sit in later slots, which every local overwrites
			-- when it is declared.
			local varargs = if isVararg then pack(select(paramCount + 1, ...)) else false
			local r = { upvalues, varargs, false, ... }
			for i = 1, capturedCount do
				local slot = capturedParams[i]
				r[slot] = { r[slot] }
			end

			for i = 1, statementCount do
				local signal = statements[i](r)
				if signal == RETURN_ONE then
					return r[RESULT]
				elseif signal == RETURN_MANY then
					local values = r[RESULT]
					return unpack(values, 1, values.n)
				end
			end
			if tail then
				return tail(r)
			elseif tailCond then
				if tailCond(r) then
					return thenValue(r)
				end
				return elseValue(r)
			end
			return
		end

		-- What an entry function answers when debug.info, getfenv or setfenv
		-- ask about it. Kept out of the entry function so that it holds fewer
		-- upvalues and is cheaper to create.
		local function special(upvalues, a, b)
			if a == INFO_SENTINEL then
				return shortName, definedLine, paramCount, isVararg, chunkName
			end
			if b ~= nil then
				upvalues[myEnvIndex] = adoptEnvironment(b)
			end
			return upvalues[myEnvIndex]
		end

		-- A function that captures nothing is made once and handed out again
		-- while its environment is the creating function's, as Luau does.
		local canShare = upvalueCount == 0 and not usesClasses and proto.name ~= "main chunk"
		local sharedEntry, sharedUpvalues = nil, nil

		return function(parent)
			if sharedEntry ~= nil and sharedUpvalues[myEnvIndex] == parent[UPVALUES][parentEnvIndex] then
				return sharedEntry
			end
			-- Collect the boxes this function shares with its parent.
			local upvalues = create(myEnvIndex)
			for i = 1, upvalueCount do
				if fromParentLocal[i] then
					upvalues[i] = parent[sourceIndex[i]]
				else
					upvalues[i] = parent[UPVALUES][sourceIndex[i]]
				end
			end
			-- A new function starts with the environment of the function
			-- that created it.
			upvalues[myEnvIndex] = parent[UPVALUES][parentEnvIndex]

			-- A function with up to three parameters and no `...` takes
			-- them as parameters of its own: its frame is then built in
			-- one step, which a vararg function cannot do. Each of these
			-- is `entry` below with the arguments spelled out.
			local entry
			if isVararg or paramCount > 3 then
				entry = function(...)
					-- Called from inside the script: run directly (the body is repeated
					-- here, not called, to save a Luau stack frame per script call and
					-- so allow deeper recursion). Called from anywhere else: run under
					-- xpcall so errors name script lines.
					if CALLEE == entry or SITES[info(2, "f")] ~= nil then
						CALLEE = nil
						-- Arguments land straight in their slots (4, 5, ...). Any
						-- extra ones sit in later slots, which every local overwrites
						-- when it is declared.
						local varargs = if isVararg then pack(select(paramCount + 1, ...)) else false
						local r = { upvalues, varargs, false, ... }
						for i = 1, capturedCount do
							local slot = capturedParams[i]
							r[slot] = { r[slot] }
						end

						for i = 1, statementCount do
							local signal = statements[i](r)
							if signal == RETURN_ONE then
								return r[RESULT]
							elseif signal == RETURN_MANY then
								local values = r[RESULT]
								return unpack(values, 1, values.n)
							end
						end
						if tail then
							return tail(r)
						elseif tailCond then
							if tailCond(r) then
								return thenValue(r)
							end
							return elseValue(r)
						end
						return
					end
					local first = ...
					if first == INFO_SENTINEL or first == ENV_SENTINEL then -- debug.info, getfenv or setfenv asking
						return special(upvalues, ...)
					end
					return enter(run, upvalues, ...)
				end

			elseif paramCount == 0 then
				entry = function(a, b)
					if CALLEE == entry or SITES[info(2, "f")] ~= nil then
						CALLEE = nil
						local r = { upvalues, false, false }
						for i = 1, capturedCount do
							local slot = capturedParams[i]
							r[slot] = { r[slot] }
						end

						for i = 1, statementCount do
							local signal = statements[i](r)
							if signal == RETURN_ONE then
								return r[RESULT]
							elseif signal == RETURN_MANY then
								local values = r[RESULT]
								return unpack(values, 1, values.n)
							end
						end
						if tail then
							return tail(r)
						elseif tailCond then
							if tailCond(r) then
								return thenValue(r)
							end
							return elseValue(r)
						end
						return
					end
					if a == INFO_SENTINEL or a == ENV_SENTINEL then
						return special(upvalues, a, b)
					end
					return enter(run, upvalues, a, b)
				end
			elseif paramCount == 1 then
				entry = function(a, b)
					if CALLEE == entry or SITES[info(2, "f")] ~= nil then
						CALLEE = nil
						local r = { upvalues, false, false, a }
						for i = 1, capturedCount do
							local slot = capturedParams[i]
							r[slot] = { r[slot] }
						end

						for i = 1, statementCount do
							local signal = statements[i](r)
							if signal == RETURN_ONE then
								return r[RESULT]
							elseif signal == RETURN_MANY then
								local values = r[RESULT]
								return unpack(values, 1, values.n)
							end
						end
						if tail then
							return tail(r)
						elseif tailCond then
							if tailCond(r) then
								return thenValue(r)
							end
							return elseValue(r)
						end
						return
					end
					if a == INFO_SENTINEL or a == ENV_SENTINEL then
						return special(upvalues, a, b)
					end
					return enter(run, upvalues, a, b)
				end
			elseif paramCount == 2 then
				entry = function(a, b)
					if CALLEE == entry or SITES[info(2, "f")] ~= nil then
						CALLEE = nil
						local r = { upvalues, false, false, a, b }
						for i = 1, capturedCount do
							local slot = capturedParams[i]
							r[slot] = { r[slot] }
						end

						for i = 1, statementCount do
							local signal = statements[i](r)
							if signal == RETURN_ONE then
								return r[RESULT]
							elseif signal == RETURN_MANY then
								local values = r[RESULT]
								return unpack(values, 1, values.n)
							end
						end
						if tail then
							return tail(r)
						elseif tailCond then
							if tailCond(r) then
								return thenValue(r)
							end
							return elseValue(r)
						end
						return
					end
					if a == INFO_SENTINEL or a == ENV_SENTINEL then
						return special(upvalues, a, b)
					end
					return enter(run, upvalues, a, b)
				end
			else
				entry = function(a, b, c)
					if CALLEE == entry or SITES[info(2, "f")] ~= nil then
						CALLEE = nil
						local r = { upvalues, false, false, a, b, c }
						for i = 1, capturedCount do
							local slot = capturedParams[i]
							r[slot] = { r[slot] }
						end

						for i = 1, statementCount do
							local signal = statements[i](r)
							if signal == RETURN_ONE then
								return r[RESULT]
							elseif signal == RETURN_MANY then
								local values = r[RESULT]
								return unpack(values, 1, values.n)
							end
						end
						if tail then
							return tail(r)
						elseif tailCond then
							if tailCond(r) then
								return thenValue(r)
							end
							return elseValue(r)
						end
						return
					end
					if a == INFO_SENTINEL or a == ENV_SENTINEL then
						return special(upvalues, a, b)
					end
					return enter(run, upvalues, a, b, c)
				end
			end

			local variant = if isVararg or paramCount > 3 then 4 else paramCount
			if not ENTRY_KNOWN[variant] then
				ENTRY_KNOWN[variant] = true
				ENTRY_LINES[info(entry, "l")] = true
				RUN_LINE = info(run, "l")
			end
			if canShare then
				sharedEntry, sharedUpvalues = entry, upvalues
			end
			return entry
		end
	end

	return compileFunction
end

--------------------------------------------------------------------------------
-- 4. Default environment
--------------------------------------------------------------------------------

-- Globals a script sees when no environment is passed. Roblox-only names are
-- simply nil when this runs outside Roblox.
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
-- (or the stand-ins) for every script loaded after it.
table.freeze(DEFAULT_GLOBALS)

local function newDefaultEnvironment()
	return setmetatable({}, { __index = DEFAULT_GLOBALS, __metatable = "The metatable is locked" })
end

--#if FULL (tools/build.luau leaves everything up to the matching --#end out of LumenLite.luau)
--------------------------------------------------------------------------------
-- 5. Bytecode: save a compiled script as a string, and read it back
--------------------------------------------------------------------------------
--[[
	The bytecode stores the syntax tree after the parser has resolved every
	name, so loading it skips the lexer and parser entirely and goes straight
	to building closures.

	Layout (every integer is an unsigned LEB128 varint):
	  "\27LSB"  version
	  flags (version 5 on): 1 if the script uses class syntax
	  string count, then each string as its length followed by its bytes
	  the main function node

	A node is its kind number from NODE_KINDS followed by its fields, in the
	order listed there. Kind number 0 means "no node".
]]

local BYTECODE_SIGNATURE = "\27LSB"
local BYTECODE_VERSION = 6 -- 2: lines and chunk name for runtime errors; 3: operator lines; 4: IfLocalExpr; 5: classes; 6: Captured
local OLDEST_BYTECODE_VERSION = 3 -- an older version is a newer one without its newest node kinds, so it still loads

-- Every node kind and its fields, as "name:type". The types are:
--   node, node?, nodes, nodes?, blocks (a list of node lists), var, vars,
--   uint, line (a uint where 0 means none), bool, string, string?, strings,
--   const, upvals, items, var? (0 means none), count (a uint that may be
--   0), members (a class's methods), set (strings, read as a set)
local NODE_KINDS = {
	-- expressions
	{ "Const", "value:const" },
	{ "LocalVar", "var:var" },
	{ "Upvalue", "index:uint" },
	{ "Global", "name:string" },
	{ "Index", "line:line obj:node key:node" },
	{ "Call", "line:line fn:node args:nodes" },
	{ "Method", "line:line obj:node name:string args:nodes" },
	{ "Vararg", "" },
	{ "Function", "params:vars isVararg:bool body:nodes upvals:upvals name:string? source:string?" },
	{ "Paren", "inner:node" },
	{ "Binary", "line:line op:string left:node right:node" },
	{ "Unary", "line:line op:string operand:node" },
	{ "Table", "items:items" },
	{ "IfExpr", "conds:nodes values:nodes elseValue:node" },
	{ "Interpolated", "strings:strings exprs:nodes" },
	-- statements
	{ "Local", "line:line vars:vars exprs:nodes" },
	{ "LocalFunction", "line:line var:var func:node" },
	{ "Assign", "line:line targets:nodes exprs:nodes" },
	{ "CompoundAssign", "line:line target:node op:string value:node" },
	{ "CallStatement", "line:line call:node" },
	{ "Do", "line:line body:nodes" },
	{ "While", "line:line cond:node body:nodes" },
	{ "Repeat", "line:line body:nodes cond:node" },
	{ "If", "line:line conds:nodes blocks:blocks elseBlock:nodes?" },
	{ "NumericFor", "line:line var:var start:node limit:node step:node? body:nodes" },
	{ "GenericFor", "line:line vars:vars exprs:nodes body:nodes" },
	{ "Return", "line:line exprs:nodes" },
	{ "Break", "line:line" },
	{ "Continue", "line:line" },
	-- version 4
	{ "IfLocalExpr", "var:var init:node value:node elseValue:node" },
	-- version 5
	{ "ClassGlobal", "name:string" },
	{ "Private", "line:line owner:node obj:node slot:uint static:bool stash:var?" },
	{
		"Class",
		"line:line name:string var:var? target:node? hidden:var super:node? open:bool fields:strings privateFields:count memberNames:set members:members",
	},
	{ "Captured", "index:uint" }, -- an Upvalue whose value itself was captured (its `direct` flag)
}

-- How many node kinds each bytecode version knows.
local KIND_COUNTS = { [3] = 29, [4] = 30, [5] = 33, [6] = 34 }

-- Lookups built from NODE_KINDS: kind name -> number, number -> fields.
local KIND_NUMBER, KIND_INFO = {}, {}

-- What a bare `class A` may assign to.
local ASSIGNABLE_KINDS = { LocalVar = true, Upvalue = true, Global = true }

-- Nodes whose body may hold break and continue.
local LOOP_KINDS = { While = true, Repeat = true, NumericFor = true, GenericFor = true }

-- The operators each kind of node may hold; the decoder refuses others.
local OPERATORS = { Binary = BINARY_PRIORITY, Unary = { ["not"] = true, ["-"] = true, ["#"] = true }, CompoundAssign = {} }
for _, op in COMPOUND_OPS do
	OPERATORS.CompoundAssign[op] = true
end
for number, entry in NODE_KINDS do
	local fields = {}
	for name, fieldType in string.gmatch(entry[2], "(%w+):([%w?]+)") do
		fields[#fields + 1] = { name = name, type = fieldType }
	end
	KIND_NUMBER[entry[1]] = number
	KIND_INFO[number] = { kind = entry[1], fields = fields }
end

local function encode(proto)
	local out, n = {}, 0
	local strings, stringIndex = {}, {}

	local function emit(s)
		n += 1
		out[n] = s
	end

	local function uint(value)
		while value >= 128 do
			emit(char(value % 128 + 128))
			value = value // 128
		end
		emit(char(value))
	end

	-- Strings go into a shared table and are written as an index (0 = nil).
	local function str(s)
		if s == nil then
			uint(0)
			return
		end
		local index = stringIndex[s]
		if not index then
			index = #strings + 1
			strings[index] = s
			stringIndex[s] = index
		end
		uint(index)
	end

	local function const(value)
		local t = type(value)
		if value == nil then
			uint(0)
		elseif value == false then
			uint(1)
		elseif value == true then
			uint(2)
		elseif t == "number" then
			if value == floor(value) and value >= 0 and value < 2 ^ 53 and 1 / value > 0 then -- not -0
				uint(3)
				uint(value)
			elseif value == floor(value) and value < 0 and value > -2 ^ 53 then
				uint(4)
				uint(-value)
			else
				uint(5)
				emit(string.pack("<d", value))
			end
		elseif t == "string" then
			uint(6)
			str(value)
		else
			error("cannot save a constant of type " .. t)
		end
	end

	local writeNode

	local function writeNodes(list)
		uint(#list)
		for _, node in list do
			writeNode(node)
		end
	end

	local function writeVar(var)
		uint(var.slot * 2 + (if var.captured then 1 else 0))
	end

	local function writeField(fieldType, value)
		if fieldType == "node" then
			writeNode(value)
		elseif fieldType == "node?" then
			if value == nil then
				uint(0)
			else
				writeNode(value)
			end
		elseif fieldType == "nodes" then
			writeNodes(value)
		elseif fieldType == "nodes?" then
			if value == nil then
				uint(0)
			else
				uint(1)
				writeNodes(value)
			end
		elseif fieldType == "blocks" then
			uint(#value)
			for _, list in value do
				writeNodes(list)
			end
		elseif fieldType == "var" then
			writeVar(value)
		elseif fieldType == "var?" then
			if value == nil then
				uint(0)
			else
				writeVar(value)
			end
		elseif fieldType == "count" then
			uint(value)
		elseif fieldType == "set" then
			local list = {}
			for name in value do
				list[#list + 1] = name
			end
			table.sort(list)
			uint(#list)
			for _, name in list do
				str(name)
			end
		elseif fieldType == "members" then
			uint(#value)
			for _, member in value do
				str(member.name)
				uint(member.slot or 0)
				writeNode(member.func)
			end
		elseif fieldType == "vars" then
			uint(#value)
			for _, var in value do
				writeVar(var)
			end
		elseif fieldType == "uint" then
			uint(value)
		elseif fieldType == "line" then
			uint(value or 0)
		elseif fieldType == "bool" then
			uint(if value then 1 else 0)
		elseif fieldType == "string" or fieldType == "string?" then
			str(value)
		elseif fieldType == "strings" then
			uint(#value)
			for _, s in value do
				str(s)
			end
		elseif fieldType == "const" then
			const(value)
		elseif fieldType == "upvals" then
			uint(#value)
			for _, desc in value do
				uint(desc.index * 2 + (if desc.fromParentLocal then 1 else 0))
			end
		elseif fieldType == "items" then
			uint(#value)
			for _, item in value do
				if item.key then
					uint(1)
					writeNode(item.key)
				else
					uint(0)
				end
				writeNode(item.value)
			end
		else
			error("unknown field type " .. fieldType)
		end
	end

	writeNode = function(node)
		local number = KIND_NUMBER[if node.direct then "Captured" else node.k]
		uint(number)
		for _, field in KIND_INFO[number].fields do
			writeField(field.type, node[field.name])
		end
	end

	writeNode(proto)
	local body = concat(out, "", 1, n)

	-- Now the header and string table, which go in front of the tree.
	out, n = {}, 0
	emit(BYTECODE_SIGNATURE)
	uint(BYTECODE_VERSION)
	uint(if proto.usesClasses then 1 else 0)
	uint(#strings)
	for _, s in strings do
		uint(#s)
		emit(s)
	end
	emit(body)
	return concat(out, "", 1, n)
end

local function decode(data: string)
	local pos = #BYTECODE_SIGNATURE + 1
	local size = #data

	local function fail(message)
		error("invalid bytecode: " .. message, 0)
	end

	if sub(data, 1, #BYTECODE_SIGNATURE) ~= BYTECODE_SIGNATURE then
		fail("missing signature")
	end

	local function uint()
		local value, scale = 0, 1
		while true do
			local b = byte(data, pos)
			if not b then
				fail("unexpected end of data")
			end
			pos += 1
			if b < 128 then
				return value + b * scale
			end
			value += (b - 128) * scale
			scale *= 128
			if scale > 2 ^ 56 then
				fail("number too large")
			end
		end
	end

	local version = uint()
	if version < OLDEST_BYTECODE_VERSION or version > BYTECODE_VERSION then
		fail("unsupported version " .. version .. " (expected " .. OLDEST_BYTECODE_VERSION .. " to " .. BYTECODE_VERSION .. ")")
	end
	local kindCount = KIND_COUNTS[version]
	local flags = if version >= 5 then uint() else 0
	if flags > 1 then
		fail("unknown flags " .. flags)
	end

	local strings = {}
	for i = 1, uint() do
		local length = uint()
		if pos + length - 1 > size then
			fail("string runs past the end")
		end
		strings[i] = sub(data, pos, pos + length - 1)
		pos += length
	end

	local function str()
		local index = uint()
		if index == 0 then
			return nil
		end
		local s = strings[index]
		if s == nil then
			fail("bad string index")
		end
		return s
	end

	local function const()
		local tag = uint()
		if tag == 0 then
			return nil
		elseif tag == 1 then
			return false
		elseif tag == 2 then
			return true
		elseif tag == 3 then
			return uint()
		elseif tag == 4 then
			return -uint()
		elseif tag == 5 then
			if pos + 7 > size then
				fail("unexpected end of data")
			end
			local value = string.unpack("<d", data, pos)
			pos += 8
			return value
		elseif tag == 6 then
			local s = str()
			if s == nil then
				fail("bad string constant")
			end
			return s
		end
		fail("bad constant tag " .. tag)
	end

	-- Slots 1-3 of a frame are internal, so no variable may point at them.
	local function var()
		local value = uint()
		local slot = value // 2
		if slot <= FIRST_SLOT_OFFSET then
			fail("bad variable slot")
		end
		return { slot = slot, captured = value % 2 == 1 }
	end

	local readNode

	local function readNodes()
		local list = {}
		for i = 1, uint() do
			list[i] = readNode(true)
		end
		return list
	end

	local function readField(fieldType)
		if fieldType == "node" then
			return readNode(true)
		elseif fieldType == "node?" then
			return readNode(false)
		elseif fieldType == "nodes" then
			return readNodes()
		elseif fieldType == "nodes?" then
			if uint() == 0 then
				return nil
			end
			return readNodes()
		elseif fieldType == "blocks" then
			local blocks = {}
			for i = 1, uint() do
				blocks[i] = readNodes()
			end
			return blocks
		elseif fieldType == "var" then
			return var()
		elseif fieldType == "var?" then
			if byte(data, pos) == 0 then
				pos += 1
				return nil
			end
			return var()
		elseif fieldType == "count" then
			return uint()
		elseif fieldType == "set" then
			local set = {}
			for _ = 1, uint() do
				local name = str()
				if name == nil then
					fail("missing string")
				end
				set[name] = true
			end
			return set
		elseif fieldType == "members" then
			local members = {}
			for i = 1, uint() do
				local name = str()
				if name == nil then
					fail("missing string")
				end
				local slot = uint()
				local func = readNode(true)
				if func.k ~= "Function" then
					fail("a class member must be a function")
				end
				members[i] = { name = name, slot = if slot == 0 then nil else slot, func = func }
			end
			return members
		elseif fieldType == "vars" then
			local vars = {}
			for i = 1, uint() do
				vars[i] = var()
			end
			return vars
		elseif fieldType == "uint" then
			local value = uint()
			if value == 0 then
				fail("bad index")
			end
			return value
		elseif fieldType == "line" then
			local value = uint()
			return if value == 0 then nil else value
		elseif fieldType == "bool" then
			return uint() == 1
		elseif fieldType == "string" then
			local s = str()
			if s == nil then
				fail("missing string")
			end
			return s
		elseif fieldType == "string?" then
			return str()
		elseif fieldType == "strings" then
			local list = {}
			for i = 1, uint() do
				local s = str()
				if s == nil then
					fail("missing string")
				end
				list[i] = s
			end
			return list
		elseif fieldType == "const" then
			return const()
		elseif fieldType == "upvals" then
			local upvals = {}
			for i = 1, uint() do
				local value = uint()
				local desc = { index = value // 2, fromParentLocal = value % 2 == 1 }
				if desc.index == 0 or (desc.fromParentLocal and desc.index <= FIRST_SLOT_OFFSET) then
					fail("bad upvalue")
				end
				upvals[i] = desc
			end
			return upvals
		elseif fieldType == "items" then
			local items = {}
			for i = 1, uint() do
				local key = nil
				if uint() == 1 then
					key = readNode(true)
				end
				items[i] = { key = key, value = readNode(true) }
			end
			return items
		end
		fail("unknown field type " .. fieldType)
	end

	local inLoop = false
	readNode = function(required)
		local number = uint()
		if number == 0 then
			if required then
				fail("missing node")
			end
			return nil
		end
		local info = number <= kindCount and KIND_INFO[number]
		if not info then
			fail("unknown node kind " .. number)
		end
		local node = { k = info.kind }
		local kind = info.kind
		if kind == "Captured" then
			node.k, node.direct = "Upvalue", true
		end
		if (kind == "Break" or kind == "Continue") and not inLoop then
			fail(string.lower(kind) .. " outside a loop")
		end
		-- A loop's body may hold break and continue; a function's body only
		-- inside a loop of its own.
		local outerInLoop = inLoop
		if LOOP_KINDS[kind] then
			inLoop = true
		elseif kind == "Function" then
			inLoop = false
		end
		for _, field in info.fields do
			node[field.name] = readField(field.type)
		end
		inLoop = outerInLoop
		local known = OPERATORS[node.k]
		if known and not known[node.op] then
			fail("unknown operator " .. tostring(node.op))
		end
		if kind == "Class" then
			if (node.var == nil) == (node.target == nil) then
				fail("a class needs one name")
			elseif node.target and not ASSIGNABLE_KINDS[node.target.k] then
				fail("bad class target")
			end
		end
		return node
	end

	local proto = readNode(true)
	if proto.k ~= "Function" then
		fail("the main node must be a function")
	end
	proto.usesClasses = flags == 1 or nil
	if pos ~= size + 1 then
		fail("extra data after the end")
	end
	return proto
end

local function isBytecode(value)
	return type(value) == "string" and sub(value, 1, #BYTECODE_SIGNATURE) == BYTECODE_SIGNATURE
end

--#end
--------------------------------------------------------------------------------
-- 6. Public API
--------------------------------------------------------------------------------

-- The name error messages use for a chunk, built the way Luau builds it:
-- "=name" and "@name" give `name`, anything else gives `[string "name"]`
-- (first line only, shortened if long). Scripts that read their own error
-- messages rely on this shape.
local function chunkId(name: string): string
	local first = string.sub(name, 1, 1)
	if first == "=" or first == "@" then
		return string.sub(name, 2)
	end
	local line = string.match(name, "^[^\r\n]*")
	if #line > 241 then
		line = string.sub(line, 1, 241)
	end
	return '[string "' .. line .. (if #line < #name then '..."]' else '"]')
end

-- The options each public function takes, and their kinds (see readOptions).
local OPTIONS = {
	compile = { chunkName = "name", maxSourceLength = "length" },
	load = { limiter = "limiter" },
	loadstring = { chunkName = "name", limiter = "limiter", maxSourceLength = "length" },
	--#if FULL
	fromBytecode = { maxBytecodeLength = "length" },
	--#end
}
--#if FULL
OPTIONS.load.maxBytecodeLength = "length"
OPTIONS.loadstring.maxBytecodeLength = "length"
--#end

-- Parses `source` into a proto, or returns nil and a message.
local function compileSource(source, chunkName, maxLength)
	local chunk = chunkId(chunkName or source)
	if maxLength and #source > maxLength then
		return nil, format("%s: source is longer than the limit of %d bytes", chunk, maxLength)
	end
	local ok, result = pcall(parse, source, chunk, true)
	if ok then
		return result
	end
	return nil, tostring(result)
end

--[[
	Lumen.compile(source, chunkName?) -> proto | nil, errorMessage
	Lumen.compile(source, chunkName?, options?)

	Parses `source` and returns a reusable "proto". Nothing runs yet.
	On a syntax error it returns nil and a message such as
	`[string "MyScript"]:3: Expected 'end' (to close 'then' at line 1), got <eof>`.
	`chunkName` works as it does for loadstring: it defaults to the source,
	and "=MyScript" gives the bare name, `MyScript:3: ...`.

	`options` (which may also take chunkName's place) is a table of:
	  chunkName        as above
	  maxSourceLength  refuse source longer than this many bytes
]]
function Lumen.compile(source: string, chunkName: (string | { [string]: any })?, options: { [string]: any }?)
	if type(source) ~= "string" then
		return nil, "source must be a string, got " .. type(source)
	end
	local name, opts, _, err = readOptions(chunkName, options, OPTIONS.compile)
	if err then
		return nil, err
	end
	return compileSource(source, name, opts and opts.maxSourceLength)
end

--#if FULL
--[[
	Lumen.toBytecode(sourceOrProto, chunkName?) -> bytecode | nil, errorMessage

	Compiles source (or takes a proto from Lumen.compile) and returns it
	as a bytecode string that you can store or send, for example from the
	server to a client.
]]
function Lumen.toBytecode(sourceOrProto, chunkName: string?)
	local proto, err = sourceOrProto, nil
	if type(sourceOrProto) == "string" then
		proto, err = Lumen.compile(sourceOrProto, chunkName)
		if not proto then
			return nil, err
		end
	end
	local ok, result = pcall(encode, proto)
	if ok then
		return result
	end
	return nil, tostring(result)
end

-- Reads Lumen bytecode into a proto, or returns nil and a message.
local function readLumenBytecode(bytecode, maxLength)
	if not isBytecode(bytecode) then
		return nil, "invalid bytecode: missing signature"
	elseif maxLength and #bytecode > maxLength then
		return nil, format("bytecode is longer than the limit of %d bytes", maxLength)
	end
	local ok, result = pcall(decode, bytecode)
	if ok then
		return result
	end
	return nil, tostring(result)
end

--[[
	Lumen.fromBytecode(bytecode, options?) -> proto | nil, errorMessage

	Reads a bytecode string back into a proto. Damaged or hand-made bytecode
	is rejected with a message instead of crashing later. `options` may hold
	maxBytecodeLength: refuse bytecode longer than this many bytes.
]]
function Lumen.fromBytecode(bytecode: string, options: { [string]: any }?)
	local _, opts, _, err = readOptions(nil, options, OPTIONS.fromBytecode)
	if err then
		return nil, err
	end
	return readLumenBytecode(bytecode, opts and opts.maxBytecodeLength)
end

--#end
-- Builds a proto's closures: the script's main function, or nil and a message.
local function loadProto(proto, env, limitState)
	-- Building the closures can still fail on a hand-made proto, or on code
	-- nested deeply enough to run out of stack: report it, as for a parse error.
	local ok, result = pcall(function()
		local compileFunction = newCompiler(proto.source or "Lumen", proto.usesClasses, limitState)
		local make = compileFunction(proto)
		-- The main chunk inherits `env` from this root "parent frame".
		return make({ { adoptEnvironment(env or newDefaultEnvironment()) } })
	end)
	if ok then
		return result
	end
	-- Not "Lumen:123: unknown operator": the position is this module's.
	local message = tostring(result)
	local prefix = MODULE_SOURCE .. ":"
	if sub(message, 1, #prefix) == prefix then
		message = gsub(sub(message, #prefix + 1), "^%d+: ", "")
	end
	return nil, message
end

--[[
	Lumen.load(protoOrBytecode, env?, options?) -> function | nil, errorMessage

	Turns a proto or a bytecode string into a function you can call.
	Global reads and writes inside the script go to `env`. `options` is a
	table of:
	  limiter            from Lumen.newLimiter: stops the script when it runs
	                     too long or uses too much memory, or when the host
	                     cancels it
	  maxBytecodeLength  refuse bytecode longer than this many bytes
]]
function Lumen.load(protoOrBytecode, env: { [any]: any }?, options: { [string]: any }?)
	local _, opts, limitState, err = readOptions(nil, options, OPTIONS.load)
	if err then
		return nil, err
	end
	--#if FULL
	local proto = protoOrBytecode
	if type(protoOrBytecode) == "string" then
		proto, err = readLumenBytecode(protoOrBytecode, opts and opts.maxBytecodeLength)
		if not proto then
			return nil, err
		end
	end
	--#end
	return loadProto(proto, env, limitState)
end

--[[
	Lumen(sourceOrBytecode, env?, chunkName?, options?) -> function | nil, errorMessage

	Compiles and loads in one step, like the built-in loadstring. Bytecode
	strings from Lumen.toBytecode are recognised and loaded directly.
	`options` (which may also take chunkName's place) is a table of
	chunkName, limiter, maxSourceLength and maxBytecodeLength, as for
	Lumen.compile and Lumen.load.
]]
function Lumen.loadstring(source: string, env: { [any]: any }?, chunkName: (string | { [string]: any })?, options: { [string]: any }?)
	local name, opts, limitState, err = readOptions(chunkName, options, OPTIONS.loadstring)
	if err then
		return nil, err
	end
	local proto
	--#if FULL
	if isBytecode(source) then
		proto, err = readLumenBytecode(source, opts and opts.maxBytecodeLength)
		if not proto then
			return nil, err
		end
		return loadProto(proto, env, limitState)
	end
	--#end
	if type(source) ~= "string" then
		return nil, "source must be a string, got " .. type(source)
	end
	proto, err = compileSource(source, name, opts and opts.maxSourceLength)
	if not proto then
		return nil, err
	end
	return loadProto(proto, env, limitState)
end

--[[
	Lumen.newLimiter(options?) -> limiter

	A limiter stops a script loaded with it (`Lumen(source, env, chunkName,
	{ limiter = limiter })`) when it runs too many steps or too long, or
	uses too much memory, or when the host calls limiter:cancel(). options:
	  steps       checks allowed: one per script function call and one per
	              loop turn
	  timeout     seconds, from the script's first check
	  memoryKB    how far the Luau heap may grow while it runs (approximate)
	  checkEvery  checks between looks at the clock, heap and onCheck (256)
	  onCheck     function(limiter): return a value to stop with it
	Methods: limiter:cancel(reason?) (for good), limiter:reset(),
	limiter:status() (nil, "steps", "timeout", "memory", "check" or
	"cancelled") and limiter:stepsUsed().

	Checks run at the start of every script function and at every turn of
	every loop, so a stop lands there. A script cannot catch it for good:
	every later check stops it again, and a script function that returns
	normally to the host after catching it raises it there. Nothing can stop
	a single built-in call (a long string.rep or pattern match) until it
	returns.
]]
Lumen.newLimiter = newLimiter

--[[
	Lumen.getfenv(fn) -> environment
	Lumen.setfenv(fn, env) -> fn

	Read or replace the environment of a function from a loaded script (the
	function Lumen returns, or one the script created). Functions it creates
	afterwards inherit the new environment.
]]
function Lumen.getfenv(fn)
	if not isScriptFunction(fn) then
		error("bad argument #1 to 'getfenv' (function from a Lumen script expected)", 2)
	end
	return fn(ENV_SENTINEL)
end

function Lumen.setfenv(fn, env)
	if not isScriptFunction(fn) then
		error("bad argument #1 to 'setfenv' (function from a Lumen script expected)", 2)
	elseif type(env) ~= "table" then
		error("bad argument #2 to 'setfenv' (table expected, got " .. type(env) .. ")", 2)
	end
	fn(ENV_SENTINEL, env)
	return fn
end

--[[
	Lumen.run(sourceOrBytecode, env?, ...) -> results of the script

	Compiles, loads and runs. Throws if the source has a syntax error.
]]
function Lumen.run(source: string, env: { [any]: any }?, ...)
	local fn, err = Lumen.loadstring(source, env)
	if not fn then
		error(err, 2)
	end
	return fn(...)
end

-- Frozen, so that code given the module cannot replace its functions for
-- everyone else.
return table.freeze(setmetatable(Lumen, {
	__call = function(_, source, env, chunkName, options)
		return Lumen.loadstring(source, env, chunkName, options)
	end,
}))
