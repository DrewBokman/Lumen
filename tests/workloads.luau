-- The workloads both benchmarks time: { title, source }. Each source
-- returns a value, checked against native Luau's.

return {
	{ "Closures and method calls", [[
		local Obj = {} Obj.__index = Obj
		function Obj.new(v) return setmetatable({ v = v }, Obj) end
		function Obj:add(n) self.v = self.v + n return self end
		local o = Obj.new(0)
		for i = 1, 300000 do o:add(1) end
		local fs = {}
		for i = 1, 50000 do fs[i] = function() return i end end
		local s = 0
		for i = 1, #fs do s = s + fs[i]() end
		return o.v + s
	]] },
	{ "Recursive fib(24)", [[
		local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
		return fib(24)
	]] },
	{ "Caught errors", [[
		local function nearby() error("x") end
		local function deep(n) if n == 0 then local t = nil return t.x end return deep(n - 1) + 1 end
		local caught = 0
		for i = 1, 5000 do
			if not pcall(nearby) then caught = caught + 1 end
			if not pcall(deep, 20) then caught = caught + 1 end
		end
		return caught
	]] },
	{ "Tight arithmetic loop", [[
		local s = 0
		for i = 1, 2000000 do s = s + i % 7 * 2 end
		return s
	]] },
	{ "Strings", [[
		local parts = {}
		for i = 1, 100000 do parts[#parts + 1] = tostring(i) .. "," end
		local s = table.concat(parts)
		local n = 0
		for w in string.gmatch(s, "%d+") do n = n + 1 end
		return n
	]] },
	{ "Tables", [[
		local t = {}
		for i = 1, 200000 do t[i] = { x = i, y = i * 2 } end
		local s = 0
		for i = 1, #t do s = s + t[i].x + t[i].y end
		for _, v in ipairs(t) do s = s + v.x end
		return s
	]] },
	{ "Module-level table used in a function", [[
		local Config = { rate = 3, bonus = 1 }
		local function score(i) return i * Config.rate + Config.bonus end
		local total = 0
		for i = 1, 300000 do total = total + score(i) end
		return total
	]] },
	{ "Inheritance and method dispatch", [[
		local Base = {} Base.__index = Base
		function Base.new(x) return setmetatable({ x = x }, Base) end
		function Base:get() return self.x end
		local Derived = setmetatable({}, { __index = Base }) Derived.__index = Derived
		function Derived.new(x) local o = Base.new(x) return setmetatable(o, Derived) end
		function Derived:twice() return self:get() * 2 end
		local objects = {}
		for i = 1, 100 do objects[i] = if i % 2 == 0 then Derived.new(i) else Base.new(i) end
		local s = 0
		for round = 1, 2000 do
			for i = 1, 100 do
				local o = objects[i]
				s = s + (if o.twice then o:twice() else o:get())
			end
		end
		return s
	]] },
	{ "Sort with a script comparator", [[
		local t = {}
		for i = 1, 60000 do t[i] = (i * 7919) % 100003 end
		table.sort(t, function(a, b) return a > b end)
		return t[1] - t[#t]
	]] },
	{ "Coroutines (resume and yield)", [[
		local producer = coroutine.wrap(function()
			for i = 1, 100000 do coroutine.yield(i) end
		end)
		local s = 0
		for _ = 1, 100000 do s = s + producer() end
		return s
	]] },
	{ "Varargs and select", [[
		local function sum(...)
			local s = 0
			for i = 1, select("#", ...) do s = s + (select(i, ...)) end
			return s
		end
		local function pass(...) return sum(...) end
		local total = 0
		for i = 1, 50000 do total = total + pass(i, 2, 3, 4, 5) end
		return total
	]] },
	{ "Iteration (pairs, ipairs, next)", [[
		local dict, list = {}, {}
		for i = 1, 20000 do dict["k" .. i] = i list[i] = i end
		local s = 0
		for _ = 1, 10 do
			for _, v in pairs(dict) do s = s + v end
			for _, v in ipairs(list) do s = s + v end
			for _, v in next, list do s = s + v end
		end
		return s
	]] },
	{ "Floating-point math", [[
		local x, y, vx, vy = 0.5, 0.25, 0.01, -0.02
		local e = 0
		for i = 1, 300000 do
			local d = math.sqrt(x * x + y * y) + 0.001
			vx = vx - x / (d * d * d) * 0.0001
			vy = vy - y / (d * d * d) * 0.0001
			x, y = x + vx, y + vy
			e = e + 0.5 * (vx * vx + vy * vy)
		end
		return math.floor(e * 1000)
	]] },
	{ "String methods", [[
		local n = 0
		for i = 1, 40000 do
			local s = string.format("item-%05d:%s", i, if i % 2 == 0 then "even" else "odd")
			if s:find("even", 1, true) then n = n + #s:upper() end
			n = n + #s:sub(6, 10) + (s:match("%d+") and 1 or 0)
		end
		return n
	]] },
}
