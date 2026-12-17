-- Snippets for tests/syntax.luau, each with what the luau CLI gives for it
-- (loadstring with chunk name "=t"). Recorded by
--   lune run tests/syntax --luau path/to/luau --record
return {
	{
		[=[const x = 5
const a, b = 1, 2
const function f(n) return n * 2 end
return x, a, b, f(21)]=],
		[=[true | 5 | 1 | 2 | 42]=],
	},
	{
		[=[const x: number = 5
local y
do const z = 7; y = z end
return x, y]=],
		[=[true | 5 | 7]=],
	},
	{
		[=[const a, b = ...
return a, b]=],
		[=[true | nil | nil]=],
	},
	{
		[=[const
x = 1
return x]=],
		[=[true | 1]=],
	},
	{
		[=[const t = {1}
t[1] = 2
return t[1]]=],
		[=[true | 2]=],
	},
	{
		[=[const x = 5
x = 6]=],
		[=[load error: t:2: Variable 'x' is constant and may not be reassigned]=],
	},
	{
		[=[const x = 5
x += 1]=],
		[=[load error: t:2: Variable 'x' is constant and may not be reassigned]=],
	},
	{
		[=[const x = 5
local function g() x = 1 end]=],
		[=[load error: t:2: Variable 'x' is constant and may not be reassigned]=],
	},
	{
		[=[const x = 1
local function g() return function() x = 2 end end]=],
		[=[load error: t:2: Variable 'x' is constant and may not be reassigned]=],
	},
	{
		[=[const a = 1
local b
b, a = 2, 3]=],
		[=[load error: t:3: Variable 'a' is constant and may not be reassigned]=],
	},
	{
		[=[const function f() end
f = nil]=],
		[=[load error: t:2: Variable 'f' is constant and may not be reassigned]=],
	},
	{
		[=[const f = 1
function f() end]=],
		[=[load error: t:2: Variable 'f' is constant and may not be reassigned]=],
	},
	{
		[=[const x]=],
		[=[load error: t:1: Missing initializer in const declaration]=],
	},
	{
		[=[const a, b = 1]=],
		[=[load error: t:1: Missing initializer in const declaration]=],
	},
	{
		[=[const x = 1
for x = 1, 2 do x = 5 end
local x = 2
x = 3
return x]=],
		[=[true | 3]=],
	},
	{
		[=[local const = 3
const = 4
return const]=],
		[=[true | 4]=],
	},
	{
		[=[const = 9
local r = const
const = nil
return r]=],
		[=[true | 9]=],
	},
	{
		[=[local t = {}
const = t
const.x = 1
const = nil
return t.x]=],
		[=[true | 1]=],
	},
	{
		[=[local function f(...) return ... end
const = f
local r = { const("hi"), const "s", const {1} }
const = nil
return r[1], r[2], r[3][1]]=],
		[=[true | hi | s | 1]=],
	},
	{
		[=[const t = {}
function t.m() return 1 end
return t.m()]=],
		[=[true | 1]=],
	},
	{
		[=[const function fact(n) if n <= 1 then return 1 end return n * fact(n - 1) end
return fact(5)]=],
		[=[true | 120]=],
	},
	{
		[=[const a, b = 1, 2, 3
return a, b]=],
		[=[load error: t:1: Missing initializer in const declaration]=],
	},
	{
		[=[local function two() return 1, 2 end
const a, b = two()
return a, b]=],
		[=[true | 1 | 2]=],
	},
	{
		[=[@native const function f() return 9 end
return f()]=],
		[=[true | 9]=],
	},
	{
		[=[@native const x = 1]=],
		[=[load error: t:1: Expected 'function' after local declaration with attribute, but got 'x' instead]=],
	},
	{
		[=[@native local x = 1]=],
		[=[load error: t:1: Expected 'function' after local declaration with attribute, but got 'x' instead]=],
	},
	{
		[=[@native x = 1]=],
		[=[load error: t:1: Expected 'function', 'local function', 'const function', 'declare function' or a function type declaration after attribute, but got 'x' instead]=],
	},
	{
		[=[@native export local x = 1]=],
		[=[load error: t:1: Expected 'function' after export declaration with attribute, but got 'local' instead]=],
	},
	{
		[=[@native export function g() return 1 end
@[native] export function h() return 2 end]=],
		[=[true | {g=function,h=function} (frozen)]=],
	},
	{
		[=[local t = {a = 1}
local r = {}
if local v = t.a then r[1] = v else r[1] = "else" end
if local v = t.b then r[2] = v else r[2] = "else" end
return r[1], r[2]]=],
		[=[true | 1 | else]=],
	},
	{
		[=[local v = "outer"
local r
if local v = nil then r = "then" .. tostring(v) else r = "else" .. tostring(v) end
return r]=],
		[=[true | elseouter]=],
	},
	{
		[=[local v = "outer"
local r = {}
if local v = 5 then r[1] = v end
r[2] = v
return r[1], r[2]]=],
		[=[true | 5 | outer]=],
	},
	{
		[=[local v = "outer"
if local v = v .. "!" then return v end]=],
		[=[true | outer!]=],
	},
	{
		[=[local x
if x then return "a" elseif local w = 9 then return "b", w else return "c" end]=],
		[=[true | b | 9]=],
	},
	{
		[=[if const v = 3 then return v end]=],
		[=[true | 3]=],
	},
	{
		[=[if local v = 3 then v = 4 return v end]=],
		[=[true | 4]=],
	},
	{
		[=[if const v = 3 then v = 4 end]=],
		[=[load error: t:1: Variable 'v' is constant and may not be reassigned]=],
	},
	{
		[=[if local v: number = 3 then return v end]=],
		[=[true | 3]=],
	},
	{
		[=[local function f() return nil, 2 end
if local v = f() then return "t" else return "e" end]=],
		[=[true | e]=],
	},
	{
		[=[local fs = {}
for i = 1, 3 do
  if local v = i * 10 then fs[i] = function() return v end end
end
return fs[1](), fs[2](), fs[3]()]=],
		[=[true | 10 | 20 | 30]=],
	},
	{
		[=[local fs = {}
for i = 1, 3 do
  if local v = i * 10 then fs[i] = function() v += 1 return v end end
end
return fs[1](), fs[1](), fs[2](), fs[3]()]=],
		[=[true | 11 | 12 | 21 | 31]=],
	},
	{
		[=[if local a, b = 1, 2 then end]=],
		[=[load error: t:1: Expected '=' after variable name in 'if local', got ','; only a single binding is allowed]=],
	},
	{
		[=[if local a then end]=],
		[=[load error: t:1: Expected '=' when parsing if local declaration, got 'then']=],
	},
	{
		[=[local function f() return false end
if local y = f() then return 1 elseif local z = 2 then return z, y else return 3 end]=],
		[=[true | 2 | nil]=],
	},
	{
		[=[local y = "outer"
if local y = false then return 1 elseif y == "outer" then return 2 end]=],
		[=[true | 2]=],
	},
	{
		[=[if local y = 1 then elseif local y = 2 then else end
return 7]=],
		[=[true | 7]=],
	},
	{
		[=[local r = {}
for i = 1, 3 do
  if local v = i % 2 == 0 and i then r[#r+1] = v else r[#r+1] = "o" end
end
return table.concat(r, ",")]=],
		[=[true | o,2,o]=],
	},
	{
		[=[local r = {}
for i = 1, 4 do
  if i == 1 then r[i] = "one" elseif local h = i % 2 == 0 and i / 2 then r[i] = h elseif i == 3 then r[i] = "three" end
end
return r[1], r[2], r[3], r[4]]=],
		[=[true | one | 1 | three | 2]=],
	},
	{
		[=[local t = {a = 5}
return if local v = t.a then v * 2 else 0, if local v = t.b then v * 2 else -1]=],
		[=[true | 10 | -1]=],
	},
	{
		[=[return if const v = 4 then v + 1 else 0]=],
		[=[true | 5]=],
	},
	{
		[=[local x = nil
return if x then 1 elseif local y = 7 then y else 3]=],
		[=[true | 7]=],
	},
	{
		[=[local v = "o"
return if local v = nil then v else v]=],
		[=[true | o]=],
	},
	{
		[=[local y = if const v = 1 then (function() v = 2 end) else nil]=],
		[=[load error: t:1: Variable 'v' is constant and may not be reassigned]=],
	},
	{
		[=[local fs = {}
for i = 1, 3 do fs[i] = if local v = i then function() return v end else nil end
return fs[1](), fs[2](), fs[3]()]=],
		[=[true | 1 | 2 | 3]=],
	},
	{
		[=[local fs = {}
for i = 1, 3 do fs[i] = if local v = i then function() v = v + 100 return v end else nil end
return fs[1](), fs[1](), fs[2](), fs[3]()]=],
		[=[true | 101 | 201 | 102 | 103]=],
	},
	{
		[=[local a, b, c = 1, if local v = 2 then v + 10 else 0, 3
return a, b, c]=],
		[=[true | 1 | 12 | 3]=],
	},
	{
		[=[local x = if local a = 1 then if local b = a + 1 then a + b else 0 else 0
return x]=],
		[=[true | 3]=],
	},
	{
		[=[local function f() return 3, 4 end
return if local a = f() then a else 0]=],
		[=[true | 3]=],
	},
	{
		[=[return if local a = nil then 1 elseif local b = false then 2 elseif local c = 0 then c + 3 else 4]=],
		[=[true | 3]=],
	},
	{
		[=[local a = 10
return if local a = a + 1 then a else a, a]=],
		[=[true | 11 | 10]=],
	},
	{
		[=[local t = {}
t[if local k = "x" then k else "y"] = 1
return t.x]=],
		[=[true | 1]=],
	},
	{
		[=[local s = 0
for i = 1, (if local n = 3 then n else 0) do s += i end
return s]=],
		[=[true | 6]=],
	},
	{
		[=[local i = 0
local r = {}
repeat
  i += 1
  r[#r + 1] = if local v = i % 2 == 0 and i then v else "odd"
until i >= 4
return table.concat(r, ",")]=],
		[=[true | odd,2,odd,4]=],
	},
	{
		[=[local function f(...) return select("#", ...), ... end
return f(if local v = 1 then v else 2, if local w = nil then w else "x")]=],
		[=[true | 2 | 1 | x]=],
	},
	{
		[=[local t = {}
local i = 0
local q = {1, 2, 3}
while local v = q[i + 1] do i += 1 t[#t+1] = v end
return table.concat(t, ",")]=],
		[=[true | 1,2,3]=],
	},
	{
		[=[local n = 0
local function nxt() n += 1 if n <= 3 then return n end end
local s = 0
while local v = nxt() do s += v end
return s]=],
		[=[true | 6]=],
	},
	{
		[=[local v = 0 local c = 0 local out = {}
while local v = (v < 3) and c < 3 do c += 1 out[#out+1] = tostring(v) .. c end
return table.concat(out, " ")]=],
		[=[true | true1 true2 true3]=],
	},
	{
		[=[local k = 0 local out = {}
while const v = (k < 2) do k += 1 out[#out+1] = tostring(v) end
return table.concat(out, " ")]=],
		[=[true | true true]=],
	},
	{
		[=[local k = 0 local out = {}
while local v = k < 10 do k += 1 if k == 3 then break end out[#out+1] = k end
return table.concat(out, " ")]=],
		[=[true | 1 2]=],
	},
	{
		[=[local k = 0 local out = {}
while local v = k < 4 do k += 1 if k == 2 then continue end out[#out+1] = k end
return table.concat(out, " ")]=],
		[=[true | 1 3 4]=],
	},
	{
		[=[local k = 0 local fs = {}
while local v = (k < 3) and k + 1 do k += 1 fs[k] = function() return v end end
return fs[1](), fs[2](), fs[3]()]=],
		[=[true | 1 | 2 | 3]=],
	},
	{
		[=[local k = 0 local fs = {}
while local v = (k < 3) and k + 1 do k += 1 fs[k] = function() v = v * 10 return v end end
return fs[1](), fs[1](), fs[2](), fs[3]()]=],
		[=[true | 10 | 100 | 20 | 30]=],
	},
	{
		[=[local v = "outer"
local k = 0
while local v = k < 2 do k += 1 end
return v]=],
		[=[true | outer]=],
	},
	{
		[=[local n = 0
while local v = n < 3 do
  n += 1
  local w = n
  if w == 2 then continue end
end
return n]=],
		[=[true | 3]=],
	},
	{
		[=[local f = function(...)
  while local v = select("#", ...) > 0 and ... do return v end
end
return f(4, 5), f()]=],
		[=[true | 4]=],
	},
	{
		[=[local t = setmetatable({}, {__index = function(t, k) return k * 2 end})
local s = 0
while local v = t[s] do if v > 10 then break end s += 1 end
return s]=],
		[=[true | 6]=],
	},
	{
		[=[while const v = false do v = 1 end]=],
		[=[load error: t:1: Variable 'v' is constant and may not be reassigned]=],
	},
	{
		[=[while local a, b = 1, 2 do end]=],
		[=[load error: t:1: Expected '=' after variable name in 'while local', got ','; only a single binding is allowed]=],
	},
	{
		[=[while local a do end]=],
		[=[load error: t:1: Expected '=' when parsing while local declaration, got 'do']=],
	},
	{
		[=[local function f(x) return x end
local o = {m = function(self, x) return x * 2 end}
local a = {b = function(x) return x + 1 end}
local g = f<<string>>
return f<<number>>(5), o:m<<number>>(4), a.b<<number>>(1), g("ok")]=],
		[=[true | 5 | 8 | 2 | ok]=],
	},
	{
		[=[local function f(...) return ... end
return f<<number, string, ...boolean>>(1, "a", true), f<<(number, string)>>(1, 2), f<<>>(), f<<T...>>(3)]=],
		[=[true | 1 | 1 | nil | 3]=],
	},
	{
		[=[local called
local function f() called = true end
f<<number>>()
return called]=],
		[=[true | true]=],
	},
	{
		[=[local t = {f = function() return {g = function() return 3 end} end}
return t.f<<number>>().g<<string>>()]=],
		[=[true | 3]=],
	},
	{
		[=[local function f(x) return x end
return f<<string>>"lit", f<<{number}>>{9}[1], f<<{[string]: number}, (number) -> string, typeof(f)>>(1), f<<number | string, (number)?>>(1)]=],
		[=[true | lit | 9 | 1 | 1]=],
	},
	{
		[=[local t = {f = {x = 3}}
local function f() return 5 end
return t.f<<number>>.x, (f)<<number>>(), f<<number>>() + 1 < 7]=],
		[=[true | 3 | 5 | true]=],
	},
	{
		[=[local function f() return 1, 2 end
local a, b = f<<number>>()
local t = {f<<number>>()}
return a, b, #t, (f())<<number>>]=],
		[=[true | 1 | 2 | 2 | 1]=],
	},
	{
		[=[local o = {}
function o:m(x) return x end
return o:m<<number>>(1), o
:m<<number>>(2)]=],
		[=[true | 1 | 2]=],
	},
	{
		[=[continue = function() return "c" end
local r = continue<<number>>()
continue = nil
return r]=],
		[=[true | c]=],
	},
	{
		[=[return 1e_5, 1e5_, 1e+_5, 1e1_0, 1_0e-1_, 0x_ff_, 0b1_0_, 1_000.5e1_, 1_e5, 0b_1_, 1__2]=],
		[=[true | 100000 | 100000 | 100000 | 10000000000 | 1 | 255 | 2 | 10005 | 100000 | 1 | 12]=],
	},
	{
		[=[return 0x1F, 0X1f, 0b10, 0B10, 1_0, .5, 5., 1e+2, 1E-2, 0x1_F, 00012, 0.1e1, 1e01]=],
		[=[true | 31 | 31 | 2 | 2 | 10 | 0.5 | 5 | 100 | 0.01 | 31 | 12 | 1 | 10]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if i < 3 then continue end
  local done = i
until done
return i]=],
		[=[load error: t:6: Local done used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if i < 3 then continue end
  local done = i
until (function() return done end)()
return i]=],
		[=[load error: t:6: Local done used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if i < 3 then continue end
  local function done() return true end
until done()
return i]=],
		[=[load error: t:6: Local done used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  do if i < 2 then continue end end
  local done = i
until done
return i]=],
		[=[load error: t:6: Local done used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  for j = 1, 2 do continue end
  local done = i >= 2
until done
return i]=],
		[=[true | 2]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if false then continue end
  local done = i >= 2
until done
return i]=],
		[=[true | 2]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  local a = i
  if i < 3 then continue end
until a >= 2
return i]=],
		[=[true | 2]=],
	},
	{
		[=[local i = 0
local DEBUG = false
repeat
  i += 1
  if DEBUG then continue end
  local done = i >= 3
until done
return i]=],
		[=[true | 3]=],
	},
	{
		[=[local i = 0
local DEBUG = false
DEBUG = false
repeat
  i += 1
  if DEBUG then continue end
  local done = i >= 3
until done
return i]=],
		[=[load error: t:8: Local done used in the repeat..until condition is undefined because continue statement on line 6 jumps over it]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if i == 1 then continue end
  local done = i >= 3
  local function g() return done end
until g()
return i]=],
		[=[load error: t:7: Local g used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local i = 0
repeat
  local a = i
  i += 1
  if i < 3 then continue end
  local b = 1
until a > 1
return i]=],
		[=[true | 3]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if i < 2 then
    continue
  end
  local x = 1
until (function() local x = 5 return x end)() and i > 3
return i]=],
		[=[true | 4]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if true then else continue end
  local x = i > 2
until x
return i]=],
		[=[true | 3]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  while false do continue end
  local x = i > 2
until x
return i]=],
		[=[true | 3]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if i > 1 and false then continue end
  local x = i > 2
until x
return i]=],
		[=[true | 3]=],
	},
	{
		[=[export local a = 1
export const b = 2
export function f() return a end]=],
		[=[true | {a=1,b=2,f=function} (frozen)]=],
	},
	{
		[=[export local a = 1
export const b = 2
export local c
export function f() a += 1 return a end
export local d, e = (function() return 4, 5, 6 end)()
export local r = {a, b, c, f(), a}
a = 10]=],
		[=[true | {a=10,b=2,d=4,e=5,f=function,r={1=1,2=2,4=2,5=2}} (frozen)]=],
	},
	{
		[=[export local n = 1
local function get() return n end
n = 2
export local got = get()]=],
		[=[true | {got=2,n=2} (frozen)]=],
	},
	{
		[=[export local f, g
function f() return g() end
function g() return "g" end
export local res = f()]=],
		[=[true | {f=function,g=function,res=g} (frozen)]=],
	},
	{
		[=[local table = nil
export local x = 1]=],
		[=[true | {x=1} (frozen)]=],
	},
	{
		[=[export local x = 1
export local x = 2]=],
		[=[load error: t:2: Duplicate exported identifier 'x']=],
	},
	{
		[=[do export local x = 1 end]=],
		[=[load error: t:1: 'export' may only be applied to top-level statements]=],
	},
	{
		[=[local function f() export local x = 1 end]=],
		[=[load error: t:1: 'export' may only be applied to top-level statements]=],
	},
	{
		[=[for i = 1, 2 do export local x = i end]=],
		[=[load error: t:1: 'export' may only be applied to top-level statements]=],
	},
	{
		[=[if true then export local x = 1 end]=],
		[=[load error: t:1: 'export' may only be applied to top-level statements]=],
	},
	{
		[=[export local x = 1
return x]=],
		[=[load error: t:2: Exporting values is not compatible with top-level return (export/return conflict)]=],
	},
	{
		[=[if true then return 1 end
export local x = 1]=],
		[=[load error: t:2: Exporting values is not compatible with top-level return (export/return conflict)]=],
	},
	{
		[=[export local x = 1
if x then return 2 end]=],
		[=[load error: t:2: Exporting values is not compatible with top-level return (export/return conflict)]=],
	},
	{
		[=[export local function f() end]=],
		[=[load error: t:1: 'export' must be followed by an identifier or 'function'; try removing 'local']=],
	},
	{
		[=[export const function f() end]=],
		[=[load error: t:1: 'export' must be followed by an identifier or 'function']=],
	},
	{
		[=[export function f() end
f = 1]=],
		[=[load error: t:2: Variable 'f' is constant and may not be reassigned]=],
	},
	{
		[=[export const b = 2
b = 3]=],
		[=[load error: t:2: Variable 'b' is constant and may not be reassigned]=],
	},
	{
		[=[export const b = 2
local function set() b = 3 end]=],
		[=[load error: t:2: Variable 'b' is constant and may not be reassigned]=],
	},
	{
		[=[export const b]=],
		[=[load error: t:1: Missing initializer in const declaration]=],
	},
	{
		[=[local function f() return 1 end
export local x = f()
local y = x
export function g() return y + x end
export local z = g()]=],
		[=[true | {g=function,x=1,z=2} (frozen)]=],
	},
	{
		[=[local x = 5
export local x = x + 1]=],
		[=[true | {x=6} (frozen)]=],
	},
	{
		[=[local export = {}
export.x = 1
return export.x]=],
		[=[true | 1]=],
	},
	{
		[=[local function f(x) return x end
export = f
local r = export("hi")
export = nil
return r]=],
		[=[true | hi]=],
	},
	{
		[=[export local x = 1
local co = coroutine.wrap(function() x = 2 end)
co()
export local seen = x]=],
		[=[true | {seen=2,x=2} (frozen)]=],
	},
	{
		[=[export local t = setmetatable({}, {__index = function(_, k) return k end})
export local hello = t.hello]=],
		[=[true | {hello=hello,t={}} (frozen)]=],
	},
	{
		[=[export local x = 1
local x = 2
x = 5
export local y = x]=],
		[=[true | {x=1,y=5} (frozen)]=],
	},
	{
		[=[local x = 2
export local x = 1
x = 5]=],
		[=[true | {x=5} (frozen)]=],
	},
	{
		[=[export local s = "x"
s ..= "y"
export local n = 5
n //= 2]=],
		[=[true | {n=2,s=xy} (frozen)]=],
	},
	{
		[=[export local x = 1
local f = function() return function() return x end end
x = 3
export local got = f()()]=],
		[=[true | {got=3,x=3} (frozen)]=],
	},
	{
		[=[export function f() return f end
export local same = f() == f]=],
		[=[true | {f=function,same=true} (frozen)]=],
	},
	{
		[=[export local x = 1
export function f() x += 1 return x end]=],
		[=[true | {f=function,x=1} (frozen)]=],
	},
	{
		[=[export local x = 1;
export local y = 2; export local z = x + y]=],
		[=[true | {x=1,y=2,z=3} (frozen)]=],
	},
	{
		[=[export local a: number, b: string = 1, "s"]=],
		[=[true | {a=1,b=s} (frozen)]=],
	},
	{
		[=[export type T = number
export local a: T = 1]=],
		[=[true | {a=1} (frozen)]=],
	},
	{
		[=[export type T = number
local x = 1]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[do export type T = number end
export type U = string]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[export type T = number
if false then return 1 end]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[export type T = number
return]=],
		[=[true]=],
	},
	{
		[=[export type T = number
local c = false
if c then return 1 end]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[local c = true
export type T = number
if c then return 1 end]=],
		[=[true | 1]=],
	},
	{
		[=[export type function F(t) return t end]=],
		[=[true]=],
	},
	{
		[=[do export type T = number end]=],
		[=[true]=],
	},
	{
		[=[local function f() export type T = number end
return 1]=],
		[=[true | 1]=],
	},
	{
		[=[type T = number]=],
		[=[true]=],
	},
	{
		[=[;]=],
		[=[load error: t:1: Expected identifier when parsing expression, got ';']=],
	},
	{
		[=[a=1;;]=],
		[=[load error: t:1: Expected identifier when parsing expression, got ';']=],
	},
	{
		[=[local x = 1; return x;]=],
		[=[true | 1]=],
	},
	{
		[=[local s = 0
for i = 1, 3 do s += i end;
return s;]=],
		[=[true | 6]=],
	},
	{
		[=[a=math.sin
(3)]=],
		[=[load error: t:2: Ambiguous syntax: this looks like an argument list for a function call, but could also be a start of new statement; use ';' to separate statements]=],
	},
	{
		[=[local a = print
(3)]=],
		[=[load error: t:2: Ambiguous syntax: this looks like an argument list for a function call, but could also be a start of new statement; use ';' to separate statements]=],
	},
	{
		[=[local o = {} o.m = print
o:m
(3)]=],
		[=[load error: t:3: Ambiguous syntax: this looks like an argument list for a function call, but could also be a start of new statement; use ';' to separate statements]=],
	},
	{
		[=[local function f(x) return x end
return f<<number>>
(1)]=],
		[=[load error: t:3: Ambiguous syntax: this looks like an argument list for a function call, but could also be a start of new statement; use ';' to separate statements]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local b = 2
until (function() return b end)() == 2
return n]=],
		[=[true | 1]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	const b = 2
until (function() return b end)() == 2
return n]=],
		[=[true | 1]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if true then continue end
	local b = 2
until (function() return b end)()
return n]=],
		[=[true | 1]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local b = {}
until (function() return b end)()
return n]=],
		[=[load error: t:6: Local b used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local b = 2
until b == 2
return n]=],
		[=[load error: t:6: Local b used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local b = 2
until (function() b = 2 return b end)() == 2
return n]=],
		[=[load error: t:6: Local b used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local b = 2
	b += 0
until (function() return b end)() == 2
return n]=],
		[=[load error: t:7: Local b used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local a, b = 1
	local c = `x{"y"}` .. "z"
	local d = if a then -a * 2 + #"ab" else n
	local e = not a and 1 or "q"
until (function() return function() return b == nil and c == "xyz" and d == 0 and e == "q" end end)()()
return n]=],
		[=[true | 1]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local b = 1 .. "b"
until (function() return b end)() == "1b"
return n]=],
		[=[load error: t:6: Local b used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local b = math.pi
until (function() return b end)() > 3
return n]=],
		[=[load error: t:6: Local b used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local b = select(2, 1, 2)
until (function() return b end)() == 2
return n]=],
		[=[load error: t:6: Local b used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local n = 0
repeat
	n += 1
	if n < 3 then continue end
	local a = n
	local b = a + 1
until (function() return b end)() > 3
return n]=],
		[=[load error: t:7: Local b used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[local function f(x) return x end
f<<number>>]=],
		[=[load error: t:2: Incomplete statement: expected assignment or a function call]=],
	},
	{
		[=[local t = {m = function() end}
t:m<<number>>]=],
		[=[load error: t:2: Expected '(', '{' or <string> when parsing function call, got <eof>]=],
	},
	{
		[=[local x, y = 1, 2
return x<<y]=],
		[=[load error: t:2: Expected '>' (to close '<' at column 10), got <eof>]=],
	},
	{
		[=[local f = function(x) return x end
local v = f<<number>>
return v]=],
		[=[true | function]=],
	},
	{
		[=[local fs = {}
local n = 0
repeat
	n += 1
	local v = n
	fs[n] = function() return v end
	if n < 3 then continue end
until (function() v = v + 100 return n >= 3 end)()
return fs[1](), fs[2](), fs[3]()]=],
		[=[true | 101 | 102 | 103]=],
	},
	{
		[=[local tries = 0
repeat
	tries += 1
	local value = nil
	local function write(n) value = n end
	continue
until (function() write(1) return value == 1 end)() or tries > 3
return tries]=],
		[=[true | 1]=],
	},
	{
		[=[local l1 = 1
local l2 = 2
local l3 = 3
local l4 = 4
local l5 = 5
local l6 = 6
local l7 = 7
local l8 = 8
local l9 = 9
local l10 = 10
local l11 = 11
local l12 = 12
local l13 = 13
local l14 = 14
local l15 = 15
local l16 = 16
local l17 = 17
local l18 = 18
local l19 = 19
local l20 = 20
local l21 = 21
local l22 = 22
local l23 = 23
local l24 = 24
local l25 = 25
local l26 = 26
local l27 = 27
local l28 = 28
local l29 = 29
local l30 = 30
local l31 = 31
local l32 = 32
local l33 = 33
local l34 = 34
local l35 = 35
local l36 = 36
local l37 = 37
local l38 = 38
local l39 = 39
local l40 = 40
local l41 = 41
local l42 = 42
local l43 = 43
local l44 = 44
local l45 = 45
local l46 = 46
local l47 = 47
local l48 = 48
local l49 = 49
local l50 = 50
local l51 = 51
local l52 = 52
local l53 = 53
local l54 = 54
local l55 = 55
local l56 = 56
local l57 = 57
local l58 = 58
local l59 = 59
local l60 = 60
local l61 = 61
local l62 = 62
local l63 = 63
local l64 = 64
local l65 = 65
local l66 = 66
local l67 = 67
local l68 = 68
local l69 = 69
local l70 = 70
local l71 = 71
local l72 = 72
local l73 = 73
local l74 = 74
local l75 = 75
local l76 = 76
local l77 = 77
local l78 = 78
local l79 = 79
local l80 = 80
local l81 = 81
local l82 = 82
local l83 = 83
local l84 = 84
local l85 = 85
local l86 = 86
local l87 = 87
local l88 = 88
local l89 = 89
local l90 = 90
local l91 = 91
local l92 = 92
local l93 = 93
local l94 = 94
local l95 = 95
local l96 = 96
local l97 = 97
local l98 = 98
local l99 = 99
local l100 = 100
local l101 = 101
local l102 = 102
local l103 = 103
local l104 = 104
local l105 = 105
local l106 = 106
local l107 = 107
local l108 = 108
local l109 = 109
local l110 = 110
local l111 = 111
local l112 = 112
local l113 = 113
local l114 = 114
local l115 = 115
local l116 = 116
local l117 = 117
local l118 = 118
local l119 = 119
local l120 = 120
local l121 = 121
local l122 = 122
local l123 = 123
local l124 = 124
local l125 = 125
local l126 = 126
local l127 = 127
local l128 = 128
local l129 = 129
local l130 = 130
local l131 = 131
local l132 = 132
local l133 = 133
local l134 = 134
local l135 = 135
local l136 = 136
local l137 = 137
local l138 = 138
local l139 = 139
local l140 = 140
local l141 = 141
local l142 = 142
local l143 = 143
local l144 = 144
local l145 = 145
local l146 = 146
local l147 = 147
local l148 = 148
local l149 = 149
local l150 = 150
local l151 = 151
local l152 = 152
local l153 = 153
local l154 = 154
local l155 = 155
local l156 = 156
local l157 = 157
local l158 = 158
local l159 = 159
local l160 = 160
local l161 = 161
local l162 = 162
local l163 = 163
local l164 = 164
local l165 = 165
local l166 = 166
local l167 = 167
local l168 = 168
local l169 = 169
local l170 = 170
local l171 = 171
local l172 = 172
local l173 = 173
local l174 = 174
local l175 = 175
local l176 = 176
local l177 = 177
local l178 = 178
local l179 = 179
local l180 = 180
local l181 = 181
local l182 = 182
local l183 = 183
local l184 = 184
local l185 = 185
local l186 = 186
local l187 = 187
local l188 = 188
local l189 = 189
local l190 = 190
local l191 = 191
local l192 = 192
local l193 = 193
local l194 = 194
local l195 = 195
local l196 = 196
local l197 = 197
local l198 = 198
local l199 = 199
local l200 = 200
local l201 = 201
local l202 = 202
local l203 = 203
local l204 = 204
local l205 = 205
local l206 = 206
local l207 = 207
local l208 = 208
local l209 = 209
local l210 = 210
local l211 = 211
local l212 = 212
local l213 = 213
local l214 = 214
local l215 = 215
local l216 = 216
local l217 = 217
local l218 = 218
local l219 = 219
local l220 = 220
local l221 = 221
local l222 = 222
local l223 = 223
local l224 = 224
local l225 = 225
local l226 = 226
local l227 = 227
local l228 = 228
local l229 = 229
local l230 = 230
local l231 = 231
local l232 = 232
local l233 = 233
local l234 = 234
local l235 = 235
local l236 = 236
local l237 = 237
local l238 = 238
local l239 = 239
local l240 = 240
local l241 = 241
local l242 = 242
local l243 = 243
local l244 = 244
local l245 = 245
local l246 = 246
local l247 = 247
local l248 = 248
local l249 = 249
local l250 = 250
if local v = l1 then if local w = l2 then if local z = l3 then if local q = l4 then if local r = l5 then if local s = l6 then return v + w + z + q + r + s end end end end end end]=],
		[=[true | 21]=],
	},
	{
		[=[local l1 = 1
local l2 = 2
local l3 = 3
local l4 = 4
local l5 = 5
local l6 = 6
local l7 = 7
local l8 = 8
local l9 = 9
local l10 = 10
local l11 = 11
local l12 = 12
local l13 = 13
local l14 = 14
local l15 = 15
local l16 = 16
local l17 = 17
local l18 = 18
local l19 = 19
local l20 = 20
local l21 = 21
local l22 = 22
local l23 = 23
local l24 = 24
local l25 = 25
local l26 = 26
local l27 = 27
local l28 = 28
local l29 = 29
local l30 = 30
local l31 = 31
local l32 = 32
local l33 = 33
local l34 = 34
local l35 = 35
local l36 = 36
local l37 = 37
local l38 = 38
local l39 = 39
local l40 = 40
local l41 = 41
local l42 = 42
local l43 = 43
local l44 = 44
local l45 = 45
local l46 = 46
local l47 = 47
local l48 = 48
local l49 = 49
local l50 = 50
local l51 = 51
local l52 = 52
local l53 = 53
local l54 = 54
local l55 = 55
local l56 = 56
local l57 = 57
local l58 = 58
local l59 = 59
local l60 = 60
local l61 = 61
local l62 = 62
local l63 = 63
local l64 = 64
local l65 = 65
local l66 = 66
local l67 = 67
local l68 = 68
local l69 = 69
local l70 = 70
local l71 = 71
local l72 = 72
local l73 = 73
local l74 = 74
local l75 = 75
local l76 = 76
local l77 = 77
local l78 = 78
local l79 = 79
local l80 = 80
local l81 = 81
local l82 = 82
local l83 = 83
local l84 = 84
local l85 = 85
local l86 = 86
local l87 = 87
local l88 = 88
local l89 = 89
local l90 = 90
local l91 = 91
local l92 = 92
local l93 = 93
local l94 = 94
local l95 = 95
local l96 = 96
local l97 = 97
local l98 = 98
local l99 = 99
local l100 = 100
local l101 = 101
local l102 = 102
local l103 = 103
local l104 = 104
local l105 = 105
local l106 = 106
local l107 = 107
local l108 = 108
local l109 = 109
local l110 = 110
local l111 = 111
local l112 = 112
local l113 = 113
local l114 = 114
local l115 = 115
local l116 = 116
local l117 = 117
local l118 = 118
local l119 = 119
local l120 = 120
local l121 = 121
local l122 = 122
local l123 = 123
local l124 = 124
local l125 = 125
local l126 = 126
local l127 = 127
local l128 = 128
local l129 = 129
local l130 = 130
local l131 = 131
local l132 = 132
local l133 = 133
local l134 = 134
local l135 = 135
local l136 = 136
local l137 = 137
local l138 = 138
local l139 = 139
local l140 = 140
local l141 = 141
local l142 = 142
local l143 = 143
local l144 = 144
local l145 = 145
local l146 = 146
local l147 = 147
local l148 = 148
local l149 = 149
local l150 = 150
local l151 = 151
local l152 = 152
local l153 = 153
local l154 = 154
local l155 = 155
local l156 = 156
local l157 = 157
local l158 = 158
local l159 = 159
local l160 = 160
local l161 = 161
local l162 = 162
local l163 = 163
local l164 = 164
local l165 = 165
local l166 = 166
local l167 = 167
local l168 = 168
local l169 = 169
local l170 = 170
local l171 = 171
local l172 = 172
local l173 = 173
local l174 = 174
local l175 = 175
local l176 = 176
local l177 = 177
local l178 = 178
local l179 = 179
local l180 = 180
local l181 = 181
local l182 = 182
local l183 = 183
local l184 = 184
local l185 = 185
local l186 = 186
local l187 = 187
local l188 = 188
local l189 = 189
local l190 = 190
local l191 = 191
local l192 = 192
local l193 = 193
local l194 = 194
local l195 = 195
local l196 = 196
local l197 = 197
local l198 = 198
local l199 = 199
local l200 = 200
local l201 = 201
local l202 = 202
local l203 = 203
local l204 = 204
local l205 = 205
local l206 = 206
local l207 = 207
local l208 = 208
local l209 = 209
local l210 = 210
local l211 = 211
local l212 = 212
local l213 = 213
local l214 = 214
local l215 = 215
local l216 = 216
local l217 = 217
local l218 = 218
local l219 = 219
local l220 = 220
local l221 = 221
local l222 = 222
local l223 = 223
local l224 = 224
local l225 = 225
local l226 = 226
local l227 = 227
local l228 = 228
local l229 = 229
local l230 = 230
local l231 = 231
local l232 = 232
local l233 = 233
local l234 = 234
local l235 = 235
local l236 = 236
local l237 = 237
local l238 = 238
local l239 = 239
local l240 = 240
local l241 = 241
local l242 = 242
local l243 = 243
local l244 = 244
local l245 = 245
local l246 = 246
local l247 = 247
local l248 = 248
local l249 = 249
local l250 = 250
do local v = l1 if v then do local w = l2 if w then return v + w + l250 end end end end]=],
		[=[true | 253]=],
	},
}
