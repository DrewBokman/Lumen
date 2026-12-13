-- Makes every generated file from Lumen.luau, the only file to edit by hand:
--   LumenLite.luau      Lumen.luau without the bytecode encoder and decoder
--   Lumen.min.luau      both, minified: comments, indentation and optional
--   LumenLite.min.luau  spaces removed. Names and line breaks are kept, so
--                       errors still point at sensible lines.
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tools/build
--
-- In Lumen.luau, lines between `--#if FULL` and `--#end` are left out of
-- LumenLite.luau, and LITE_TEXT below rewrites the documentation that
-- mentions bytecode. Each of those must match exactly, or the build stops,
-- so the two files cannot drift apart silently.

local fs = require("@lune/fs")

local HEADER = "-- %s (minified). Readable source, documentation and license (MIT): https://github.com/DrewBokman/Lumen\n"

-- Splits Luau source into tokens. Each token is { text, kind, newlineBefore },
-- where kind is "word" (names, keywords, numbers), "string", "symbol" or
-- "directive" (a `--!` line). Comments and whitespace are dropped.
local function tokenize(source: string)
	local tokens = {}
	local pos, length = 1, #source
	local newline = false

	local function push(text, kind)
		tokens[#tokens + 1] = { text = text, kind = kind, newlineBefore = newline }
		newline = false
	end

	-- Returns the position after a long bracket ([[ ]], [==[ ]==]) that
	-- starts at `start`, or nil if there is none there.
	local function longBracketEnd(start)
		local equals = string.match(source, "^%[(=*)%[", start)
		if not equals then
			return nil
		end
		local _, closeEnd = string.find(source, "]" .. equals .. "]", start, true)
		assert(closeEnd, "unfinished long bracket")
		return closeEnd + 1
	end

	-- Returns the position after the quoted string that starts at `start`.
	local function quotedEnd(start)
		local quote = string.sub(source, start, start)
		local i = start + 1
		local depth = 0 -- inside `{ }` of an interpolated string
		while true do
			local c = string.sub(source, i, i)
			assert(c ~= "", "unfinished string")
			if c == "\\" then
				i += 2
			elseif quote == "`" and c == "{" then
				depth += 1
				i += 1
			elseif quote == "`" and c == "}" and depth > 0 then
				depth -= 1
				i += 1
			elseif c == quote and depth == 0 then
				return i + 1
			else
				i += 1
			end
		end
	end

	while pos <= length do
		local c = string.sub(source, pos, pos)
		if c == "\n" then
			newline = true
			pos += 1
		elseif string.find(c, "%s") then
			pos += 1
		elseif string.sub(source, pos, pos + 1) == "--" then
			local longEnd = longBracketEnd(pos + 2)
			if longEnd then
				if string.find(string.sub(source, pos, longEnd - 1), "\n", 1, true) then
					newline = true
				end
				pos = longEnd
			else
				local lineEnd = string.find(source, "\n", pos, true) or length + 1
				if string.sub(source, pos, pos + 2) == "--!" then
					newline = #tokens > 0
					push(string.sub(source, pos, lineEnd - 1), "directive")
					newline = true
				end
				pos = lineEnd
			end
		elseif c == '"' or c == "'" or c == "`" then
			local finish = quotedEnd(pos)
			push(string.sub(source, pos, finish - 1), "string")
			pos = finish
		elseif c == "[" and longBracketEnd(pos) then
			local finish = longBracketEnd(pos)
			push(string.sub(source, pos, finish - 1), "string")
			pos = finish
		elseif string.find(c, "[%a_]") then
			local finish = select(2, string.find(source, "^[%w_]+", pos))
			push(string.sub(source, pos, finish), "word")
			pos = finish + 1
		elseif string.find(c, "%d") or (c == "." and string.find(source, "^%.%d", pos)) then
			-- A number: digits, letters, dots and underscores, plus a sign
			-- straight after an exponent.
			local i = pos
			while true do
				local d = string.sub(source, i, i)
				if string.find(d, "[%w_.]") then
					i += 1
				elseif (d == "+" or d == "-") and string.find(string.sub(source, i - 1, i - 1), "[eE]") and not string.find(source, "^0[xX]", pos) then
					i += 1
				else
					break
				end
			end
			push(string.sub(source, pos, i - 1), "word")
			pos = i
		else
			-- Longest symbol first.
			local symbol = nil
			for _, candidate in { "...", "..=", "//=", "==", "~=", "<=", ">=", "..", "//", "+=", "-=", "*=", "/=", "%=", "^=", "->", "::" } do
				if string.sub(source, pos, pos + #candidate - 1) == candidate then
					symbol = candidate
					break
				end
			end
			symbol = symbol or c
			push(symbol, "symbol")
			pos += #symbol
		end
	end
	return tokens
end

-- True if `a` directly followed by `b` would read as something else.
local function needsSpace(a, b)
	if a.kind == "directive" or b.kind == "directive" then
		return true
	end
	local last, first = string.sub(a.text, -1), string.sub(b.text, 1, 1)
	local lastIsWord = a.kind == "word" or (a.kind == "string" and false)
	local firstIsWord = b.kind == "word"
	if lastIsWord and firstIsWord then
		return true -- local x, 1 or, ...
	elseif a.kind == "word" and first == "." then
		return string.find(a.text, "^[%d.]") ~= nil -- 1 .. x
	elseif last == "." and b.kind == "word" then
		return string.find(b.text, "^[%d.]") ~= nil -- x .. 1
	elseif a.kind == "symbol" and b.kind == "symbol" then
		return true -- never glue two symbols: - -x, [ [[s]], > =
	elseif a.kind == "symbol" and b.kind == "string" then
		return last == "[" and first == "[" -- t[ [[key]] ]
	end
	return false
end

-- Symbols that never combine with a neighbouring symbol, so no space is
-- needed around them.
local SAFE_BEFORE = { ["("] = true, [")"] = true, ["{"] = true, ["}"] = true, ["]"] = true, [","] = true, [";"] = true }
local SAFE_AFTER = { ["("] = true, [")"] = true, ["{"] = true, ["}"] = true, ["]"] = true, [","] = true, [";"] = true }

local function minify(source: string, title: string)
	local tokens = tokenize(source)
	local out = {}
	local n = 0
	local previous = nil
	local headerDone = false
	for _, token in tokens do
		if previous then
			if token.newlineBefore then
				n += 1
				out[n] = "\n"
			elseif needsSpace(previous, token) and not (previous.kind == "symbol" and token.kind == "symbol" and (SAFE_AFTER[previous.text] or SAFE_BEFORE[token.text])) then
				n += 1
				out[n] = " "
			end
		end
		n += 1
		out[n] = token.text
		-- The title goes after the leading `--!` directives, which must stay first.
		if not headerDone and token.kind ~= "directive" then
			headerDone = true
			out[n] = string.format(HEADER, title) .. token.text
		end
		previous = token
	end
	out[n + 1] = "\n"
	local result = table.concat(out)

	-- Check: the minified text must split into exactly the same tokens.
	local again = tokenize(result)
	assert(#again == #tokens, "minified file has a different number of tokens")
	for i, token in tokens do
		assert(again[i].text == token.text, `token {i} changed: {token.text} -> {again[i].text}`)
	end
	return result
end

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
		"\tLumen.load(protoOrBytecode, env?) -> function | nil, errorMessage\n\n\tTurns a proto or a bytecode string into a function you can call.\n",
		"\tLumen.load(proto, env?) -> function\n\n\tTurns a proto from Lumen.compile into a function you can call.\n",
	},
	{ "function Lumen.load(protoOrBytecode, env", "function Lumen.load(proto, env" },
	{
		"\tLumen(sourceOrBytecode, env?, chunkName?) -> function | nil, errorMessage\n\n"
			.. "\tCompiles and loads in one step, like the built-in loadstring. Bytecode\n"
			.. "\tstrings from Lumen.toBytecode are recognised and loaded directly.\n",
		"\tLumen(source, env?, chunkName?) -> function | nil, errorMessage\n\n"
			.. "\tCompiles and loads in one step, like the built-in loadstring.\n",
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

local full = fs.readFile("Lumen.luau")
local lite = makeLite(full)
fs.writeFile("LumenLite.luau", lite)
print(("%-10s %7d lines (%d fewer than Lumen.luau)"):format("LumenLite", select(2, string.gsub(lite, "\n", "")), select(2, string.gsub(full, "\n", "")) - select(2, string.gsub(lite, "\n", ""))))

for _, file in { { "Lumen", full }, { "LumenLite", lite } } do
	local name, source = file[1], file[2]
	local result = minify(source, name)
	fs.writeFile(name .. ".min.luau", result)
	print(("%-10s %7d -> %7d bytes minified (%d%%)"):format(name, #source, #result, math.floor(#result / #source * 100 + 0.5)))
end
