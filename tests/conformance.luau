-- Conformance test: runs each snippet with native Luau and with each Lumen
-- build, and checks that the results match:
--   Lumen      from source
--   Lumen      from bytecode (Lumen.toBytecode, then loaded back)
--   LumenLite  from source
--
-- Run from the repository root with Lune (https://github.com/lune-org/lune):
--   lune run tests/conformance

local luau = require("@lune/luau")
local process = require("@lune/process")
local Lumen = require("../Lumen")
local LumenLite = require("../LumenLite")

local CASES = {
	[===[local a, b = 7, 3 return a + b, a - b, a * b, a / b, a % b, a ^ b, a .. b, a == b, a ~= b, a < b, a <= b, a > b, a >= b]===],
	[===[local a = 7 return a + 3, a - 3, a * 3, a / 3, a % 3, a ^ 2, a .. "x", a == 7, a ~= 7, a < 8, a <= 7, a > 7, a >= 8]===],
	[===[local t = {5} local b = 2 return t[1] + b, t[1] - b, t[1] * b, t[1] .. b, t[1] < b, t[1] >= b]===],
	[===[local a = 9 local t = {2} return a + t[1], a % t[1], a .. t[1], a < t[1], a == t[1]]===],
	[===[local s = 0 for i = 1, 100 do s = s + i % 7 * 2 end return s]===],
	[===[local t = {10, 20, 30} local i = 2 local k = "x" t.x = 5 return t[i], t[k], t.x, t[i + 1]]===],
	[===[local t = {} local i = 3 t[i] = "a" t.y = "b" t[i + 1] = "c" return t[3], t.y, t[4]]===],
	[===[local M = {v = 4} local function get() return M.v, M["v"] end return get()]===],
	[===[local M = {v = 4} local f = function() return M.v end M.v = 9 return f()]===],
	[===[local fs = {} for i = 1, 3 do local c = {n = i} fs[i] = function() return c.n end end return fs[1](), fs[2](), fs[3]()]===],
	[===[local function add(a, b, c) return (a or 0) + (b or 0) + (c or 0) end return add(), add(1), add(1, 2), add(1, 2, 3)]===],
	[===[local f = function(...) return select("#", ...), ... end return f(1, nil, 3, nil)]===],
	[===[return tostring(nil), tostring(1), type({}), math.max(1, 5, 3, 9)]===],
	[===[local o = {n = 0} function o:inc(a, b, c) self.n = self.n + (a or 1) + (b or 0) + (c or 0) return self end o:inc() o:inc(2) o:inc(1, 1) o:inc(1, 1, 1) return o.n]===],
	[===[local s = "hello" return s:upper(), s:sub(2, 3), s:rep(2, "-"), ("x"):rep(3)]===],
	[===[local t = {x = 1, y = nil, z = 3} local n = 0 for k in pairs(t) do n = n + 1 end return t.x, t.y, t.z, n]===],
	[===[local t = {x = 1, x = 2} return t.x]===],
	[===[local k = "dyn" local t = {1, 2, a = "A", [k] = "D", [10] = "ten", 3} return #t, t.a, t.dyn, t[10], t[3]]===],
	[===[local function three() return 1, 2, 3 end local t = {0, three()} local u = {three(), 0} local v = {(three())} return #t, #u, #v]===],
	[===[local a, b, c = (function() return 1, 2 end)() return a, b, c]===],
	[===[local a, b = 1, 2 a, b = b, a return a, b]===],
	[===[local t = {1, 2} local i = 1 i, t[i] = i + 1, 20 return i, t[1], t[2]]===],
	[===[local x = 5 x += 2 x -= 1 x *= 3 x /= 2 x %= 5 x ^= 2 local s = "a" s ..= "b" local t = {n = 1} t.n += 4 return x, s, t.n]===],
	[===[local out = {} for i = 1, 10 do if i % 2 == 0 then continue end if i > 7 then break end out[#out + 1] = i end return table.concat(out, ",")]===],
	[===[local i, out = 0, {} repeat local j = i * 2 i = i + 1 out[#out + 1] = j until j >= 6 return table.concat(out, ",")]===],
	[===[local i, s = 0, 0 while true do i = i + 1 if i > 5 then break end s = s + i end return s]===],
	[===[local out = {} for i = 10, 1, -3 do out[#out + 1] = i end for i = 0, 1, 0.25 do out[#out + 1] = i end return table.concat(out, ",")]===],
	[===[local x = 3 return if x > 2 then "big" elseif x > 1 then "mid" else "small", if x < 0 then 1 else 2]===],
	[===[local name, n = "Bob", {1, 2} return `Hi {name}, {#n} items, {1 + 2}!`, `plain`]===],
	[===[local t = setmetatable({}, {__index = function(_, k) return k .. "!" end}) return t.foo, t[1]]===],
	[===[local V = {} V.__index = V V.__add = function(a, b) return setmetatable({x = a.x + b.x}, V) end V.__eq = function(a, b) return a.x == b.x end V.__lt = function(a, b) return a.x < b.x end V.__le = function(a, b) return a.x <= b.x end V.__concat = function(a, b) return "V" .. tostring(type(b) == "table" and b.x or b) end
	local function new(x) return setmetatable({x = x}, V) end local a, b = new(1), new(2) return (a + b).x, a == new(1), a < b, a <= b, a .. 5, a .. b]===],
	[===[local log = {} local t = setmetatable({}, {__newindex = function(t, k, v) log[#log + 1] = k rawset(t, k, v * 2) end}) t.a = 1 local i = "b" t[i] = 2 return t.a, t.b, table.concat(log)]===],
	[===[local c = setmetatable({}, {__call = function(self, a, b) return a + b end}) return c(2, 3)]===],
	[===[local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end return fib(15)]===],
	[===[local ok, e = pcall(error, {code = 7}) return ok, type(e), e.code]===],
	[===[local ok, e = pcall(function() return nil + 1 end) return ok, (string.find(e, "attempt to perform arithmetic") ~= nil)]===],
	[===[local function outer() local x = 0 local function mid() local function inner() x = x + 1 return x end return inner end return mid() end local f = outer() f() return f()]===],
	[===[local t = {} for k, v in {a = 1} do t[#t + 1] = k .. v end for i, v in ipairs({4, 5}) do t[#t + 1] = i * v end return table.concat(t, ",")]===],
	[===[local it = setmetatable({}, {__iter = function(self) local i = 0 return function() i = i + 1 if i <= 3 then return i, i * i end end end}) local s = 0 for a, b in it do s = s + a + b end return s]===],
	[===[local fs = {} for k, v in pairs({1, 2, 3}) do fs[k] = function() return v end end return fs[1]() + fs[2]() + fs[3]()]===],
	[===[local a, b, c, d = 1 return a, b, c, d]===],
	[===[local x = -2 ^ 2 local y = not nil == true local z = #"abc" + -x return x, y, z, 2 .. 3 .. 4, 1 + 2 * 3 - 4 / 2]===],
	[===[local t = {n = {m = {k = 5}}} local p = "m" return t.n[p].k, t["n"].m["k"]]===],
	[===[return 0xFF, 0b101, 1_000, 1e2, .5, "\x41\u{48}\65\z
	    B", [==[a]]b]==]]===],
	[===[local x: number = 5 type T = {a: number} local function f<T>(v: T): T return v end return f(x) :: number]===],
	[===[local t = {} t[1], t[2], t[3] = (function() return "a", "b", "c" end)() return t[1], t[2], t[3]]===],
	[===[local s = "" for w in string.gmatch("a,b,c", "%a") do s = s .. w end return s]===],
	[===[local function v(...) local a, b = ... return a, b, ... end return v(1, 2, 3)]===],
	[===[local t = {} local key = nil local ok = pcall(function() t[key] = 1 end) return ok]===],
	[===[local n = 0 local t = {f = function(self, x) n = n + x end} local o = t o:f(1) o.f(o, 2) t:f(3) return n]===],
	[===[do local a = 1 end local a = 2 do local a = a + 1 return a end]===],
	[===[local function f() return end local function g() end return select("#", f()), select("#", g()), f() == nil]===],
	[===[local t = {math.floor(3.7), string.len("ab"), select(2, "a", "b", "c")} return #t, t[1], t[2], t[3], t[4]]===],
	[===[local x = 1 local function set() x = x + 10 end set() local y = x + 1 return x, y]===],
	[===[local up = {1, 2, 3} local function sum() local s = 0 for i = 1, #up do s = s + up[i] end return s end return sum()]===],
}

local function env()
	return setmetatable({}, { __index = getfenv() })
end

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
		return "{" .. table.concat(out, ",") .. "}"
	elseif type(value) == "number" then
		return string.format("%.14g", value)
	elseif type(value) == "string" then
		-- Error messages name different chunks; compare only the text after "chunk:line: ".
		return (value:gsub("^[^\n]-:%d+: ", "<location>: "))
	elseif type(value) == "function" then
		return "function"
	end
	return tostring(value)
end

local function run(fn)
	local results = table.pack(pcall(fn))
	local out = {}
	for i = 1, results.n do
		out[i] = serialize(results[i])
	end
	return table.concat(out, " | ")
end

local builds = {
	{ name = "Lumen", mode = "source", load = function(src) return Lumen(src, env(), "Case") end },
	{ name = "Lumen", mode = "bytecode", load = function(src) return Lumen(assert(Lumen.toBytecode(src, "Case")), env()) end },
	{ name = "LumenLite", mode = "source", load = function(src) return LumenLite(src, env(), "Case") end },
}

local anyFailed = false
for _, build in builds do
	build.passed, build.failed = 0, {}
end
for index, src in CASES do
	local expected = run(luau.load(luau.compile(src)))
	for _, build in builds do
		local fn, err = build.load(src)
		local got = if fn then run(fn) else "compile error: " .. tostring(err)
		if got == expected then
			build.passed += 1
		else
			anyFailed = true
			table.insert(build.failed, index)
			print(("FAIL case %d (%s, %s)\n  expected: %s\n  got:      %s"):format(index, build.name, build.mode, expected, got))
		end
	end
end

print(("%-10s %-9s %s"):format("build", "from", "result"))
for _, build in builds do
	local failedList = if #build.failed > 0 then "  failed: " .. table.concat(build.failed, ", ") else ""
	print(("%-10s %-9s %d/%d passed%s"):format(build.name, build.mode, build.passed, #CASES, failedList))
end
if anyFailed then
	process.exit(1)
end
