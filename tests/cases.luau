-- Test snippets shared by tests/conformance.luau and tests/benchmark.luau.
-- Each one is run with native Luau and with a loader, and the results compared.

return {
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
	-- calls fused into operators, and blocks ending in `return <expression>`
	[===[local function two() return 1, 2 end return 10 + two(), two() .. "x", select("#", two()), (two())]===],
	[===[local function f(...) return select("#", ...) end return 1 + f(1, nil), f(nil, nil) * 2, 5 - f(1, 2, 3)]===],
	[===[local function fact(n) if n <= 1 then return 1 end return n * fact(n - 1) end return fact(10)]===],
	[===[local function sum(n, acc) if n == 0 then return acc end return sum(n - 1, acc + n) end return sum(100, 0)]===],
	[===[local function pair() local a = 1 return a, a + 1 end local x, y = pair() return x, y]===],
	[===[local function three() local t = {} return table.unpack({1, 2, 3}) end return three()]===],
	[===[local out = {} for i = 1, 3 do local function g() local v = i * 2 return v end out[i] = g() end return out[1], out[2], out[3]]===],
	[===[local function f(x) if x then return "a" end local y = 2 return y + 1 end return f(true), f(false)]===],
	[===[local s = "" local function rev(str) if #str == 0 then return "" end return rev(str:sub(2)) .. str:sub(1, 1) end return rev("hello")]===],
	[===[local function pick(n, ...) if n > 0 then return ... else return select("#", ...), n end end return pick(1, "a", nil, "c"), pick(0, 1, 2)]===],
	[===[local function sign(x) if x < 0 then return "neg" else return x > 0 and "pos" or nil end end return sign(-2), sign(3), sign(0)]===],
	[===[local function fwd(...) return ... end local function wrap(...) local n = select("#", ...) return fwd(n, ...) end return wrap(nil, 2, nil)]===],
	[===[local function count(n) if n == 0 then return 0 else return 1 + count(n - 1) end end return count(5000)]===],
	[===[local function bad(x) if x then return x.y.z else return nil end end return pcall(bad, {})]===],
	-- decision trees: `if` trees that compare one local with constants
	[===[local function pick(op) if op <= 40 then if op <= 20 then if op <= 10 then return "a" else return "b" end elseif op < 30 then return "c" else return "d" end elseif op >= 60 then if op > 80 then return "e", op end return "f" elseif op == 50 then return "g" elseif op ~= 55 then return "h" end end local out = {} for _, v in {5, 10, 11, 20, 25, 30, 40, 41, 50, 55, 59, 60, 80, 81, 5, 81, 0/0, 12.5} do out[#out + 1] = tostring(pick(v)) end return table.concat(out, ","), select("#", pick(55)), select("#", pick(90))]===],
	[===[local function kind(v) if v == "a" then return 1 elseif v == "b" then return 2 elseif v == nil then return 3 elseif v == false then return 4 elseif v == 7 then return 5 else return 6 end end return kind("a"), kind("b"), kind(nil), kind(false), kind(7), kind("z"), kind("a"), kind({})]===],
	[===[local total = 0 for i = 1, 3000 do local v = i / 7 if v < 100 then if v < 50 then total = total + 1 else total = total + 2 end elseif v < 300 then total = total + 3 else total = total + 4 end end return total]===],
	[===[local log = {} local i = 0 while true do i = i + 1 if i <= 2 then if i == 1 then log[#log + 1] = "one" else continue end elseif i <= 4 then log[#log + 1] = "mid" elseif i > 5 then break end log[#log + 1] = i end return table.concat(log, " ")]===],
	[===[local function f(x) if x <= 1 then if x <= 0 then return "low" end else if x <= 5 then return "mid" end end return "rest" end return f(0), f(1), f(3), f(9), pcall(f, nil) == false, pcall(f, "s") == false]===],
	[===[local function state(s, n) local out = 0 while s do if s <= 2 then if s <= 1 then s, out = 2, out + n else s, out = 3, out * 2 end elseif s <= 3 then s = 4 else s = nil end end return out end return state(1, 5), state(2, 5), state(4, 5)]===],
	-- several values: assignments, locals, returns and long argument lists
	[===[local function five() return 1, 2, 3, 4, 5 end local a, b, c = five() local d, e, f, g, h, i, j = five() a, b = b, a local k, l, m k, l, m = five() local n, o = (five()) return a, b, c, d, e, f, g, h, i, j, k, l, m, n, o]===],
	[===[local function many() return 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14 end local a, b, c, d, e, f, g, h, i, j, k, l, m, n, o = many() local p, q, r, s, t, u, v, w p, q, r, s, t, u, v, w = many() return a + n, o, p + w]===],
	[===[local t = {} local a, b, c = 1, 2, 3 a, t.x, b = b, c, a g1, g2 = a, b local x, y, z = a, g1 + g2 return a, b, c, t.x, g1, g2, x, y, z]===],
	[===[local o = {} function o:sum(a, b, c, d, e, f, g, h, i, j, k, l, m) return self == o, a + b + c + d + e + f + g + h + i + j + k + l + m end function o:count(...) return select("#", ...), (select(2, ...)) end local a, b, c, d, e = 1, 2, 3, 4, 5 return o:sum(a, b, c, d, e, a, b, c, d, e, a, b, c), o:count(a, nil, "s", nil, b, nil), o:count(a, b, c, d, e), o:count(a, a + 1, nil, c, b * 2, e, nil)]===],
	[===[local function f(n, x) if n == 1 then return 1, x, x + 1 elseif n == 2 then do local y = x * 2 return y, nil end elseif n == 3 then return end local z = x return z, n, x, z, n, x, z, n end return select("#", f(1, 5)), select("#", f(2, 5)), select("#", f(3, 5)), select("#", f(4, 5)), f(1, 5), f(4, 5)]===],
	[===[local function f(x) do if x then return 1, 2 end end end local function g(x) if x then local t = {x} return t[1], #t else return "no" end end return select("#", f(true)), select("#", f(false)), g(4), g(false)]===],
	-- interpreters written in Luau: registers[code[pc]] and library functions held in upvalues
	[===[local band, bxor, rshift = bit32.band, bit32.bxor, bit32.rshift local A, B, C = {1, 2, 3, 1}, {2, 3, 1, 3}, {3, 1, 2, 2} local lib = {bit32.bor, math.max} local function run(a, b) local R, pc, acc = {a, b, 0}, 1, 0 while pc <= 4 do local x = A[pc] R[C[pc]] = bxor(R[A[pc]], band(R[B[pc]], 255)) R[x] = lib[1](R[x], pc) acc = acc + rshift(R[C[pc]], 1) + lib[2](R[x], acc, pc) pc = pc + 1 end return R[1], R[2], R[3], acc end return run(77, 1234)]===],
	[===[local function run(code, a) local stack, pc = {a}, 1 while true do local inst = code[pc] local op = inst[1] if op == 1 then stack[inst[2]] = stack[inst[3]] + inst[4] elseif op == 2 then stack[inst[2]] = stack[inst[3]] * stack[inst[4]] elseif op == 3 then if stack[inst[2]] < inst[3] then pc = inst[4] continue end elseif op == 4 then return stack[inst[2]], pc end pc = pc + 1 end end return run({{1, 2, 1, 1}, {2, 1, 1, 2}, {3, 1, 1000, 1}, {4, 1}}, 2)]===],
	-- found by running obfuscated scripts: escapes, evaluation order, argument lists, table order
	[===[return "\(\d\!\,\#\q", #"\q\/", "a\
b"]===],
	[===[local log = {} local function a() return 1 end local function b() return 2 end local o = { m = a } local r1 = o:m((function() o.m = b return 0 end)()) local ok1 = pcall(function() local t = nil; t:m((function() log[#log + 1] = "arg" end)()) end) local ok2 = pcall(function() local t = {}; t:missing((function() log[#log + 1] = "arg2" end)()) end) local n = 0 local q = { f = function(self, x, y) return x + y end } local r2 = q:f((function() n = n + 1 return n end)(), (function() n = n + 1 return n * 10 end)()) return r1, #log, log[1], log[2], ok1, ok2, r2]===],
	[===[local o = {} function o:f(...) return select("#", ...), ... end local x, y, z = 1, 2, 3 return o:f(x, y + 1, x, y, x * 2), o:f(x, y, z, x), o:f(x, y, z, nil, x), o:f(x, y, z, x, y, z, x, y, z, x, y, z + 1), (o:f(x, y, z, o:f(x, y)))]===],
	[===[local function keys(t) local r = {} for k in next, t do r[#r + 1] = tostring(k) end return table.concat(r, " ") end local k1, k2 = "dyn", 77 return keys({ a = 1, d = 2, h = 3, [60] = 4, [54] = 5, [33] = 6, zz = 7, q = 8, w = 9 }), keys({ alpha = 1, beta = 2, gamma = 3, delta = 4, epsilon = 5 }), keys({ 1, 2, 3, x = 1, y = 2, z = 3, [10] = 4, [0] = 5, [-1] = 6 }), keys({ [k1] = 1, [k2] = 2, s = 3, [k1 .. "2"] = 4, [true] = 5, [1.5] = 6 }), keys({ [1] = "a", [2] = "b", [4] = "d", n = 1, [3] = "c" }), keys({ a = nil, b = 2, c = nil, d = 4 })]===],
	[===[local big = {} for i = 1, 40 do big[i] = ("f%d = %d"):format(i * 7919 % 101, i) end local r = {} for k, v in pairs({ k01 = 1, k02 = 2, k03 = 3, k04 = 4, k05 = 5, k06 = 6, k07 = 7, k08 = 8, k09 = 9, k10 = 10, k11 = 11, k12 = 12, k13 = 13, k14 = 14, k15 = 15, k16 = 16, k17 = 17, k18 = 18, k19 = 19, k20 = 20, k21 = 21, k22 = 22, k23 = 23, k24 = 24, k25 = 25, k26 = 26, k27 = 27, k28 = 28, k29 = 29, k30 = 30, k31 = 31, k32 = 32, k33 = 33, [100] = 34, [200] = 35 }) do r[#r + 1] = v end return table.concat(r, ",")]===],
	-- error text, error levels, debug.info and debug.traceback describe the script
	[===[local function e(f) return (select(2, pcall(f))) end return e(function() for i = 1, "x" do end end), e(function() for i = {}, 2 do end end), e(function() for i = 1, 2, false do end end), e(function() for k in nil do end end)]===],
	[===[local function strip(s) return (tostring(s):gsub('%[string "[^"]*"%]', "C")) end local function lvl2() error("two", 2) end local function lvl3() local function inner() error("three", 3) end inner() end local a = strip(select(2, pcall(function()
lvl2() end))) local b = strip(select(2, pcall(function()

lvl3() end))) return a, b, select(2, pcall(lvl2)), select(2, pcall(error, "d1")), select(2, pcall(error)), select(2, pcall(error, 42)), strip(select(2, pcall(function() error(12) end))), strip(select(2, pcall(function() error("z", 0) end))), type(select(2, pcall(function() error({}) end)))]===],
	[===[local function strip(s) return (tostring(s):gsub('%[string "[^"]*"%]', "C")) end local function named(a, b) return debug.info(1, "n"), debug.info(1, "l"), debug.info(2, "l") end local t = { field = function() end } function t.dotted(a) end function t:method(a, ...) end local anon = function() end local r = { named() } return r[1], r[2], r[3], debug.info(named, "n"), debug.info(anon, "n"), debug.info(t.field, "n"), debug.info(t.dotted, "n"), debug.info(t.method, "n"), select(2, debug.info(t.method, "na")), select(3, debug.info(t.method, "na")), debug.info(named, "l"), strip(debug.info(named, "s")), debug.info(named, "f") == named, debug.info(1, "f") ~= nil, select("#", debug.info(99, "l")), debug.info(print, "s"), debug.info(print, "n"), debug.info(error, "s"), debug.info(getfenv, "sn"), debug.info(debug.traceback, "s"), pcall(debug.info, 1, "ll"), pcall(debug.info, -1, "l")]===],
	[===[local function strip(s) return (tostring(s):gsub('%[string "[^"]*"%]', "C")) end local function first(s, n) local out, i = {}, 0 for line in strip(s):gmatch("[^\n]*\n") do i = i + 1 if i > n then break end out[i] = line end return table.concat(out) end local function tb() return debug.traceback("m", 1) end local function tb2() return (tb()) end local sorted table.sort({ 2, 1 }, function(a, b) sorted = first(debug.traceback("sort"), 3) return a < b end) local co = coroutine.wrap(function() return strip(debug.traceback("co")) end) return first(tb2(), 4), first(select(2, pcall(function() return debug.traceback() end)), 2), sorted, co(), debug.traceback("x", 50), select(2, pcall(debug.traceback, {})), first(debug.traceback(5), 2), first(select(2, xpcall(function() local x = nil; x() end, debug.traceback)), 3), first(select(2, xpcall(function() error("boom") end, function(m) return debug.traceback(m, 2) end)), 3)]===],
	[===[local E = getfenv() local g = getfenv local box = { marker = "box", getfenv = g } local function f() return getfenv().marker end setfenv(f, box) return g() == E, f(), pcall(g, -1), select(2, pcall(g, 250)), g(1.5) == E, select(2, pcall(setfenv, f, 1))]===],
	[===[local strip = function(s) return (tostring(s):gsub("^[^:]*:%d+: ", "")) end return getfenv(error) == getfenv(print), getfenv(debug.info) == getfenv(print), strip(select(2, pcall(setfenv, error, {}))), strip(select(2, pcall(setfenv, debug.traceback, {}))), pcall(error, "still works")]===],
	[===[local function strip(s) return (tostring(s):gsub('%[string "[^"]*"%]', "C")) end local function f(x) if x then error("inner " .. tostring(x)) end return 1 end local a = strip(select(2, pcall(function() f(error("arg")) end))) local b = strip(select(2, pcall(f, 1))) local co = coroutine.wrap(function() return f(coroutine.yield()) end) co() local c = strip(select(2, pcall(f, 2))) local d = (strip(select(2, pcall(co, 3))):gsub("\n.*", "")) local e = strip(select(2, xpcall(f, debug.traceback, 4))) return a, b, c, d, (e:gsub("\n.*", ""))]===],
	-- debug.traceback / debug.info on another coroutine: suspended, running, dead, and ended by an error
	[===[local function strip(s) return (tostring(s):gsub('%[string "[^"]*"%]', "C")) end local out = {} local function add(...) for i = 1, select("#", ...) do out[#out + 1] = strip((select(i, ...))) end end
	local function inner(x) coroutine.yield(x) end local function outer() pcall(error, "caught") inner(1) end
	local co = coroutine.create(function() outer() end) coroutine.resume(co)
	add(debug.traceback(co), debug.traceback(co, "msg"), debug.traceback(co, "m", 2), debug.traceback(co, nil, 3))
	for l = 0, 5 do add(l, debug.info(co, l, "sln")) end
	add(debug.info(co, 1, "f") == inner, debug.info(co, 2, "f") == outer, debug.info(co, 0, "f") == coroutine.yield, debug.info(co, 3, "a"))
	add(pcall(debug.info, co, -1, "l")) add(pcall(debug.info, co, inner, "l")) add(pcall(debug.info, co, 1)) add(pcall(debug.traceback, co, {}))
	coroutine.resume(coroutine.create(function() add(debug.traceback(coroutine.running()), debug.traceback(coroutine.running(), "x", 1)) for l = 0, 2 do add(l, debug.info(coroutine.running(), l, "sln")) end end))
	local dead = coroutine.create(function() end) coroutine.resume(dead) add("dead", debug.traceback(dead), debug.info(dead, 0, "l"), "fresh", debug.traceback(coroutine.create(inner)), debug.info(coroutine.create(inner), 0, "l"))
	local w = coroutine.create(function() table.sort({2, 1}, function(a, b) coroutine.yield() return a < b end) end) coroutine.resume(w) add(debug.traceback(w)) for l = 0, 4 do add(l, debug.info(w, l, "sln")) end
	local e1 = coroutine.create(function() local x = nil; x() end) coroutine.resume(e1) add(debug.traceback(e1, "e1")) for l = 0, 2 do add(l, debug.info(e1, l, "sl")) end
	local function deep(n) if n == 0 then error("boom") end deep(n - 1) end local e2 = coroutine.create(function() deep(2) end) coroutine.resume(e2) add(debug.traceback(e2)) for l = 0, 5 do add(l, debug.info(e2, l, "sln")) end
	return table.concat(out, "|")]===],
	-- concatenation chains: short and long, numbers, __concat in the middle, errors and their lines
	[===[local strip = function(s) return (tostring(s):gsub('^%[string "[^"]*"%]:(%d+):', "line %1:")) end local a, n = "a", 1.5
	local M = setmetatable({}, { __concat = function(x, y) return "<" .. (type(x) == "table" and "M" or tostring(x)) .. "|" .. (type(y) == "table" and "M" or tostring(y)) .. ">" end })
	local order = {} local function v(x) order[#order + 1] = tostring(x) return x end
	return a .. n .. a, a .. 1 .. 2 .. a .. n, a .. a .. a .. a .. a .. a, a .. a .. a .. a .. a .. a .. a .. 0.1 .. -0 .. 2^53 .. a,
		v("x") .. v(1) .. v("y") .. v(2) .. v("z") .. v(3) .. v("w") .. v(4), table.concat(order, ","),
		a .. M .. "b" .. "c", "a" .. "b" .. M .. "c" .. "d" .. "e" .. "f" .. "g", M .. M .. a .. a .. a .. a .. a .. a .. M,
		a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. n .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a,
		a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. M .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a,
		strip(select(2, pcall(function() local b = true return a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a .. a ..
			b .. a .. a .. a .. a .. a .. a .. a .. a .. a end))),
		strip(select(2, pcall(function() local b = nil return a .. a ..
			b ..
			a end))), strip(select(2, pcall(function() local b = {} return a .. a .. a .. a .. a .. a .. a ..
			b .. a end))), strip(select(2, pcall(function() return a .. a .. a .. a .. a .. a .. a .. a .. setmetatable({}, { __concat = function() error("in mm") end }) .. a end)))]===],
	-- getfenv / setfenv
	[===[marker = "main" local function f() return marker end setfenv(f, { marker = "sandbox" }) return f(), marker]===],
	[===[local function maker() return function() return tag end end setfenv(maker, { tag = "made" }) tag = "outer" return maker()(), tag]===],
	[===[local function inner() return getfenv(2).who end local function outer() return inner() end setfenv(outer, { who = "outer", getfenv = getfenv }) who = "main" return outer()]===],
	[===[local function f() return getfenv(1) end local e = { getfenv = getfenv } setfenv(f, e) return f() == e, getfenv(f) == e]===],
	[===[local t = setmetatable({}, { __index = getfenv() }) setfenv(1, t) newGlobal = 42 return rawget(t, "newGlobal"), newGlobal]===],
	[===[local early = function() return v end setfenv(1, setmetatable({ v = "new" }, { __index = getfenv() })) local late = function() return v end v = nil return early(), late()]===],
	-- const declarations, explicit type instantiation, underscores in number literals
	[===[const a = 5 const b, c = a + 1, a * 2 const function f(x) return x + a end local g = function() return a + b end return a, b, c, f(1), g()]===],
	[===[const t = {1} t[1] = 2 t.x = 3 local const = 4 const += 1 local export = 7 export = export + 1 return t[1], t.x, const, export]===],
	[===[local function id<T>(x: T): T return x end local o = {m = function<T>(self, x: T) return x end} return id<<number>>(4), o:m<<string>>("s"), (id)<<boolean>>(true)]===],
	[===[return 1_000, 0x_ff, 0b1_0, 1e1_0, 1e_2, 1E+_1, 1.5_0, 1__2, 0xF_F_]===],
	[===[local i, out = 0, {} repeat i += 1 if i % 2 == 0 then continue end out[#out + 1] = i local done = i > 6 until i > 8 return table.concat(out, ",")]===],
	[===[local i = 0 repeat local x = i i += 1 if x == 1 then continue end until x >= 3 return i]===],
	[===[local fs = {} local n = 0 repeat n += 1 local v = n fs[n] = function() return v end if n < 3 then continue end until (function() v = v + 100 return n >= 3 end)() return fs[1](), fs[2](), fs[3]()]===],
	[===[local tries = 0 repeat tries += 1 local value = nil local function write(n) value = n end continue until (function() write(1) return value == 1 end)() or tries > 3 return tries]===],
	[===[local n, out = 0, {} repeat n += 1 local a = n do local b = n * 10 out[#out + 1] = function() return a + b end if n < 2 then continue end end local c = n until (function() a += 1000 return n >= 3 end)() return out[1](), out[2](), out[3]()]===],
	[===[local a = 1 local b = {} local c = "x" local d local function f() return a, b, c, d end return f()]===],
	[===[local k = 3 local x = 0 local function outer() local function inner() x += k return x, k end return inner end return outer()(), outer()()]===],
	[===[local c = 5 local fs = {} for i = 1, 2 do fs[i] = function() return c end end return fs[1](), fs[2]()]===],
	[===[local s = "ab" local t = {} function t:m() return s, self == t end local n = #s return t:m(), n, s .. s, (function() return s .. "!" end)()]===],
	-- a method call last in a local declaration may give every local a value
	[===[local t = {m = function(self) return 7, 8 end} local a, b = t:m() local s = "abc" local c, d = s:byte(1, 2) local function f() return b, d end return a, b, c, d, f(), b == nil, b .. ""]===],
	-- o:name() with no method `name`
	[===[local function msg(f, ...) local ok, e = pcall(f, ...) return ok, (string.gsub(tostring(e), "^.-:%d+: ", "")) end local t = {} local log = {} local function g() log[#log + 1] = 1 return 1 end return msg(function() return t:nope() end), msg(function() return ("s"):nope(g()) end), #log, msg(function() local u = {nope = 5} return u:nope() end), msg(function() t:nope(1, 2, 3, 4) end)]===],
	-- do blocks run inline: locals, captures, break, continue and returns in them
	[===[local fs, out = {}, {} for i = 1, 5 do do local v = i * 10 fs[#fs + 1] = function() v += 1 return v end if i == 2 then continue end if i == 4 then break end end out[#out + 1] = i end local function f(n) do if n > 0 then return "pos" end end do local y = n * 2 if y < 0 then return "neg" end end do return "zero" end end return table.concat(out, ","), fs[1](), fs[1](), fs[3](), f(1), f(-1), f(0)]===],
	-- constant comparisons
	[===[local n = 0 if 1 == 2 then n += 1 end if "a" < "b" then n += 10 end if 0 / 0 == 0 / 0 then n += 100 end if #"ab" == 2 then n += 1000 end if nil == false then n += 10000 end return n]===],
	-- a global the script assigns is read each time, not once when the script loads
	[===[local keep = rawlen local r = rawlen({1}) rawlen = function() return "X" end local x = rawlen({1}) rawlen = keep return r, x]===],
	-- __iter that gives nil
	[===[local t = setmetatable({}, {__iter = function() return nil end}) local ok, e = pcall(function() for x in t do end end) return ok, (string.gsub(tostring(e), "^.-:%d+: ", ""))]===],
	-- captured locals: read-only ones are captured by value, the rest share a box
	[===[local function fact(n) if n <= 1 then return 1 end return n * fact(n - 1) end local a = 1 local function f() return a end a = 2 local function g(p) local function h() return p end p = p + 1 return h() end return fact(6), f(), g(1)]===],
	[===[local K, S, N = 10, "s", nil local t = {v = 1} local function mk(p, q) return function() t.v += K return p, q, S .. t.v, N end end local x = mk(1) local i, fs = 0, {} while i < 3 do i += 1 local k = i fs[i] = function() return k end end return x(), fs[1](), fs[3](), i]===],
	[===[local co = coroutine.wrap(function(a) local b = coroutine.yield(function() return a end) return function() return a, b end end) local f1 = co(1) local f2 = co(2) local v = 1 do local v = 2 local function f() return v end v = f() + 1 end return f1(), f2(), (function() return v end)()]===],
	-- a number raised with a level becomes a string, even where the level has no position
	[===[local ok, e = pcall(function() error(42, 2) end) local ok2, e2 = pcall(error, 42) local ok3, e3 = pcall(function() error(42) end) local ok4, e4 = pcall(function() error(42, 0) end) return type(e), type(e2), type(e3), type(e4), e, e2, e4]===],
	-- tables of `name = value` items: constant values, duplicate keys, nil
	[===[local function f() return "F" end local t1 = {x = 1, y = "s", z = true, w = nil, v = f()} local t2 = {x = 1, x = nil} local t3 = {a = 1, a = f(), b = 2} local t4 = {k = -1, m = 1 / 0, n = #"abc", o = 1 == 1, p = "a" .. "b"} local t5 = {a = f(), a = 3} local n = 0 for _ in pairs(t1) do n += 1 end return t1.x, t1.y, t1.z, t1.w, t1.v, n, t2.x, next(t2), t3.a, t3.b, t4.k, t4.m, t4.n, t4.o, t4.p, t5.a]===],
	-- comparisons with a constant, as conditions and as values
	[===[local function c(x) local r = {} if x == nil then r[#r + 1] = "nil" end if x ~= true then r[#r + 1] = "~true" end if x == 2 then r[#r + 1] = "2" end if "s" == x then r[#r + 1] = "s" end if not (x ~= false) then r[#r + 1] = "false" end while x == 2 do x = 3 end r[#r + 1] = tostring(x == 3) r[#r + 1] = tostring(nil ~= x) r[#r + 1] = tostring(x == 0 / 0) return table.concat(r, ",") end return c(nil), c(true), c(false), c(2), c("s")]===],
	-- folded and/or, if-expressions and interpolated strings
	[===[local function f() error("not called") end local a = 1 and 2 local b = nil or "x" local c = false and f() local d = if 1 < 2 then "y" else f() local e = if false then f() elseif 2 >= 2 then "z" else f() local p = "%" local s = "a" local q = `{p}{s}%{1}{s}` local x = ... local m = `{s}-{x}-{p}` return a, b, c, d, e, q, m, `{s}{s}`, `{"%d"}`]===],
	-- operands in registers as Luau places them
	[===[local x = tonumber("5") local t = {a = 2, [1] = 3, m = function(self) return self end, n = 9} return 1 - x, 10 / x, x - (1 + 2), t["a"], t[1], string["rep"]("a", 2), t:m():m():m().n, -(x + x), not (x == 5), #("ab" .. x), (x .. "a") .. ("b" .. x)]===],
}
