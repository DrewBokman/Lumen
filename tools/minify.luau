-- Writes Lumen.min.luau and LumenLite.min.luau: the same code with comments,
-- indentation and optional spaces removed. Names and line breaks are kept,
-- so the files stay readable enough to debug and errors still point at
-- sensible lines.
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tools/minify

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

for _, name in { "Lumen", "LumenLite" } do
	local source = fs.readFile(name .. ".luau")
	local result = minify(source, name)
	fs.writeFile(name .. ".min.luau", result)
	print(("%-10s %7d -> %7d bytes (%d%%)"):format(name, #source, #result, math.floor(#result / #source * 100 + 0.5)))
end
