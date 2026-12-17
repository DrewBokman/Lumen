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
	{
		[=[local t = {m = function(self) return 7, 8 end}
local a, b = t:m()
const c, d = t:m()
local s = 'abc'
local e, f = s:byte(1, 2)
local function g() return b, d, f end
return a, b, c, d, e, f, g()]=],
		[=[true | 7 | 8 | 7 | 8 | 97 | 98 | 8 | 8 | 98]=],
	},
	{
		[=[local t = {m = function(self) return 7, 8 end}
local a, b = t:m()
if local v = b then return v, b == nil, b .. '' else return 'else' end]=],
		[=[true | 8 | false | 8]=],
	},
	{
		[=[local s = "abc"
local n = 0
repeat
  n += 1
  if n < 2 then continue end
  local a, b = s:byte(1, 2)
until (function() return b end)() or n > 5
return n]=],
		[=[load error: t:7: Local b used in the repeat..until condition is undefined because continue statement on line 5 jumps over it]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if 1 == 2 then continue end
  local done = i >= 3
until done
return i]=],
		[=[true | 3]=],
	},
	{
		[=[local MODE = 1
local i = 0
repeat
  i += 1
  if MODE == 2 then continue end
  if not (1 < 2) then continue end
  if 1 ~= 1 then continue end
  if nil == false then continue end
  if #"ab" == 2 then else continue end
  local done = i >= 3
until done
return i]=],
		[=[true | 3]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if local v = 1 == 2 then continue end
  local done = i >= 3
until done
return i]=],
		[=[true | 3]=],
	},
	{
		[=[local i = 0
repeat
  i += 1
  if "a" < "b" then continue end
  local done = i >= 3
until done
return i]=],
		[=[load error: t:6: Local done used in the repeat..until condition is undefined because continue statement on line 4 jumps over it]=],
	},
	{
		[=[export type T = number
if 1 == 2 then return end]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[export type T = number
if 1 < 2 then else return end]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[export type T = number
if "a" .. "b" == "ab" then else return end]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[local x = 1
export type T = number
if x == 2 then return 1 end]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[export type T = number
if 0/0 == 0/0 then return end]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[export type T = number
if 2^53 == 2^53 + 1 then else return end]=],
		[=[true | {} (frozen)]=],
	},
	{
		[=[export type T = number
if "a" < "b" then return 5 end]=],
		[=[true | 5]=],
	},
	{
		[=[export function f0() return 0 end export function f1() return 1 end export function f2() return 2 end export function f3() return 3 end export function f4() return 4 end export function f5() return 5 end export function f6() return 6 end export function f7() return 7 end export function f8() return 8 end export function f9() return 9 end
export function f10() return 10 end export function f11() return 11 end export function f12() return 12 end export function f13() return 13 end export function f14() return 14 end export function f15() return 15 end export function f16() return 16 end export function f17() return 17 end export function f18() return 18 end export function f19() return 19 end
export function f20() return 20 end export function f21() return 21 end export function f22() return 22 end export function f23() return 23 end export function f24() return 24 end export function f25() return 25 end export function f26() return 26 end export function f27() return 27 end export function f28() return 28 end export function f29() return 29 end
export function f30() return 30 end export function f31() return 31 end export function f32() return 32 end export function f33() return 33 end export function f34() return 34 end export function f35() return 35 end export function f36() return 36 end export function f37() return 37 end export function f38() return 38 end export function f39() return 39 end
export function f40() return 40 end export function f41() return 41 end export function f42() return 42 end export function f43() return 43 end export function f44() return 44 end export function f45() return 45 end export function f46() return 46 end export function f47() return 47 end export function f48() return 48 end export function f49() return 49 end
export function f50() return 50 end export function f51() return 51 end export function f52() return 52 end export function f53() return 53 end export function f54() return 54 end export function f55() return 55 end export function f56() return 56 end export function f57() return 57 end export function f58() return 58 end export function f59() return 59 end
export function f60() return 60 end export function f61() return 61 end export function f62() return 62 end export function f63() return 63 end export function f64() return 64 end export function f65() return 65 end export function f66() return 66 end export function f67() return 67 end export function f68() return 68 end export function f69() return 69 end
export function f70() return 70 end export function f71() return 71 end export function f72() return 72 end export function f73() return 73 end export function f74() return 74 end export function f75() return 75 end export function f76() return 76 end export function f77() return 77 end export function f78() return 78 end export function f79() return 79 end
export function f80() return 80 end export function f81() return 81 end export function f82() return 82 end export function f83() return 83 end export function f84() return 84 end export function f85() return 85 end export function f86() return 86 end export function f87() return 87 end export function f88() return 88 end export function f89() return 89 end
export function f90() return 90 end export function f91() return 91 end export function f92() return 92 end export function f93() return 93 end export function f94() return 94 end export function f95() return 95 end export function f96() return 96 end export function f97() return 97 end export function f98() return 98 end export function f99() return 99 end
export function f100() return 100 end export function f101() return 101 end export function f102() return 102 end export function f103() return 103 end export function f104() return 104 end export function f105() return 105 end export function f106() return 106 end export function f107() return 107 end export function f108() return 108 end export function f109() return 109 end
export function f110() return 110 end export function f111() return 111 end export function f112() return 112 end export function f113() return 113 end export function f114() return 114 end export function f115() return 115 end export function f116() return 116 end export function f117() return 117 end export function f118() return 118 end export function f119() return 119 end
export function f120() return 120 end export function f121() return 121 end export function f122() return 122 end export function f123() return 123 end export function f124() return 124 end export function f125() return 125 end export function f126() return 126 end export function f127() return 127 end export function f128() return 128 end export function f129() return 129 end
export function f130() return 130 end export function f131() return 131 end export function f132() return 132 end export function f133() return 133 end export function f134() return 134 end export function f135() return 135 end export function f136() return 136 end export function f137() return 137 end export function f138() return 138 end export function f139() return 139 end
export function f140() return 140 end export function f141() return 141 end export function f142() return 142 end export function f143() return 143 end export function f144() return 144 end export function f145() return 145 end export function f146() return 146 end export function f147() return 147 end export function f148() return 148 end export function f149() return 149 end
export function f150() return 150 end export function f151() return 151 end export function f152() return 152 end export function f153() return 153 end export function f154() return 154 end export function f155() return 155 end export function f156() return 156 end export function f157() return 157 end export function f158() return 158 end export function f159() return 159 end
export function f160() return 160 end export function f161() return 161 end export function f162() return 162 end export function f163() return 163 end export function f164() return 164 end export function f165() return 165 end export function f166() return 166 end export function f167() return 167 end export function f168() return 168 end export function f169() return 169 end
export function f170() return 170 end export function f171() return 171 end export function f172() return 172 end export function f173() return 173 end export function f174() return 174 end export function f175() return 175 end export function f176() return 176 end export function f177() return 177 end export function f178() return 178 end export function f179() return 179 end
export function f180() return 180 end export function f181() return 181 end export function f182() return 182 end export function f183() return 183 end export function f184() return 184 end export function f185() return 185 end export function f186() return 186 end export function f187() return 187 end export function f188() return 188 end export function f189() return 189 end
export function f190() return 190 end export function f191() return 191 end export function f192() return 192 end export function f193() return 193 end export function f194() return 194 end export function f195() return 195 end export function f196() return 196 end export function f197() return 197 end export function f198() return 198 end export function f199() return 199 end]=],
		[=[load error: t:1: Out of local registers when trying to allocate __EXP: exceeded limit 200]=],
	},
	{
		[=[export function f0() return 0 end export function f1() return 1 end export function f2() return 2 end export function f3() return 3 end export function f4() return 4 end export function f5() return 5 end export function f6() return 6 end export function f7() return 7 end export function f8() return 8 end export function f9() return 9 end
export function f10() return 10 end export function f11() return 11 end export function f12() return 12 end export function f13() return 13 end export function f14() return 14 end export function f15() return 15 end export function f16() return 16 end export function f17() return 17 end export function f18() return 18 end export function f19() return 19 end
export function f20() return 20 end export function f21() return 21 end export function f22() return 22 end export function f23() return 23 end export function f24() return 24 end export function f25() return 25 end export function f26() return 26 end export function f27() return 27 end export function f28() return 28 end export function f29() return 29 end
export function f30() return 30 end export function f31() return 31 end export function f32() return 32 end export function f33() return 33 end export function f34() return 34 end export function f35() return 35 end export function f36() return 36 end export function f37() return 37 end export function f38() return 38 end export function f39() return 39 end
export function f40() return 40 end export function f41() return 41 end export function f42() return 42 end export function f43() return 43 end export function f44() return 44 end export function f45() return 45 end export function f46() return 46 end export function f47() return 47 end export function f48() return 48 end export function f49() return 49 end
export function f50() return 50 end export function f51() return 51 end export function f52() return 52 end export function f53() return 53 end export function f54() return 54 end export function f55() return 55 end export function f56() return 56 end export function f57() return 57 end export function f58() return 58 end export function f59() return 59 end
export function f60() return 60 end export function f61() return 61 end export function f62() return 62 end export function f63() return 63 end export function f64() return 64 end export function f65() return 65 end export function f66() return 66 end export function f67() return 67 end export function f68() return 68 end export function f69() return 69 end
export function f70() return 70 end export function f71() return 71 end export function f72() return 72 end export function f73() return 73 end export function f74() return 74 end export function f75() return 75 end export function f76() return 76 end export function f77() return 77 end export function f78() return 78 end export function f79() return 79 end
export function f80() return 80 end export function f81() return 81 end export function f82() return 82 end export function f83() return 83 end export function f84() return 84 end export function f85() return 85 end export function f86() return 86 end export function f87() return 87 end export function f88() return 88 end export function f89() return 89 end
export function f90() return 90 end export function f91() return 91 end export function f92() return 92 end export function f93() return 93 end export function f94() return 94 end export function f95() return 95 end export function f96() return 96 end export function f97() return 97 end export function f98() return 98 end export function f99() return 99 end
export function f100() return 100 end export function f101() return 101 end export function f102() return 102 end export function f103() return 103 end export function f104() return 104 end export function f105() return 105 end export function f106() return 106 end export function f107() return 107 end export function f108() return 108 end export function f109() return 109 end
export function f110() return 110 end export function f111() return 111 end export function f112() return 112 end export function f113() return 113 end export function f114() return 114 end export function f115() return 115 end export function f116() return 116 end export function f117() return 117 end export function f118() return 118 end export function f119() return 119 end
export function f120() return 120 end export function f121() return 121 end export function f122() return 122 end export function f123() return 123 end export function f124() return 124 end export function f125() return 125 end export function f126() return 126 end export function f127() return 127 end export function f128() return 128 end export function f129() return 129 end
export function f130() return 130 end export function f131() return 131 end export function f132() return 132 end export function f133() return 133 end export function f134() return 134 end export function f135() return 135 end export function f136() return 136 end export function f137() return 137 end export function f138() return 138 end export function f139() return 139 end
export function f140() return 140 end export function f141() return 141 end export function f142() return 142 end export function f143() return 143 end export function f144() return 144 end export function f145() return 145 end export function f146() return 146 end export function f147() return 147 end export function f148() return 148 end export function f149() return 149 end
export function f150() return 150 end export function f151() return 151 end export function f152() return 152 end export function f153() return 153 end export function f154() return 154 end export function f155() return 155 end export function f156() return 156 end export function f157() return 157 end export function f158() return 158 end export function f159() return 159 end
export function f160() return 160 end export function f161() return 161 end export function f162() return 162 end export function f163() return 163 end export function f164() return 164 end export function f165() return 165 end export function f166() return 166 end export function f167() return 167 end export function f168() return 168 end export function f169() return 169 end
export function f170() return 170 end export function f171() return 171 end export function f172() return 172 end export function f173() return 173 end export function f174() return 174 end export function f175() return 175 end export function f176() return 176 end export function f177() return 177 end export function f178() return 178 end export function f179() return 179 end
export function f180() return 180 end export function f181() return 181 end export function f182() return 182 end export function f183() return 183 end export function f184() return 184 end export function f185() return 185 end export function f186() return 186 end export function f187() return 187 end export function f188() return 188 end export function f189() return 189 end
export function f190() return 190 end export function f191() return 191 end export function f192() return 192 end export function f193() return 193 end export function f194() return 194 end export function f195() return 195 end export function f196() return 196 end export function f197() return 197 end export function f198() return 198 end export function f199() return 199 end
export function f200() return 200 end]=],
		[=[load error: t:21: Out of local registers when trying to allocate f200: exceeded limit 200]=],
	},
	{
		[=[export local v0 = 0 export local v1 = 1 export local v2 = 2 export local v3 = 3 export local v4 = 4 export local v5 = 5 export local v6 = 6 export local v7 = 7 export local v8 = 8 export local v9 = 9
export local v10 = 10 export local v11 = 11 export local v12 = 12 export local v13 = 13 export local v14 = 14 export local v15 = 15 export local v16 = 16 export local v17 = 17 export local v18 = 18 export local v19 = 19
export local v20 = 20 export local v21 = 21 export local v22 = 22 export local v23 = 23 export local v24 = 24 export local v25 = 25 export local v26 = 26 export local v27 = 27 export local v28 = 28 export local v29 = 29
export local v30 = 30 export local v31 = 31 export local v32 = 32 export local v33 = 33 export local v34 = 34 export local v35 = 35 export local v36 = 36 export local v37 = 37 export local v38 = 38 export local v39 = 39
export local v40 = 40 export local v41 = 41 export local v42 = 42 export local v43 = 43 export local v44 = 44 export local v45 = 45 export local v46 = 46 export local v47 = 47 export local v48 = 48 export local v49 = 49
export local v50 = 50 export local v51 = 51 export local v52 = 52 export local v53 = 53 export local v54 = 54 export local v55 = 55 export local v56 = 56 export local v57 = 57 export local v58 = 58 export local v59 = 59
export local v60 = 60 export local v61 = 61 export local v62 = 62 export local v63 = 63 export local v64 = 64 export local v65 = 65 export local v66 = 66 export local v67 = 67 export local v68 = 68 export local v69 = 69
export local v70 = 70 export local v71 = 71 export local v72 = 72 export local v73 = 73 export local v74 = 74 export local v75 = 75 export local v76 = 76 export local v77 = 77 export local v78 = 78 export local v79 = 79
export local v80 = 80 export local v81 = 81 export local v82 = 82 export local v83 = 83 export local v84 = 84 export local v85 = 85 export local v86 = 86 export local v87 = 87 export local v88 = 88 export local v89 = 89
export local v90 = 90 export local v91 = 91 export local v92 = 92 export local v93 = 93 export local v94 = 94 export local v95 = 95 export local v96 = 96 export local v97 = 97 export local v98 = 98 export local v99 = 99
export local v100 = 100 export local v101 = 101 export local v102 = 102 export local v103 = 103 export local v104 = 104 export local v105 = 105 export local v106 = 106 export local v107 = 107 export local v108 = 108 export local v109 = 109
export local v110 = 110 export local v111 = 111 export local v112 = 112 export local v113 = 113 export local v114 = 114 export local v115 = 115 export local v116 = 116 export local v117 = 117 export local v118 = 118 export local v119 = 119
export local v120 = 120 export local v121 = 121 export local v122 = 122 export local v123 = 123 export local v124 = 124 export local v125 = 125 export local v126 = 126 export local v127 = 127 export local v128 = 128 export local v129 = 129
export local v130 = 130 export local v131 = 131 export local v132 = 132 export local v133 = 133 export local v134 = 134 export local v135 = 135 export local v136 = 136 export local v137 = 137 export local v138 = 138 export local v139 = 139
export local v140 = 140 export local v141 = 141 export local v142 = 142 export local v143 = 143 export local v144 = 144 export local v145 = 145 export local v146 = 146 export local v147 = 147 export local v148 = 148 export local v149 = 149
export local v150 = 150 export local v151 = 151 export local v152 = 152 export local v153 = 153 export local v154 = 154 export local v155 = 155 export local v156 = 156 export local v157 = 157 export local v158 = 158 export local v159 = 159
export local v160 = 160 export local v161 = 161 export local v162 = 162 export local v163 = 163 export local v164 = 164 export local v165 = 165 export local v166 = 166 export local v167 = 167 export local v168 = 168 export local v169 = 169
export local v170 = 170 export local v171 = 171 export local v172 = 172 export local v173 = 173 export local v174 = 174 export local v175 = 175 export local v176 = 176 export local v177 = 177 export local v178 = 178 export local v179 = 179
export local v180 = 180 export local v181 = 181 export local v182 = 182 export local v183 = 183 export local v184 = 184 export local v185 = 185 export local v186 = 186 export local v187 = 187 export local v188 = 188 export local v189 = 189
export local v190 = 190 export local v191 = 191 export local v192 = 192 export local v193 = 193 export local v194 = 194 export local v195 = 195 export local v196 = 196 export local v197 = 197 export local v198 = 198 export local v199 = 199
export local v200 = 200 export local v201 = 201 export local v202 = 202 export local v203 = 203 export local v204 = 204 export local v205 = 205 export local v206 = 206 export local v207 = 207 export local v208 = 208 export local v209 = 209
export local v210 = 210 export local v211 = 211 export local v212 = 212 export local v213 = 213 export local v214 = 214 export local v215 = 215 export local v216 = 216 export local v217 = 217 export local v218 = 218 export local v219 = 219
export local v220 = 220 export local v221 = 221 export local v222 = 222 export local v223 = 223 export local v224 = 224 export local v225 = 225 export local v226 = 226 export local v227 = 227 export local v228 = 228 export local v229 = 229
export local v230 = 230 export local v231 = 231 export local v232 = 232 export local v233 = 233 export local v234 = 234 export local v235 = 235 export local v236 = 236 export local v237 = 237 export local v238 = 238 export local v239 = 239
export local v240 = 240 export local v241 = 241 export local v242 = 242 export local v243 = 243 export local v244 = 244 export local v245 = 245 export local v246 = 246 export local v247 = 247 export local v248 = 248 export local v249 = 249
export local v250 = 250 export local v251 = 251 export local v252 = 252 export local v253 = 253]=],
		[=[load error: t:1: Out of registers when trying to allocate 2 registers: exceeded limit 255]=],
	},
	{
		[=[export local v0 = 0 export local v1 = 1 export local v2 = 2 export local v3 = 3 export local v4 = 4 export local v5 = 5 export local v6 = 6 export local v7 = 7 export local v8 = 8 export local v9 = 9
export local v10 = 10 export local v11 = 11 export local v12 = 12 export local v13 = 13 export local v14 = 14 export local v15 = 15 export local v16 = 16 export local v17 = 17 export local v18 = 18 export local v19 = 19
export local v20 = 20 export local v21 = 21 export local v22 = 22 export local v23 = 23 export local v24 = 24 export local v25 = 25 export local v26 = 26 export local v27 = 27 export local v28 = 28 export local v29 = 29
export local v30 = 30 export local v31 = 31 export local v32 = 32 export local v33 = 33 export local v34 = 34 export local v35 = 35 export local v36 = 36 export local v37 = 37 export local v38 = 38 export local v39 = 39
export local v40 = 40 export local v41 = 41 export local v42 = 42 export local v43 = 43 export local v44 = 44 export local v45 = 45 export local v46 = 46 export local v47 = 47 export local v48 = 48 export local v49 = 49
export local v50 = 50 export local v51 = 51 export local v52 = 52 export local v53 = 53 export local v54 = 54 export local v55 = 55 export local v56 = 56 export local v57 = 57 export local v58 = 58 export local v59 = 59
export local v60 = 60 export local v61 = 61 export local v62 = 62 export local v63 = 63 export local v64 = 64 export local v65 = 65 export local v66 = 66 export local v67 = 67 export local v68 = 68 export local v69 = 69
export local v70 = 70 export local v71 = 71 export local v72 = 72 export local v73 = 73 export local v74 = 74 export local v75 = 75 export local v76 = 76 export local v77 = 77 export local v78 = 78 export local v79 = 79
export local v80 = 80 export local v81 = 81 export local v82 = 82 export local v83 = 83 export local v84 = 84 export local v85 = 85 export local v86 = 86 export local v87 = 87 export local v88 = 88 export local v89 = 89
export local v90 = 90 export local v91 = 91 export local v92 = 92 export local v93 = 93 export local v94 = 94 export local v95 = 95 export local v96 = 96 export local v97 = 97 export local v98 = 98 export local v99 = 99
export local v100 = 100 export local v101 = 101 export local v102 = 102 export local v103 = 103 export local v104 = 104 export local v105 = 105 export local v106 = 106 export local v107 = 107 export local v108 = 108 export local v109 = 109
export local v110 = 110 export local v111 = 111 export local v112 = 112 export local v113 = 113 export local v114 = 114 export local v115 = 115 export local v116 = 116 export local v117 = 117 export local v118 = 118 export local v119 = 119
export local v120 = 120 export local v121 = 121 export local v122 = 122 export local v123 = 123 export local v124 = 124 export local v125 = 125 export local v126 = 126 export local v127 = 127 export local v128 = 128 export local v129 = 129
export local v130 = 130 export local v131 = 131 export local v132 = 132 export local v133 = 133 export local v134 = 134 export local v135 = 135 export local v136 = 136 export local v137 = 137 export local v138 = 138 export local v139 = 139
export local v140 = 140 export local v141 = 141 export local v142 = 142 export local v143 = 143 export local v144 = 144 export local v145 = 145 export local v146 = 146 export local v147 = 147 export local v148 = 148 export local v149 = 149
export local v150 = 150 export local v151 = 151 export local v152 = 152 export local v153 = 153 export local v154 = 154 export local v155 = 155 export local v156 = 156 export local v157 = 157 export local v158 = 158 export local v159 = 159
export local v160 = 160 export local v161 = 161 export local v162 = 162 export local v163 = 163 export local v164 = 164 export local v165 = 165 export local v166 = 166 export local v167 = 167 export local v168 = 168 export local v169 = 169
export local v170 = 170 export local v171 = 171 export local v172 = 172 export local v173 = 173 export local v174 = 174 export local v175 = 175 export local v176 = 176 export local v177 = 177 export local v178 = 178 export local v179 = 179
export local v180 = 180 export local v181 = 181 export local v182 = 182 export local v183 = 183 export local v184 = 184 export local v185 = 185 export local v186 = 186 export local v187 = 187 export local v188 = 188 export local v189 = 189
export local v190 = 190 export local v191 = 191 export local v192 = 192 export local v193 = 193 export local v194 = 194 export local v195 = 195 export local v196 = 196 export local v197 = 197 export local v198 = 198 export local v199 = 199
export local v200 = 200 export local v201 = 201 export local v202 = 202 export local v203 = 203 export local v204 = 204 export local v205 = 205 export local v206 = 206 export local v207 = 207 export local v208 = 208 export local v209 = 209
export local v210 = 210 export local v211 = 211 export local v212 = 212 export local v213 = 213 export local v214 = 214 export local v215 = 215 export local v216 = 216 export local v217 = 217 export local v218 = 218 export local v219 = 219
export local v220 = 220 export local v221 = 221 export local v222 = 222 export local v223 = 223 export local v224 = 224 export local v225 = 225 export local v226 = 226 export local v227 = 227 export local v228 = 228 export local v229 = 229
export local v230 = 230 export local v231 = 231 export local v232 = 232 export local v233 = 233 export local v234 = 234 export local v235 = 235 export local v236 = 236 export local v237 = 237 export local v238 = 238 export local v239 = 239
export local v240 = 240 export local v241 = 241 export local v242 = 242 export local v243 = 243 export local v244 = 244 export local v245 = 245 export local v246 = 246 export local v247 = 247 export local v248 = 248 export local v249 = 249
export local v250 = 250 export local v251 = 251 export local v252 = 252 export local v253 = 253 export local v254 = 254]=],
		[=[load error: t:26: Out of registers when trying to allocate 1 registers: exceeded limit 255]=],
	},
	{
		[=[export const c0 = 0 export const c1 = 1 export const c2 = 2 export const c3 = 3 export const c4 = 4 export const c5 = 5 export const c6 = 6 export const c7 = 7 export const c8 = 8 export const c9 = 9
export const c10 = 10 export const c11 = 11 export const c12 = 12 export const c13 = 13 export const c14 = 14 export const c15 = 15 export const c16 = 16 export const c17 = 17 export const c18 = 18 export const c19 = 19
export const c20 = 20 export const c21 = 21 export const c22 = 22 export const c23 = 23 export const c24 = 24 export const c25 = 25 export const c26 = 26 export const c27 = 27 export const c28 = 28 export const c29 = 29
export const c30 = 30 export const c31 = 31 export const c32 = 32 export const c33 = 33 export const c34 = 34 export const c35 = 35 export const c36 = 36 export const c37 = 37 export const c38 = 38 export const c39 = 39
export const c40 = 40 export const c41 = 41 export const c42 = 42 export const c43 = 43 export const c44 = 44 export const c45 = 45 export const c46 = 46 export const c47 = 47 export const c48 = 48 export const c49 = 49
export const c50 = 50 export const c51 = 51 export const c52 = 52 export const c53 = 53 export const c54 = 54 export const c55 = 55 export const c56 = 56 export const c57 = 57 export const c58 = 58 export const c59 = 59
export const c60 = 60 export const c61 = 61 export const c62 = 62 export const c63 = 63 export const c64 = 64 export const c65 = 65 export const c66 = 66 export const c67 = 67 export const c68 = 68 export const c69 = 69
export const c70 = 70 export const c71 = 71 export const c72 = 72 export const c73 = 73 export const c74 = 74 export const c75 = 75 export const c76 = 76 export const c77 = 77 export const c78 = 78 export const c79 = 79
export const c80 = 80 export const c81 = 81 export const c82 = 82 export const c83 = 83 export const c84 = 84 export const c85 = 85 export const c86 = 86 export const c87 = 87 export const c88 = 88 export const c89 = 89
export const c90 = 90 export const c91 = 91 export const c92 = 92 export const c93 = 93 export const c94 = 94 export const c95 = 95 export const c96 = 96 export const c97 = 97 export const c98 = 98 export const c99 = 99
export const c100 = 100 export const c101 = 101 export const c102 = 102 export const c103 = 103 export const c104 = 104 export const c105 = 105 export const c106 = 106 export const c107 = 107 export const c108 = 108 export const c109 = 109
export const c110 = 110 export const c111 = 111 export const c112 = 112 export const c113 = 113 export const c114 = 114 export const c115 = 115 export const c116 = 116 export const c117 = 117 export const c118 = 118 export const c119 = 119
export const c120 = 120 export const c121 = 121 export const c122 = 122 export const c123 = 123 export const c124 = 124 export const c125 = 125 export const c126 = 126 export const c127 = 127 export const c128 = 128 export const c129 = 129
export const c130 = 130 export const c131 = 131 export const c132 = 132 export const c133 = 133 export const c134 = 134 export const c135 = 135 export const c136 = 136 export const c137 = 137 export const c138 = 138 export const c139 = 139
export const c140 = 140 export const c141 = 141 export const c142 = 142 export const c143 = 143 export const c144 = 144 export const c145 = 145 export const c146 = 146 export const c147 = 147 export const c148 = 148 export const c149 = 149
export const c150 = 150 export const c151 = 151 export const c152 = 152 export const c153 = 153 export const c154 = 154 export const c155 = 155 export const c156 = 156 export const c157 = 157 export const c158 = 158 export const c159 = 159
export const c160 = 160 export const c161 = 161 export const c162 = 162 export const c163 = 163 export const c164 = 164 export const c165 = 165 export const c166 = 166 export const c167 = 167 export const c168 = 168 export const c169 = 169
export const c170 = 170 export const c171 = 171 export const c172 = 172 export const c173 = 173 export const c174 = 174 export const c175 = 175 export const c176 = 176 export const c177 = 177 export const c178 = 178 export const c179 = 179
export const c180 = 180 export const c181 = 181 export const c182 = 182 export const c183 = 183 export const c184 = 184 export const c185 = 185 export const c186 = 186 export const c187 = 187 export const c188 = 188 export const c189 = 189
export const c190 = 190 export const c191 = 191 export const c192 = 192 export const c193 = 193 export const c194 = 194 export const c195 = 195 export const c196 = 196 export const c197 = 197 export const c198 = 198 export const c199 = 199
export const c200 = 200 export const c201 = 201 export const c202 = 202 export const c203 = 203 export const c204 = 204 export const c205 = 205 export const c206 = 206 export const c207 = 207 export const c208 = 208 export const c209 = 209
export const c210 = 210 export const c211 = 211 export const c212 = 212 export const c213 = 213 export const c214 = 214 export const c215 = 215 export const c216 = 216 export const c217 = 217 export const c218 = 218 export const c219 = 219
export const c220 = 220 export const c221 = 221 export const c222 = 222 export const c223 = 223 export const c224 = 224 export const c225 = 225 export const c226 = 226 export const c227 = 227 export const c228 = 228 export const c229 = 229
export const c230 = 230 export const c231 = 231 export const c232 = 232 export const c233 = 233 export const c234 = 234 export const c235 = 235 export const c236 = 236 export const c237 = 237 export const c238 = 238 export const c239 = 239
export const c240 = 240 export const c241 = 241 export const c242 = 242 export const c243 = 243 export const c244 = 244 export const c245 = 245 export const c246 = 246 export const c247 = 247 export const c248 = 248 export const c249 = 249
export const c250 = 250 export const c251 = 251 export const c252 = 252 export const c253 = 253 export const c254 = 254]=],
		[=[load error: t:26: Out of registers when trying to allocate 1 registers: exceeded limit 255]=],
	},
	{
		[=[export function f0() return 0 end export function f1() return 1 end export function f2() return 2 end export function f3() return 3 end export function f4() return 4 end export function f5() return 5 end export function f6() return 6 end export function f7() return 7 end export function f8() return 8 end export function f9() return 9 end
export function f10() return 10 end export function f11() return 11 end export function f12() return 12 end export function f13() return 13 end export function f14() return 14 end export function f15() return 15 end export function f16() return 16 end export function f17() return 17 end export function f18() return 18 end export function f19() return 19 end
export function f20() return 20 end export function f21() return 21 end export function f22() return 22 end export function f23() return 23 end export function f24() return 24 end export function f25() return 25 end export function f26() return 26 end export function f27() return 27 end export function f28() return 28 end export function f29() return 29 end
export function f30() return 30 end export function f31() return 31 end export function f32() return 32 end export function f33() return 33 end export function f34() return 34 end export function f35() return 35 end export function f36() return 36 end export function f37() return 37 end export function f38() return 38 end export function f39() return 39 end
export function f40() return 40 end export function f41() return 41 end export function f42() return 42 end export function f43() return 43 end export function f44() return 44 end export function f45() return 45 end export function f46() return 46 end export function f47() return 47 end export function f48() return 48 end export function f49() return 49 end
export function f50() return 50 end export function f51() return 51 end export function f52() return 52 end export function f53() return 53 end export function f54() return 54 end export function f55() return 55 end export function f56() return 56 end export function f57() return 57 end export function f58() return 58 end export function f59() return 59 end
export function f60() return 60 end export function f61() return 61 end export function f62() return 62 end export function f63() return 63 end export function f64() return 64 end export function f65() return 65 end export function f66() return 66 end export function f67() return 67 end export function f68() return 68 end export function f69() return 69 end
export function f70() return 70 end export function f71() return 71 end export function f72() return 72 end export function f73() return 73 end export function f74() return 74 end export function f75() return 75 end export function f76() return 76 end export function f77() return 77 end export function f78() return 78 end export function f79() return 79 end
export function f80() return 80 end export function f81() return 81 end export function f82() return 82 end export function f83() return 83 end export function f84() return 84 end export function f85() return 85 end export function f86() return 86 end export function f87() return 87 end export function f88() return 88 end export function f89() return 89 end
export function f90() return 90 end export function f91() return 91 end export function f92() return 92 end export function f93() return 93 end export function f94() return 94 end export function f95() return 95 end export function f96() return 96 end export function f97() return 97 end export function f98() return 98 end export function f99() return 99 end
export local v0 = 0 export local v1 = 1 export local v2 = 2 export local v3 = 3 export local v4 = 4 export local v5 = 5 export local v6 = 6 export local v7 = 7 export local v8 = 8 export local v9 = 9
export local v10 = 10 export local v11 = 11 export local v12 = 12 export local v13 = 13 export local v14 = 14 export local v15 = 15 export local v16 = 16 export local v17 = 17 export local v18 = 18 export local v19 = 19
export local v20 = 20 export local v21 = 21 export local v22 = 22 export local v23 = 23 export local v24 = 24 export local v25 = 25 export local v26 = 26 export local v27 = 27 export local v28 = 28 export local v29 = 29
export local v30 = 30 export local v31 = 31 export local v32 = 32 export local v33 = 33 export local v34 = 34 export local v35 = 35 export local v36 = 36 export local v37 = 37 export local v38 = 38 export local v39 = 39
export local v40 = 40 export local v41 = 41 export local v42 = 42 export local v43 = 43 export local v44 = 44 export local v45 = 45 export local v46 = 46 export local v47 = 47 export local v48 = 48 export local v49 = 49
export local v50 = 50 export local v51 = 51 export local v52 = 52 export local v53 = 53 export local v54 = 54 export local v55 = 55 export local v56 = 56 export local v57 = 57 export local v58 = 58 export local v59 = 59
export local v60 = 60 export local v61 = 61 export local v62 = 62 export local v63 = 63 export local v64 = 64 export local v65 = 65 export local v66 = 66 export local v67 = 67 export local v68 = 68 export local v69 = 69
export local v70 = 70 export local v71 = 71 export local v72 = 72 export local v73 = 73 export local v74 = 74 export local v75 = 75 export local v76 = 76 export local v77 = 77 export local v78 = 78 export local v79 = 79
export local v80 = 80 export local v81 = 81 export local v82 = 82 export local v83 = 83 export local v84 = 84 export local v85 = 85 export local v86 = 86 export local v87 = 87 export local v88 = 88 export local v89 = 89
export local v90 = 90 export local v91 = 91 export local v92 = 92 export local v93 = 93 export local v94 = 94 export local v95 = 95 export local v96 = 96 export local v97 = 97 export local v98 = 98 export local v99 = 99
export local v100 = 100 export local v101 = 101 export local v102 = 102 export local v103 = 103 export local v104 = 104 export local v105 = 105 export local v106 = 106 export local v107 = 107 export local v108 = 108 export local v109 = 109
export local v110 = 110 export local v111 = 111 export local v112 = 112 export local v113 = 113 export local v114 = 114 export local v115 = 115 export local v116 = 116 export local v117 = 117 export local v118 = 118 export local v119 = 119
export local v120 = 120 export local v121 = 121 export local v122 = 122 export local v123 = 123 export local v124 = 124 export local v125 = 125 export local v126 = 126 export local v127 = 127 export local v128 = 128 export local v129 = 129
export local v130 = 130 export local v131 = 131 export local v132 = 132 export local v133 = 133 export local v134 = 134 export local v135 = 135 export local v136 = 136 export local v137 = 137 export local v138 = 138 export local v139 = 139
export local v140 = 140 export local v141 = 141 export local v142 = 142 export local v143 = 143 export local v144 = 144 export local v145 = 145 export local v146 = 146 export local v147 = 147 export local v148 = 148 export local v149 = 149
export local v150 = 150 export local v151 = 151 export local v152 = 152 export local v153 = 153]=],
		[=[load error: t:1: Out of registers when trying to allocate 2 registers: exceeded limit 255]=],
	},
	{
		[=[for const i = 1, 2 do end]=],
		[=[load error: t:1: Expected 'in' when parsing for loop, got 'i']=],
	},
	{
		[=[const local = 1]=],
		[=[load error: t:1: Expected identifier when parsing variable name, got 'local']=],
	},
	{
		[=[const x, = 1]=],
		[=[load error: t:1: Expected identifier when parsing variable name, got '=']=],
	},
	{
		[=[const function a.b() end]=],
		[=[load error: t:1: Expected '(' when parsing function, got '.']=],
	},
	{
		[=[export function a.b() end]=],
		[=[load error: t:1: Expected '(' when parsing function, got '.']=],
	},
	{
		[=[export local]=],
		[=[load error: t:1: Expected identifier when parsing variable name, got <eof>]=],
	},
	{
		[=[if local 1 = 2 then end]=],
		[=[load error: t:1: Expected identifier when parsing variable name, got '1']=],
	},
	{
		[=[if local v = 1 return v end]=],
		[=[load error: t:1: Expected 'then' when parsing if statement, got 'return']=],
	},
	{
		[=[return if local v = 1, 2 then v else 0]=],
		[=[load error: t:1: Expected 'then' when parsing if then else expression, got ',']=],
	},
	{
		[=[local x = if local v = 1 then v]=],
		[=[load error: t:1: Expected 'else' when parsing if then else expression, got <eof>]=],
	},
	{
		[=[while local v = 1 v end]=],
		[=[load error: t:1: Expected 'do' when parsing while loop, got 'v']=],
	},
	{
		[=[for i = 1 do end]=],
		[=[load error: t:1: Expected ',' when parsing index range, got 'do']=],
	},
	{
		[=[for i = 1, 2, 3, 4 do end]=],
		[=[load error: t:1: Expected 'do' when parsing for loop, got ',']=],
	},
	{
		[=[function f.1() end]=],
		[=[load error: t:1: Expected '(' when parsing function, got '.1']=],
	},
	{
		[=[function f:1() end]=],
		[=[load error: t:1: Expected identifier when parsing method name, got '1']=],
	},
	{
		[=[x:]=],
		[=[load error: t:1: Expected identifier when parsing method name, got <eof>]=],
	},
	{
		[=[x.]=],
		[=[load error: t:1: Expected identifier, got <eof>]=],
	},
	{
		[=[local t = {[1 2}]=],
		[=[load error: t:1: Expected ']' (to close '[' at column 12), got '2']=],
	},
	{
		[=[return f(1]=],
		[=[load error: t:1: Expected ')' (to close '(' at column 9), got <eof>]=],
	},
	{
		[=[local function f<T(x) end]=],
		[=[load error: t:1: Expected '>' (to close '<' at column 17), got '(']=],
	},
	{
		[=[type 1 = number]=],
		[=[load error: t:1: Expected identifier when parsing type name, got '1']=],
	},
	{
		[=[type T<U = number]=],
		[=[load error: t:1: Expected '>' (to close '<' at column 7), got <eof>]=],
	},
	{
		[=[local x = function end]=],
		[=[load error: t:1: Expected '(' when parsing function, got 'end']=],
	},
	{
		[=[return @native 1]=],
		[=[load error: t:1: Expected 'function' declaration after attribute, but got '1' instead]=],
	},
	{
		[=[if x then
  if y then
  end
  print(1)
]=],
		[=[load error: t:5: Expected 'end' (to close 'then' at line 1), got <eof>; did you forget to close 'then' at line 2?]=],
	},
	{
		[=[function f()
  if y then
    end
end
]=],
		[=[true]=],
	},
	{
		[=[local function f() return 1]=],
		[=[load error: t:1: Expected 'end' (to close 'function' at column 1), got <eof>]=],
	},
	{
		[=[repeat
  if x then
 end
]=],
		[=[load error: t:4: Expected 'until' (to close 'repeat' at line 1), got <eof>; did you forget to close 'then' at line 2?]=],
	},
	{
		[=[local t = {
  1,
  2
]=],
		[=[load error: t:4: Expected '}' (to close '{' at line 1), got <eof>]=],
	},
	{
		[=[x = 1 Ã©]=],
		[=[load error: t:1: Expected identifier when parsing expression, got Unicode character U+c3]=],
	},
	{
		[=[local function f() return ... end]=],
		[=[load error: t:1: Cannot use '...' outside of a vararg function]=],
	},
	{
		[=[break]=],
		[=[load error: t:1: break statement must be inside a loop]=],
	},
	{
		[=[continue]=],
		[=[load error: t:1: continue statement must be inside a loop]=],
	},
	{
		[=[repeat local function inner() continue end until true]=],
		[=[load error: t:1: continue statement must be inside a loop]=],
	},
	{
		[=[return 1e]=],
		[=[load error: t:1: Malformed number]=],
	},
	{
		[=[return 1e_]=],
		[=[load error: t:1: Malformed number]=],
	},
	{
		[=[return 0x]=],
		[=[load error: t:1: Malformed number]=],
	},
	{
		[=[return 0b2]=],
		[=[load error: t:1: Malformed number]=],
	},
	{
		[=[return 1e5x]=],
		[=[load error: t:1: Malformed number]=],
	},
	{
		[=[return 0x1p4]=],
		[=[load error: t:1: Malformed number]=],
	},
	{
		[=[return 1.2.3]=],
		[=[load error: t:1: Malformed number]=],
	},
	{
		[=[return 1..2]=],
		[=[load error: t:1: Malformed number]=],
	},
	{
		[=[return 1_e_+_2]=],
		[=[load error: t:1: Malformed number]=],
	},
	{
		[=[return 1e5.5]=],
		[=[load error: t:1: Expected <eof>, got '.5']=],
	},
	{
		[=[return 1. .2]=],
		[=[load error: t:1: Expected <eof>, got '.2']=],
	},
	{
		[=[local x = = 1
return 1e]=],
		[=[load error: t:1: Expected identifier when parsing expression, got '=']=],
	},
	{
		[=[local a, b, c, d = "a\q", "\255\0", "\u{41}\u{10FFFF}", "\z   
  x"
return a, #b, string.byte(b, 1, -1), #c, string.byte(c, 1, -1), d]=],
		[=[true | aq | 2 | 255 | 5 | 65 | x]=],
	},
	{
		[=[return 'abc]=],
		[=[load error: t:1: Malformed string; did you forget to finish it?]=],
	},
	{
		[=[return "\x4"]=],
		[=[load error: t:1: String literal contains malformed escape sequence]=],
	},
	{
		[=[return "\u{110000}"]=],
		[=[load error: t:1: String literal contains malformed escape sequence]=],
	},
	{
		[=[return "\u{12"]=],
		[=[load error: t:1: String literal contains malformed escape sequence]=],
	},
	{
		[=[return [[abc]=],
		[=[load error: t:1: Malformed string; did you forget to finish it?]=],
	},
	{
		[=[--[[ abc]=],
		[=[load error: t:1: Expected identifier when parsing expression, got unfinished comment]=],
	},
	{
		[=[return [=]=],
		[=[load error: t:1: Malformed string; did you forget to finish it?]=],
	},
	{
		[=[return `\x4`]=],
		[=[load error: t:1: String literal contains malformed escape sequence]=],
	},
	{
		[=[return `a{1}\x4`]=],
		[=[load error: t:1: Interpolated string literal contains malformed escape sequence]=],
	},
	{
		[=[return `a{`]=],
		[=[load error: t:1: Malformed interpolated string; did you forget to add a '`'?]=],
	},
	{
		[=[return `a{1`]=],
		[=[load error: t:1: Malformed interpolated string; did you forget to add a '}'?]=],
	},
	{
		[=[return `a{1}`]=],
		[=[true | a1]=],
	},
	{
		[=[return `a{{`]=],
		[=[load error: t:1: Double braces are not permitted within interpolated strings; did you mean '\{'?]=],
	},
	{
		[=[return `{}`]=],
		[=[load error: t:1: Malformed interpolated string, expected expression inside '{}']=],
	},
	{
		[=[return `a{1 2}`]=],
		[=[load error: t:1: Malformed interpolated string, got '2']=],
	},
	{
		[=[return $]=],
		[=[load error: t:1: Expected identifier when parsing expression, got '$']=],
	},
	{
		[=[return ~1]=],
		[=[load error: t:1: Expected identifier when parsing expression, got '~']=],
	},
	{
		[=[local s = 'x' return `{s}`, `plain`, `\u{41}{1}`, (`x`):upper()]=],
		[=[true | x | plain | A1 | X]=],
	},
	{
		[=[const`x`]=],
		[=[load error: t:1: Expected identifier when parsing variable name, got `x`]=],
	},
	{
		[=[local f = print
f`x`]=],
		[=[load error: t:2: Incomplete statement: expected assignment or a function call]=],
	},
	{
		[=[local f = function(...) return ... end
return f`x`]=],
		[=[load error: t:2: Expected <eof>, got `x`]=],
	},
	{
		[=[export`x`]=],
		[=[load error: t:1: Incomplete statement: expected assignment or a function call]=],
	},
	{
		[=[@unknown const function f() return 1 end
return f()]=],
		[=[load error: t:1: Invalid attribute '@unknown']=],
	},
	{
		[=[@unknown function f() end]=],
		[=[load error: t:1: Invalid attribute '@unknown']=],
	},
	{
		[=[@ native function f() end]=],
		[=[load error: t:1: Attribute name is missing]=],
	},
	{
		[=[@[unknown] function f() end]=],
		[=[load error: t:1: Invalid attribute '@unknown']=],
	},
	{
		[=[@native @native function f() end]=],
		[=[load error: t:1: Cannot duplicate attribute '@native']=],
	},
	{
		[=[@[native, native] function f() end]=],
		[=[load error: t:1: Cannot duplicate attribute '@native']=],
	},
	{
		[=[@[] function f() end]=],
		[=[load error: t:1: Attribute list cannot be empty]=],
	},
	{
		[=[@[native function f() end]=],
		[=[load error: t:1: Expected ']' (to close '@[' at column 1), got 'function']=],
	},
	{
		[=[@[deprecated("x")] function f() end]=],
		[=[load error: t:1: Unknown argument type for @deprecated]=],
	},
	{
		[=[@[deprecated({use = 1})] function f() end]=],
		[=[load error: t:1: Only constant string allowed as value for 'use']=],
	},
	{
		[=[@[deprecated(1, 2)] function f() end]=],
		[=[load error: t:1: @deprecated can be parametrized only by 1 argument]=],
	},
	{
		[=[@[native(x)] function f() end]=],
		[=[load error: t:1: Only literals can be passed as arguments for attributes]=],
	},
	{
		[=[@[1] function f() end]=],
		[=[load error: t:1: Expected identifier when parsing attribute name, got '1']=],
	},
	{
		[=[@[native, checked, deprecated {use = "g", reason = "r"}] local function f() return 1 end
@native const function g() return 2 end
return f(), g()]=],
		[=[true | 1 | 2]=],
	},
	{
		[=[return @unknown function() end]=],
		[=[load error: t:1: Invalid attribute '@unknown']=],
	},
}
