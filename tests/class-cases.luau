-- Snippets for tests/syntax.luau, each with what the luau CLI gives for it
-- (loadstring with chunk name "=t"). Recorded by
--   lune run tests/syntax --luau path/to/luau --record --classes
return {
	{
		[=[local class P public x public y function len2(self) return self.x * self.x + self.y * self.y end end
local p = P{x = 3, y = 4}
return type(P), typeof(P), type(p), typeof(p), p.x, p.y, p:len2(), P.len2(p)]=],
		[=[true | class | class | object | object | 3 | 4 | 25 | 25]=],
	},
	{
		[=[local class A end
return (tostring(A):match("^class: 0x%x+$")) ~= nil, (tostring(A{}):match("^object: 0x%x+$")) ~= nil, #tostring(A), #tostring(A{})]=],
		[=[true | true | true | 25 | 26]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class P public x function m(self) return 1 end end
local p = P{x = 1}
return E(function() return p.z end), E(function() p.z = 1 end), E(function() p.m = 1 end), E(function() return p:nope() end)]=],
		[=[true | this object does not have a key named 'z' | this object does not have a key named 'z' | attempt to index object with 'm' | this object does not have a key named 'nope']=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class P public x function m(self) return 1 end end
return E(function() return P.x end), E(function() P.m = 1 end), E(function() P.x = 1 end), E(function() P.newkey = 1 end), E(function() return P.__index end)]=],
		[=[true | this class does not have a key named 'x' | attempt to index class with 'm' | attempt to index class with 'x' | attempt to index class with 'newkey' | this class does not have a key named '__index']=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class P public x end
local p = P{}
return E(function() return p[1] end), E(function() p[true] = 1 end), E(function() return P[{}] end), E(function() return p[nil] end), p["x"]]=],
		[=[true | cannot index object with a number | cannot index object with a boolean | cannot index class with a table | cannot index object with a nil | nil]=],
	},
	{
		[=[local class P public x public y end
local p = P{x = 1}
p.y = 2 p.x = nil
return p.x, p.y, p["y"]]=],
		[=[true | nil | 2 | 2]=],
	},
	{
		[=[local class C public x public y function sum(self) return (self.x or 0) + (self.y or 0) end end
local k, ky = "z", "y"
return C{x = 1, z = 2}:sum(), C{x = 1, [k] = 2}:sum(), C{x = 1, [ky] = 2}:sum(), C{1, 2}:sum(), C({x = 1, y = 2}):sum(), C{x = (function() return 9 end)()}.x, C{x = 1, sum = 5}:sum()]=],
		[=[true | 1 | 1 | 3 | 0 | 3 | 9 | 1]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class C public x public y end
local seen = {}
local src = setmetatable({}, {__index = function(_, k) seen[#seen + 1] = k return k .. "!" end})
local c = C(src)
return c.x, c.y, table.concat(seen, ","), C("str").x, E(C, nil), E(C, 5)]=],
		[=[true | x! | y! | x,y | nil | attempt to index nil with 'x' | attempt to index number with 'x']=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class C public x end
local class Z end
return E(C), E(C, {}, {}), typeof(Z(42)), typeof(Z{1, 2, 3}), E(Z)]=],
		[=[true | The constructor of C must be called with 2 arguments.  Got 1 | The constructor of C must be called with 2 arguments.  Got 3 | object | object | The constructor of Z must be called with 2 arguments.  Got 1]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class C public x end
local class D public x end
local c = C{x = 1}
c:__init{x = 2}
return c.x, E(C.__init, D{}, {}), E(C.__init, {}, {}), E(C.__init, 1), C.__init == D.__init, typeof(C.__init)]=],
		[=[true | 2 | Cannot call C.__init on an instance of class D | C.__init must be called with an instance of the class as its first argument | The constructor of C must be called with 2 arguments.  Got 1 | false | function]=],
	},
	{
		[=[local class Q public w public x function __init(self, w, x) self.w = w self.x = x return 99 end end
local q = Q(1, 2)
local r = q:__init(3, 4)
return q.w, q.x, r, select("#", Q(5, 6))]=],
		[=[true | 3 | 4 | 99 | 1]=],
	},
	{
		[=[local class V public n function __init(self, ...) self.n = select("#", ...) end end
local class T public t function __init(self, t) self.t = t end end
return V().n, V(1, nil, 3).n, V{a = 1}.n, typeof(T{a = 1}.t), T{a = 7}.t.a]=],
		[=[true | 0 | 3 | 1 | table | 7]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class X function __init(self) error("kaboom") end end
local class Y function __init(self) error("lvl2", 2) end end
return E(X), E(Y)]=],
		[=[true | kaboom | lvl2]=],
	},
	{
		[=[local class Y public v function __init(self) self.v = coroutine.yield(1) end end
local co = coroutine.create(function() return Y() end)
local ok, msg = coroutine.resume(co)
return ok, (string.find(tostring(msg), "attempt to yield across metamethod/C-call boundary", 1, true)) ~= nil]=],
		[=[true | false | true]=],
	},
	{
		[=[local class A public x function __tostring(self) return "A(" .. tostring(self.x) .. ")" end end
local a = A{x = 5}
return tostring(a), `{a}`, string.format("%*", a), tostring(A{})]=],
		[=[true | A(5) | A(5) | A(5) | A(nil)]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class B function __tostring(self) return {} end end
local class N function __tostring(self) return 5 end end
return E(tostring, B{}), tostring(N{}), type(tostring(N{}))]=],
		[=[true | '__tostring' must return a string | 5 | string]=],
	},
	{
		[=[local class M public v
function __add(a, b) return "add" end function __sub(a, b) return "sub" end function __mul(a, b) return "mul" end
function __div(a, b) return "div" end function __mod(a, b) return "mod" end function __pow(a, b) return "pow" end
function __idiv(a, b) return "idiv" end function __unm(a) return "unm" end function __concat(a, b) return "cat" end
function __len(a) return 42 end function __call(self, x) return "call" .. tostring(x) end end
local m = M{}
return m + 1, 1 - m, m * m, m / 2, m % 2, m ^ 2, m // 2, -m, m .. "s", "s" .. m, #m, m(7)]=],
		[=[true | add | sub | mul | div | mod | pow | idiv | unm | cat | cat | 42 | call7]=],
	},
	{
		[=[local class Z function __add(a, b) return typeof(a) .. "+" .. typeof(b) end function __concat(a, b) return typeof(a) .. ".." .. typeof(b) end end
return Z{} + 1, 1 + Z{}, "s" .. Z{}, Z{} .. 2]=],
		[=[true | object+number | number+object | string..object | object..number]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class C public x end
local o = C{}
return E(function() return #o end), E(function() return o() end), E(function() for _ in o do end end), E(function() return o .. "" end), E(function() return "" .. o end), E(function() return -o end)]=],
		[=[true | attempt to get length of a object value | attempt to call a object value | attempt to iterate over a object value | attempt to concatenate object with string | attempt to concatenate string with object | attempt to perform arithmetic (unm) on object]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class C public x end
local o = C{}
return E(function() return o + o end), E(function() return o + 1 end), E(function() return 2 ^ o end), E(function() return o // 1 end), E(function() return o < 1 end), E(function() return 1 <= o end), E(function() return o < o end)]=],
		[=[true | attempt to perform arithmetic (add) on object | attempt to perform arithmetic (add) on object and number | attempt to perform arithmetic (pow) on number and object | attempt to perform arithmetic (idiv) on object and number | attempt to compare object < number | attempt to compare number <= object | attempt to compare object < object]=],
		[=[true | attempt to perform arithmetic (add) on object | attempt to perform arithmetic (add) on object and number | attempt to perform arithmetic (pow) on number and object | attempt to perform arithmetic (idiv) on object and number | attempt to compare table < number | attempt to compare number <= table | attempt to compare object < object]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class C end
return E(function() return #C end), E(function() return -C end), E(function() return C .. "" end), E(function() return C + 1 end), E(function() for _ in C do end end), E(function() return C < C end), E(function() return C <= C end)]=],
		[=[true | attempt to get length of a class value | attempt to perform arithmetic (unm) on class | attempt to concatenate class with string | attempt to perform arithmetic (add) on class and number | attempt to iterate over a class value | attempt to compare class < class | attempt to compare class <= class]=],
	},
	{
		[=[local class B public item end
local class Q public item end
local b1, b2 = B{item = 1}, B{item = 1}
return b1 == b1, b1 == b2, b1 ~= b2, B == B, B == Q, rawequal(b1, b1), B{} == Q{}]=],
		[=[true | true | false | true | true | false | true | false]=],
	},
	{
		[=[local class P public x function __eq(a, b) return a.x == b.x end end
local class R public x function __eq(a, b) return a.x == b.x end end
local class T public x function __eq(a, b) return 1 end end
return P{x = 1} == P{x = 1}, P{x = 1} ~= P{x = 2}, P{x = 1} == R{x = 1}, T{} == T{}, T{} ~= T{}]=],
		[=[true | true | true | false | true | false]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class E2 public t public o
function __lt(a, b) return a.o < b.o end
function __le(a, b) return a.o <= b.o end end
local list = {E2{t = "c", o = 3}, E2{t = "a", o = 1}, E2{t = "b", o = 2}}
table.sort(list)
return list[1].t .. list[2].t .. list[3].t, E2{o = 1} < E2{o = 2}, E2{o = 2} > E2{o = 1}, E2{o = 2} <= E2{o = 2}, E2{o = 3} >= E2{o = 4}, E(function() return E2{o = 1} < 1 end)]=],
		[=[true | abc | true | true | true | false | attempt to compare object < number]=],
		[=[true | abc | true | true | true | false | attempt to compare table < number]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class S function __iter(self) return next, {10, 20, 30} end end
local class W function __len(self) return "x" end end
local sum = 0
for _, v in S{} do sum += v end
return sum, E(function() return #W{} end)]=],
		[=[true | 60 | '__len' must return a number]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class C public x function f(self) return self.x end end
local o = C{}
return E(rawget, o, "x"), E(rawset, o, "x", 1), E(rawlen, o), E(pairs, o), E(ipairs, o), E(next, o), E(setmetatable, o, {}), E(setmetatable, C, {}), E(rawget, C, "f"), E(table.insert, o, 1), E(table.freeze, o)]=],
		[=[true | invalid argument #1 to 'rawget' (table expected, got object) | invalid argument #1 to 'rawset' (table expected, got object) | invalid argument #1 to 'rawlen' (table or string expected) | invalid argument #1 to 'pairs' (table expected, got object) | invalid argument #1 to 'ipairs' (table expected, got object) | invalid argument #1 to 'next' (table expected, got object) | invalid argument #1 to 'setmetatable' (table expected, got object) | invalid argument #1 to 'setmetatable' (table expected, got class) | invalid argument #1 to 'rawget' (table expected, got class) | invalid argument #1 to 'insert' (table expected, got object) | invalid argument #1 to 'freeze' (table expected, got object)]=],
	},
	{
		[=[local class C public x end
local o = C{}
local t = {}
t[o] = "obj" t[C] = "cls"
return t[o], t[C], getmetatable(o), getmetatable(C), tonumber(o), select("#", o), (o and C) == C]=],
		[=[true | obj | cls | nil | nil | nil | 1 | true]=],
	},
	{
		[=[local class C public x end
return class.isinstance(C{}, C), class.isinstance({}, C), class.isinstance(nil, C), class.isinstance(5, C), class.classof(C{}) == C, class.classof(C), class.classof({}), class.classof(nil), typeof(class)]=],
		[=[true | true | false | false | false | true | nil | nil | nil | table]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class C end
return E(class.isinstance, nil, "x"), E(class.isinstance, C{}, {}), E(class.isinstance), E(class.isinstance, nil), E(class.classof), E(function() class.x = 1 end), table.isfrozen(class)]=],
		[=[true | invalid argument #2 to 'isinstance' (class expected, got string) | invalid argument #2 to 'isinstance' (class expected, got table) | missing argument #1 | missing argument #2 to 'isinstance' (class expected) | missing argument #1 | attempt to modify a readonly table | true]=],
	},
	{
		[=[local class P public x
function make(x) return P{x = x} end
function get(self) return self.x end
function who() return P end end
local p = P.make(4)
return p:get(), P.get(p), P.who() == P, p.make == P.make, p.get == P.get, P.get({x = "tbl"})]=],
		[=[true | 4 | 4 | true | true | true | tbl]=],
	},
	{
		[=[local class F public cb public n end
local f = F{cb = function(self, a) return self, a end, n = 1}
local s, a = f:cb(5)
return s == f, a, f.cb(1, 2)]=],
		[=[true | true | 5 | 1 | 2]=],
	},
	{
		[=[local class M
function f(self) return self.z end
public z
function g(self) return "g" end
public w end
return M{z = 1, w = 2}:f(), M{}:g(), M{w = 3}.w]=],
		[=[true | 1 | g | 3]=],
	},
	{
		[=[local class K public public public private function extends(self) return "e" end function class(self) return "c" end function open(self) return "o" end end
local k = K{public = 1, private = 2}
local class, open, public, private, extends = 1, 2, 3, 4, 5
return k.public, k.private, k:extends(), k:class(), k:open(), class + open + public + private + extends]=],
		[=[true | 1 | 2 | e | c | o | 15]=],
	},
	{
		[=[local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
return L("local class A public x = 1 end"), L("local class A public _x end"), L("local class A private x end"), L("local class A private __x end"), L("local class A public __x end"), L("local class A local x = 1 end")]=],
		[=[true | Only class properties and functions can be declared within a class | Public class properties cannot begin with '_' | Private class properties must begin with '_' | Private class properties cannot start with '__' | Class properties cannot start with '__' | Only class properties and functions can be declared within a class]=],
	},
	{
		[=[local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
return L("local class A function __index(self) end end"), L("local class A function __newindex(self) end end"), L("local class A function __mode(self) end end"), L("local class A function __metatable(self) end end"), L("local class A function __type(self) end end"), L("local class A function __foo(self) end end"), L("local class A function __init(self) end function __tostring(self) end function __iter(self) end end")]=],
		[=[true | Classes cannot define '__index' as a metamethod | Classes cannot define '__newindex' as a metamethod | Classes cannot define '__mode' as a metamethod | Classes cannot define '__metatable' as a metamethod | Classes cannot define '__type' as a metamethod | Cannot use '__foo' as a method name: names starting with '__' are reserved | ok]=],
	},
	{
		[=[local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
return L("local class A public x function x() end end"), L("local class A public x public x end"), L("local class A function f() end function f() end end"), L("local class A function m(self: A) end end"), L("local class A function m(a: A, self: A) end end"), L("local class A private function __init(self) end end")]=],
		[=[true | Duplicate class member 'x' | Duplicate class member 'x' | Duplicate class member 'f' | The 'self' parameter cannot have a type annotation | ok | Private class properties cannot start with '__']=],
	},
	{
		[=[local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
return L("local class A function a.b() end end"), L("local class A function a:b() end end"), L("open A end"), L("local open A end"), L("export local class A end"), L("export const class A end"), L("@native local class A end")]=],
		[=[true | Expected '(' when parsing function, got '.' | Expected '(' when parsing function, got ':' | Incomplete statement: expected a class definition after 'open' | Incomplete statement: expected assignment or a function call | 'export' must be followed by an identifier, 'function', or a class declaration; try removing 'local' | 'export' must be followed by an identifier, 'function', or a class declaration; try removing 'const' | Attributes are not supported on class declarations]=],
	},
	{
		[=[local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
return L("local class A extends B.c.d end"), L("local class A extends B.c end"), L("local class A extends B['c'] end"), L("local class A extends (B) end"), L("local class A extends 42 end"), L("class 1 end"), L("local class A"), L("local class A public end")]=],
		[=[true | Only class properties and functions can be declared within a class | ok | ok | Expected identifier when parsing class reference expression, got '(' | Expected identifier when parsing class reference expression, got '42' | Expected identifier when parsing class name, got '1' | Expected 'end' when parsing class, got <eof> | Expected identifier when parsing class property name, got 'end']=],
	},
	{
		[=[local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
return L("const class A end A = 1"), L("local class A end A = 1"), L("const A = 1 class A end"), L("local class = 5 return class"), L("local open, x = 1, 2"), L("class.isinstance(1, 2)"), L("local class A end local class A end")]=],
		[=[true | Variable 'A' is constant and may not be reassigned | ok | Variable 'A' is constant and may not be reassigned | ok | ok | ok | ok]=],
	},
	{
		[=[local class Z end
local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
local f = loadstring("export class A public x end export local y = 2")
local t = f()
return typeof(t.A), t.y, table.isfrozen(t), L("export class A end return 1"), L("do export class A end end")]=],
		[=[true | class | 2 | true | Exporting values is not compatible with top-level return (export/return conflict) | 'export' may only be applied to top-level statements]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class A
private _x public y
private function _m(self) return "m" .. self._x end
function __init(self, x, y) self._x = x self.y = y end
function get(self) return self._x end
function set(self, v) self._x = v end
function callm(self) return self:_m() end end
local a = A(1, 2)
a:set(5)
return a:get(), a.y, a:callm(), E(function() return a._x end), E(function() a._x = 1 end), E(function() return a._m end), E(function() return A._m end), E(function() return a:_m() end)]=],
		[=[true | 5 | 2 | m5 | this object does not have a key named '_x' | this object does not have a key named '_x' | this object does not have a key named '_m' | this class does not have a key named '_m' | this object does not have a key named '_m']=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class A private _x function __init(self, v) self._x = v end function get(o) return o._x end function set(o, v) o._x = v end end
local class B public y end
return E(A.get, {}), E(A.get, 1), E(A.get, nil), E(A.get, B{}), E(A.set, {}, 1), E(A.set, A, 1), E(A.set, B{}, 1), E(A.get, A)]=],
		[=[true | attempt to access private field of a table value | attempt to access private field of a number value | attempt to access private field of a nil value | attempt to illegally access private field | attempt to assign private field of a table value | attempt to assign private field of a class value | attempt to assign private field of an object with a different class | attempt to access private instance field of a class]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class A private function _p(self) return self end function get(o) return o._p end function call(o) return o:_p() end end
local class B end
local a = A{}
return a:get() == A.get(A), A.call(a) == a, A.call(A) == A, E(A.call, B{}), E(A.call, B), E(A.call, {})]=],
		[=[true | true | true | true | attempt to illegally access private field | attempt to illegally access private field of a class | attempt to access private field of a table value]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class A private _x function __init(self, v) self._x = v end function f(self) return function(o) return (o or self)._x end end end
local g = A(1):f()
return g(), g(A(9)), E(g, {})]=],
		[=[true | 1 | 9 | attempt to access private field of a table value]=],
	},
	{
		[=[local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
return L("local class A function g(self) return self._q end end"), L("local class A private function _m(self) end function g(self) self._m = 1 end end"), L("local class A private _x end local a = A local function f(t) return t._x end"), L("local class A function g(self) self.__tostring = 1 return self.__x end end"), L("local class A private _x function g(self) return self['_y'] end end")]=],
		[=[true | Attempt to access undefined private field | Attempt to assign static field of a class | ok | ok | ok]=],
	},
	{
		[=[local class T private _d function __init(self) self._d = {_key = "v"} end function read(self) return self._d["_key"] end end
return T():read()]=],
		[=[true | v]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class P private _x end
local class Q public a private _b end
return E(P), E(P, {}), E(function() return Q{a = 1} end)]=],
		[=[true | Class P must define a constructor because it has private fields | Class P must define a constructor because it has private fields | Class Q must define a constructor because it has private fields]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class Outer
private _x
function __init(self, x) self._x = x end
function make(self)
  local class Inner
    private _x
    function __init(self, x) self._x = x end
    function get(self) return self._x end
    function outer(self, o) return o._x end
  end
  return Inner
end
function get(self) return self._x end end
local o = Outer(1)
local Inner = o:make()
local i = Inner(2)
return o:get(), i:get(), E(i.outer, i, o), E(i.outer, i, i)]=],
		[=[true | 1 | 2 | attempt to illegally access private field | ok]=],
	},
	{
		[=[local class Outer
private _x
function __init(self, x) self._x = x end
function run(inst)
  local class Inner
    private _y
    function __init(self, y) self._y = y end
    function sum(self) return self._y + inst._x end
  end
  return Inner(6):sum()
end end
return Outer(7):run()]=],
		[=[true | 13]=],
	},
	{
		[=[open class A public a
function who(self) return "A" end
function hello(self) return "hello " .. self:who() end
function st() return "static" end end
local class B extends A public b
function who(self) return "B" end
function up(self) return A.who(self) end end
local b = B{a = 1, b = 2}
return b.a, b.b, b:hello(), b:up(), B.st(), b.st(), A.hello == B.hello, A.who == B.who, A.__init == B.__init]=],
		[=[true | 1 | 2 | hello B | A | static | static | true | false | false]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
open class A public a end
local class B extends A public b end
local b = B{a = 1, b = 2}
return class.isinstance(b, A), class.isinstance(b, B), class.isinstance(A{}, B), class.classof(b) == B, E(A.__init, b, {}), E(B.__init, A{}, {})]=],
		[=[true | true | true | false | true | Cannot call A.__init on an instance of class B | Cannot call B.__init on an instance of class A]=],
	},
	{
		[=[open class A public b public a end
local class B extends A public d public c end
local seen = {}
B(setmetatable({}, {__index = function(_, k) seen[#seen + 1] = k end}))
return table.concat(seen, ",")]=],
		[=[true | b,a,d,c]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local class NA end
open class P public x end
local n, t = nil, {}
return E(function() local class B extends NA end end), E(function() local class B extends n end end), E(function() local class B extends t end end), E(function() local class B extends P public x end end)]=],
		[=[true | Non-open class 'NA' cannot be extended | attempt to extend a nil value | attempt to extend a table value | Cannot override instance member 'x' of parent class 'P' in child class 'B']=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
open class P function a(self) return "m" end end
local class Q extends P public a end
open class X end
local class Y extends X end
return Q{a = 1}.a, E(function() local class Z extends Y end end), E(function() local class Z extends Q end end)]=],
		[=[true | 1 | Non-open class 'Y' cannot be extended | Non-open class 'Q' cannot be extended]=],
	},
	{
		[=[open class P function __eq(a, b) return true end function __add(a, b) return "P+" end function __tostring(s) return "P" end end
local class C extends P function __add(a, b) return "C+" end end
local class U function __eq(a, b) return true end end
return C{} == C{}, P{} == C{}, C{} == U{}, C{} + 1, P{} + 1, tostring(C{})]=],
		[=[true | true | true | false | C+ | P+ | P]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
open class P function __eq(a, b) return true end function __lt(a, b) return true end function __le(a, b) return true end end
return E(function() local class C extends P function __eq(a, b) return false end end end), E(function() local class C extends P function __lt(a, b) return false end end end), E(function() local class C extends P function __le(a, b) return false end end end)]=],
		[=[true | Overriding comparison metamethods is not allowed ('__eq' in class 'C') | Overriding comparison metamethods is not allowed ('__lt' in class 'C') | Overriding comparison metamethods is not allowed ('__le' in class 'C')]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
open class P function __init(self) end end
open class C extends P end
local class G extends C end
local class D extends C function __init(self) end end
return E(C), E(G), E(function() return C{} end), typeof(D())]=],
		[=[true | Class C must define a constructor because it is derived from a class that defines one | Class G must define a constructor because it is derived from a class that defines one | Class C must define a constructor because it is derived from a class that defines one | object]=],
	},
	{
		[=[local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
open class A private _x function __init(self) self._x = "a" end function ax(o) return o._x end end
local class B extends A private _x function __init(self) A.__init(self) self._x = "b" end function bx(self) return self._x end end
local b = B()
return b:ax(), b:bx(), A.ax(b), L("open class A private _x end class B extends A function g(self) return self._x end end")]=],
		[=[true | a | b | a | Attempt to access undefined private field]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
open class A private function _s(c) return "s" end function create(c) return c:_s() end end
local class B extends A end
return A.create(A), A.create(B), A.create(B{}), E(function() return B._s end)]=],
		[=[true | s | s | s | this class does not have a key named '_s']=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
open class A private _x end
local class B extends A public z end
open class C public a end
local class D extends C private _b end
return E(function() return B{z = 1} end), E(function() return D{a = 1} end)]=],
		[=[true | Class B must define a constructor because it or a class it inherits from has private fields | Class D must define a constructor because it or a class it inherits from has private fields]=],
	},
	{
		[=[local function mk(n, ...) local class K function get(self) return n end end return K end
local K1 = mk(1)
local k1 = K1{}
local K2 = mk(2)
return K1 == K2, k1:get(), class.isinstance(k1, K2)]=],
		[=[true | true | 2 | true]=],
	},
	{
		[=[open class Base end
local function mk(n, ...) local class K extends Base function get(self) return n end end return K end
local A1, A2 = mk(1), mk(2)
return A1 == A2, A1{}:get(), A2{}:get()]=],
		[=[true | false | 1 | 2]=],
	},
	{
		[=[local function E(f, ...) local ok, m = pcall(f, ...) if ok then return "ok" end return (tostring(m):gsub("^.-:%d+: ", "")) end
local function mk(...) local class K function __eq(a, b) return true end end return K end
return E(mk) == "ok", E(mk)]=],
		[=[true | true | Overriding comparison metamethods is not allowed ('__eq' in class 'K')]=],
	},
	{
		[=[local class Foo function self_ref() return Foo end end
local F = Foo
Foo = nil
return F.self_ref(), typeof(F)]=],
		[=[true | nil | class]=],
	},
	{
		[=[local X = 1
open class X public v end
local Y = X
class X extends X public w end
return Y ~= X, X{v = 1, w = 2}.v, class.isinstance(X{}, Y)]=],
		[=[true | true | 1 | true]=],
	},
	{
		[=[local class A public x function m(self) return debug.info(1, "n") end end
local class B public x function __init(self) end end
return A{}:m(), debug.info(A.m, "n"), debug.info(A.m, "a"), debug.info(A.__init, "s"), debug.info(A.__init, "n"), debug.info(A.__init, "a"), debug.info(B.__init, "n")]=],
		[=[true | m | m | 1 | [C] | luaR_defaultcreateobject | 0 | __init]=],
	},
	{
		[=[local class A function __tostring(self) return "A" end end
return getmetatable(A), typeof(A{})]=],
		[=[true | nil | object]=],
	},
	{
		[=[local class Counter public n end
local count = 0
local class Maker function make() count += 1 return Counter{n = count} end end
return Maker.make().n, Maker.make().n, count]=],
		[=[true | 1 | 2 | 2]=],
	},
	{
		[=[local class C public x end
local co = coroutine.wrap(function(t) local c = C(t) coroutine.yield(c.x) return C{x = c.x + 1}.x end)
return co({x = 1}), co()]=],
		[=[true | 1 | 2]=],
	},
	{
		[=[local function f() return HoistedC end
local before = f()
class HoistedC end
local after = f()
HoistedC = nil
return before, typeof(after)]=],
		[=[true | nil | class]=],
	},
	{
		[=[local function L(src) local f, m = loadstring(src, "=L") if f then return "ok" end return (m:gsub("^L:%d+: ", "")) end
local function many(kind, n) local parts = {"local class A "} for i = 1, n do parts[#parts + 1] = kind == "f" and ("private _p" .. i .. " ") or ("private function _m" .. i .. "() end ") end parts[#parts + 1] = "end" return L(table.concat(parts)) end
return many("f", 255), many("f", 256), many("m", 255), many("m", 256)]=],
		[=[true | ok | Exceeded the maximum of 255 private fields in a class | ok | Exceeded the maximum of 255 private methods in a class]=],
	},
	{
		[=[local up
local function set() class up public v end end
set()
return typeof(up), up{v = 3}.v]=],
		[=[true | class | 3]=],
	},
	{
		[=[local class A public x
function __call(self, ...) return select("#", ...), self.x end
function __concat(a, b) return "c" end
function __unm(a) return a.x end end
local a = A{x = 8}
local n, x = a(1, 2, 3)
return n, x, -a, a .. a]=],
		[=[true | 3 | 8 | 8 | c]=],
	},
}
