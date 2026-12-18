-- Lumen's Luau bytecode compiler: Lumen's syntax tree to real Luau bytecode.
--
-- Not a module of its own: tools/build.luau puts it into dist/luau/LumenLuau.luau,
-- after Lumen.luau's header, lexer and parser (which it uses: parse, the
-- syntax tree's node kinds, and the header's locals) and before LumenVM.
-- Lumen.luau does not include it.
--------------------------------------------------------------------------------
-- Luau bytecode: compile a script for Luau's own loader
--------------------------------------------------------------------------------
--[[
	compileLuau turns Lumen's syntax tree into real Luau bytecode, the
	format of Luau's own compiler (version 6, which every Luau since 2023
	loads): luau_load, Lune's luau.load and LumenVM.luau run it.

	It compiles as Luau's compiler does at optimization level 1: the order
	Luau evaluates things in, the same line numbers, function names and
	closure sharing, constant folding and imports (GETIMPORT), so that
	errors, tracebacks and `f == g` come out the same. Fast calls to
	built-ins are left out.

	Registers. Each function has up to 255. Locals take the lowest ones, in
	the order they are declared; temporaries go above the innermost local
	and are released after each statement. A local captured by a closure
	stays in its register: the closure gets its value (CAPTURE_VAL) if the
	local is never assigned after its declaration, or a reference to the
	register (CAPTURE_REF) that CLOSEUPVALS closes when the local goes out
	of scope.
]]

local bor, band, lshift, rshift = bit32.bor, bit32.band, bit32.lshift, bit32.rshift
local LBC_VERSION, LBC_TYPES_VERSION = 6, 1
local LOP = {} -- opcode name -> number, in the order of Luau's Bytecode.h
for number, name in {
	"NOP", "BREAK", "LOADNIL", "LOADB", "LOADN", "LOADK", "MOVE", "GETGLOBAL", "SETGLOBAL",
	"GETUPVAL", "SETUPVAL", "CLOSEUPVALS", "GETIMPORT", "GETTABLE", "SETTABLE", "GETTABLEKS",
	"SETTABLEKS", "GETTABLEN", "SETTABLEN", "NEWCLOSURE", "NAMECALL", "CALL", "RETURN", "JUMP",
	"JUMPBACK", "JUMPIF", "JUMPIFNOT", "JUMPIFEQ", "JUMPIFLE", "JUMPIFLT", "JUMPIFNOTEQ",
	"JUMPIFNOTLE", "JUMPIFNOTLT", "ADD", "SUB", "MUL", "DIV", "MOD", "POW", "ADDK", "SUBK",
	"MULK", "DIVK", "MODK", "POWK", "AND", "OR", "ANDK", "ORK", "CONCAT", "NOT", "MINUS",
	"LENGTH", "NEWTABLE", "DUPTABLE", "SETLIST", "FORNPREP", "FORNLOOP", "FORGLOOP",
	"FORGPREP_INEXT", "FASTCALL3", "FORGPREP_NEXT", "NATIVECALL", "GETVARARGS", "DUPCLOSURE",
	"PREPVARARGS", "LOADKX", "JUMPX", "FASTCALL", "COVERAGE", "CAPTURE", "SUBRK", "DIVRK",
	"FASTCALL1", "FASTCALL2", "FASTCALL2K", "FORGPREP", "JUMPXEQKNIL", "JUMPXEQKB",
	"JUMPXEQKN", "JUMPXEQKS", "IDIV", "IDIVK",
} do
	LOP[name] = number - 1
end
local LOP_HAS_AUX = {}
for _, name in {
	"GETGLOBAL", "SETGLOBAL", "GETIMPORT", "GETTABLEKS", "SETTABLEKS", "NAMECALL", "JUMPIFEQ", "JUMPIFLE", "JUMPIFLT",
	"JUMPIFNOTEQ", "JUMPIFNOTLE", "JUMPIFNOTLT", "NEWTABLE", "SETLIST", "FORGLOOP", "LOADKX",
	"JUMPXEQKNIL", "JUMPXEQKB", "JUMPXEQKN", "JUMPXEQKS",
} do
	LOP_HAS_AUX[LOP[name]] = true
end
local CAPTURE_VAL, CAPTURE_REF, CAPTURE_UPVAL = 0, 1, 2
local MAX_REGISTERS = 255
local CONSTANT_STRING_LIMIT = 4096 -- the longest string Luau's constant folding makes
local ARITHMETIC_LOP = { ["+"] = "ADD", ["-"] = "SUB", ["*"] = "MUL", ["/"] = "DIV", ["%"] = "MOD", ["^"] = "POW", ["//"] = "IDIV" }
local COMPARISON = { ["=="] = true, ["~="] = true, ["<"] = true, ["<="] = true, [">"] = true, [">="] = true }
-- Kinds of expression whose value constant folding can work out.
local FOLDABLE = { LocalVar = true, Upvalue = true, Binary = true, Unary = true, Paren = true, IfExpr = true, Interpolated = true }

local function isMultiValue(node)
	local k = node.k
	return k == "Call" or k == "Method" or k == "Vararg"
end

--[[
	First pass over the tree: for every local, whether it is assigned after
	its declaration (`written`), how deep in functions and loops it is
	declared and the function it starts as (for closure sharing); for every
	function, the locals its upvalues refer to (`upvalueVars`). Also whether
	the script names getfenv or setfenv, which turns closure sharing off.
]]
local function analyze(main)
	local fenvUsed = false
	local writtenGlobals = {} -- names of the globals the script assigns
	local walkExpr, walkBlock

	local function declare(context, var, init)
		context.slotVar[var.slot] = var
		var.written = false
		var.functionDepth, var.loopDepth = context.depth, context.loops
		var.init = if init and init.k == "Function" then init else nil
		var.initExpr = init
	end

	local function markWritten(context, target)
		if target.k == "LocalVar" then
			target.var.written = true
		elseif target.k == "Upvalue" then
			context.upvalueVars[target.index].written = true
		elseif target.k == "Global" then
			writtenGlobals[target.name] = true
		end
	end

	local function walkFunction(node, parent)
		local context = { slotVar = {}, upvalueVars = {}, depth = if parent then parent.depth + 1 else 0, loops = 0 }
		for i, desc in node.upvals do
			context.upvalueVars[i] = if desc.fromParentLocal then parent.slotVar[desc.index] else parent.upvalueVars[desc.index]
		end
		node.upvalueVars = context.upvalueVars
		for _, var in node.params do
			declare(context, var)
		end
		walkBlock(node.body, context)
	end

	local function walkList(list, context)
		for _, node in list do
			walkExpr(node, context)
		end
	end

	walkExpr = function(node, context)
		local k = node.k
		if k == "Upvalue" then
			node.upvalueVar = context.upvalueVars[node.index]
		elseif k == "Global" then
			if node.name == "getfenv" or node.name == "setfenv" then
				fenvUsed = true
			end
		elseif k == "Index" then
			walkExpr(node.obj, context)
			walkExpr(node.key, context)
		elseif k == "Call" then
			walkExpr(node.fn, context)
			walkList(node.args, context)
		elseif k == "Method" then
			walkExpr(node.obj, context)
			walkList(node.args, context)
		elseif k == "Function" then
			walkFunction(node, context)
		elseif k == "Paren" then
			walkExpr(node.inner, context)
		elseif k == "Binary" then
			walkExpr(node.left, context)
			walkExpr(node.right, context)
		elseif k == "Unary" then
			walkExpr(node.operand, context)
		elseif k == "Table" then
			for _, item in node.items do
				if item.key then
					walkExpr(item.key, context)
				end
				walkExpr(item.value, context)
			end
		elseif k == "IfExpr" then
			walkList(node.conds, context)
			walkList(node.values, context)
			walkExpr(node.elseValue, context)
		elseif k == "IfLocalExpr" then
			walkExpr(node.init, context)
			declare(context, node.var, node.init)
			walkExpr(node.value, context)
			walkExpr(node.elseValue, context)
		elseif k == "Interpolated" then
			walkList(node.exprs, context)
		end
	end

	walkBlock = function(list, context)
		for _, node in list do
			local k = node.k
			if k == "Local" then
				walkList(node.exprs, context)
				local count = #node.exprs
				for i, var in node.vars do
					-- A call or `...` that is not last gives one value; last, it
					-- gives this and the following locals theirs.
					local init = node.exprs[i]
					if init and i == count and isMultiValue(init) and i < #node.vars then
						init = nil
					end
					declare(context, var, init)
				end
			elseif k == "LocalFunction" then
				declare(context, node.var, node.func)
				walkExpr(node.func, context)
			elseif k == "Assign" then
				for _, target in node.targets do
					walkExpr(target, context)
					markWritten(context, target)
				end
				walkList(node.exprs, context)
			elseif k == "CompoundAssign" then
				walkExpr(node.target, context)
				markWritten(context, node.target)
				walkExpr(node.value, context)
			elseif k == "CallStatement" then
				walkExpr(node.call, context)
			elseif k == "Do" then
				walkBlock(node.body, context)
			elseif k == "While" or k == "Repeat" then
				if k == "While" then
					walkExpr(node.cond, context)
				end
				context.loops += 1
				walkBlock(node.body, context)
				if k == "Repeat" then
					walkExpr(node.cond, context)
				end
				context.loops -= 1
			elseif k == "If" then
				walkList(node.conds, context)
				for _, block in node.blocks do
					walkBlock(block, context)
				end
				if node.elseBlock then
					walkBlock(node.elseBlock, context)
				end
			elseif k == "NumericFor" then
				walkExpr(node.start, context)
				walkExpr(node.limit, context)
				if node.step then
					walkExpr(node.step, context)
				end
				context.loops += 1
				declare(context, node.var)
				walkBlock(node.body, context)
				context.loops -= 1
			elseif k == "GenericFor" then
				walkList(node.exprs, context)
				context.loops += 1
				for _, var in node.vars do
					declare(context, var)
				end
				walkBlock(node.body, context)
				context.loops -= 1
			elseif k == "Return" then
				walkList(node.exprs, context)
			end
		end
	end

	walkFunction(main, nil)
	return fenvUsed, writtenGlobals
end

-- Classes. Luau has no released bytecode for them, so class syntax becomes
-- ordinary code that calls LumenVM's class runtime: LumenVM gives a LOADK
-- of CLASS_RUNTIME_KEY that runtime, and one of a CLASS_CELL_PREFIX string
-- a table of its own, where a declaration keeps its class. Native Luau
-- cannot run the result.
local CLASS_RUNTIME_KEY = "\0Lumen class runtime"
local CLASS_CELL_PREFIX = "\0Lumen class cell "

-- Rewrites the class nodes of `main`'s tree in place:
--   ClassGlobal            runtime.classGlobal(name, value)
--   x._field               class.views[slot][x], which reads and assigns
--   x:_method(...)         class.privateCall(slot, static, x, ...)
--   class A ... end        the statements classStatements gives
local function lowerClasses(main)
	local seen = {}
	local cells = 0

	local function const(value)
		return { k = "Const", value = value }
	end
	local function index(obj, key, line)
		return { k = "Index", obj = obj, key = const(key), line = line }
	end
	local function runtime(name, line)
		return index(const(CLASS_RUNTIME_KEY), name, line)
	end
	local function become(node, replacement)
		table.clear(node)
		for key, value in replacement do
			node[key] = value
		end
	end

	local function classStatements(node)
		local line = node.line
		local hidden = { k = "LocalVar", var = node.hidden }
		local fields, members = {}, {}
		for i, field in node.fields do
			fields[i] = { value = const(field) }
		end
		local names = {}
		for name in node.memberNames do
			names[#names + 1] = name
		end
		table.sort(names)
		for i, name in names do
			members[i] = { key = const(name), value = const(true) }
		end
		local shape = {
			k = "Table",
			items = {
				{ key = const("name"), value = const(node.name) },
				{ key = const("fields"), value = { k = "Table", items = fields } },
				{ key = const("privateFields"), value = const(node.privateFields) },
				{ key = const("members"), value = { k = "Table", items = members } },
			},
		}
		local cell = const(nil)
		if not node.super then
			cells += 1
			cell = const(CLASS_CELL_PREFIX .. cells)
		end
		local declare = {
			k = "Call",
			line = line,
			fn = runtime("declare", line),
			args = { cell, shape, node.super or const(nil), const(node.super ~= nil), const(node.open == true) },
		}
		local out = { { k = "Local", line = line, vars = { node.hidden }, exprs = { { k = "Paren", inner = declare } } } }
		if node.var then
			out[#out + 1] = { k = "Local", line = line, vars = { node.var }, exprs = { index(hidden, "proxy", line) } }
		end
		for _, member in node.members do
			if member.slot then
				out[#out + 1] = {
					k = "Assign",
					line = line,
					targets = { { k = "Index", obj = index(hidden, "privateMethods", line), key = const(member.slot), line = line } },
					exprs = { member.func },
				}
			else
				out[#out + 1] = {
					k = "CallStatement",
					line = line,
					call = { k = "Call", line = line, fn = runtime("addMethod", line), args = { hidden, const(member.name), member.func } },
				}
			end
		end
		if node.target then
			out[#out + 1] = { k = "Assign", line = line, targets = { node.target }, exprs = { index(hidden, "proxy", line) } }
		end
		return out
	end

	local function walk(t)
		if seen[t] then
			return
		end
		seen[t] = true
		local k = t.k
		if k == "Call" and t.fn.k == "Private" and t.fn.stash then
			local private = t.fn
			local args = { const(private.slot), const(private.static), private.obj }
			for i = 2, #t.args do
				args[#args + 1] = t.args[i]
			end
			t.fn = index(private.owner, "privateCall", private.line)
			t.args = args
		end
		for _, value in t do
			if type(value) == "table" then
				walk(value)
			end
		end
		if k == "ClassGlobal" then
			local call = {
				k = "Call",
				fn = runtime("classGlobal"),
				args = { const(t.name), { k = "Global", name = t.name } },
			}
			become(t, { k = "Paren", inner = call })
		elseif k == "Private" then
			local views = index(t.owner, if t.static then "staticViews" else "views", t.line)
			become(t, { k = "Index", obj = { k = "Index", obj = views, key = const(t.slot), line = t.line }, key = t.obj, line = t.line })
		elseif k == nil and #t > 0 then
			-- a list: a class declaration in it becomes several statements
			local hasClass = false
			for _, item in t do
				hasClass = hasClass or (type(item) == "table" and item.k == "Class")
			end
			if hasClass then
				local out = {}
				for _, item in t do
					if type(item) == "table" and item.k == "Class" then
						local statements = classStatements(item)
						table.move(statements, 1, #statements, #out + 1, out)
					else
						out[#out + 1] = item
					end
				end
				table.clear(t)
				table.move(out, 1, #out, 1, t)
			end
		end
	end
	walk(main)
end

-- Compiles the syntax tree of a whole script (from parse) to Luau bytecode.
-- Errors as "chunk:line: message" when a function needs more registers than
-- Luau allows.
-- `options` may hold:
--   optimizationLevel  0 turns off constant folding, imports and shared
--                      closures; 1 is the default; 2 compiles as 1
--   debugLevel         0 leaves out line numbers and function names; 1 is
--                      the default; 2 compiles as 1
--   bytecodeVersion    6 (the default) or 14, the version luau-compile
--                      writes now
local function compileLuau(main, chunkName: string, options: { [string]: any }?): string
	local optimize = not options or options.optimizationLevel ~= 0
	local debugInfo = not options or options.debugLevel ~= 0
	local version = (options and options.bytecodeVersion) or LBC_VERSION
	if main.usesClasses then
		lowerClasses(main)
	end
	local fenvUsed, writtenGlobals = analyze(main)
	local protos = {} -- every function's compiled form, children before parents
	local strings, stringIds = {}, {}
	local varReg = {} -- local -> its register
	local shareable = {} -- function node -> whether DUPCLOSURE may reuse its closures
	local folded = {} -- expression -> { whether it is a constant, its value }

	-- Constant folding, as Luau does it: a local that is never assigned
	-- after its declaration and starts as a constant is that constant, and
	-- arithmetic on numbers, `..` on strings, `-` and `not` on constants
	-- are worked out here. Only operations that cannot fail are folded,
	-- and Luau's own operators compute them, so the results are those the
	-- script would get.
	local function constantOf(node)
		local known = folded[node]
		if known ~= nil then
			return known[1], known[2]
		end
		local ok, value = false, nil
		local k = node.k
		if k == "Const" then
			ok, value = true, node.value
		elseif not optimize then
			ok = false
		elseif k == "Paren" then
			ok, value = constantOf(node.inner)
		elseif k == "LocalVar" or k == "Upvalue" then
			local var = if k == "LocalVar" then node.var else node.upvalueVar
			if var and not var.written then
				if var.initExpr and not isMultiValue(var.initExpr) then
					folded[node] = { false } -- a local cannot start as itself; guards cycles
					ok, value = constantOf(var.initExpr)
				elseif var.initExpr == nil and var.nilInit then
					ok = true -- `local a, b = 1`: b is nil
				end
			end
		elseif k == "IfExpr" then
			-- Known when the conditions up to the one that holds are known.
			ok = nil
			for i, cond in node.conds do
				local condConstant, condValue = constantOf(cond)
				if not condConstant then
					ok = false
					break
				elseif condValue ~= nil and condValue ~= false then
					ok, value = constantOf(node.values[i])
					break
				end
			end
			if ok == nil then
				ok, value = constantOf(node.elseValue)
			end
		elseif k == "Interpolated" then
			-- Known when every part is a known string (Luau folds no other
			-- kind), up to Luau's limit on the length of a folded string.
			local parts = {}
			ok = true
			for i, s in node.strings do
				parts[#parts + 1] = s
				local e = node.exprs[i]
				if e then
					local partConstant, part = constantOf(e)
					if not partConstant or type(part) ~= "string" then
						ok = false
						break
					end
					parts[#parts + 1] = part
				end
			end
			if ok then
				value = table.concat(parts)
				if #value > CONSTANT_STRING_LIMIT then
					ok, value = false, nil
				end
			end
		elseif k == "Unary" then
			local isConstant, operandValue = constantOf(node.operand)
			if isConstant then
				if node.op == "not" then
					ok, value = true, not operandValue
				elseif node.op == "-" and type(operandValue) == "number" then
					ok, value = true, -operandValue
				elseif node.op == "#" and type(operandValue) == "string" then
					ok, value = true, #operandValue
				end
			end
		elseif k == "Binary" then
			local op = node.op
			if op == "and" or op == "or" then
				-- The side that decides, when the left one is known.
				local leftConstant, left = constantOf(node.left)
				if leftConstant then
					if (op == "and") == (left ~= nil and left ~= false) then
						ok, value = constantOf(node.right)
					else
						ok, value = true, left
					end
				end
			elseif COMPARISON[op] then
				local leftConstant, left = constantOf(node.left)
				if leftConstant then
					local rightConstant, right = constantOf(node.right)
					if rightConstant then
						if op == "==" or op == "~=" then
							-- nil, booleans, numbers and strings: equal when
							-- of one type and equal (NaN never is)
							ok, value = true, (left == right) == (op == "==")
						elseif type(left) == "number" and type(right) == "number" then
							ok = true
							if op == "<" then
								value = left < right
							elseif op == "<=" then
								value = left <= right
							elseif op == ">" then
								value = left > right
							else
								value = left >= right
							end
						end
					end
				end
			elseif op == ".." or ARITHMETIC_LOP[op] then
				local leftConstant, left = constantOf(node.left)
				if leftConstant then
					local rightConstant, right = constantOf(node.right)
					if rightConstant then
						if op == ".." then
							if type(left) == "string" and type(right) == "string" and #left + #right <= CONSTANT_STRING_LIMIT then
								ok, value = true, left .. right
							end
						elseif type(left) == "number" and type(right) == "number" then
							ok = true
							if op == "+" then
								value = left + right
							elseif op == "-" then
								value = left - right
							elseif op == "*" then
								value = left * right
							elseif op == "/" then
								value = left / right
							elseif op == "%" then
								value = left % right
							elseif op == "^" then
								value = left ^ right
							else
								value = left // right
							end
						end
					end
				end
			end
		end
		folded[node] = { ok, value }
		return ok, value
	end

	-- Whether `var` always holds a constant. Luau gives such a local no
	-- register, and closures do not capture it: every use is the constant.
	local constantVars = {} -- local -> whether it always holds a constant
	local function isConstantVar(var)
		local known = constantVars[var]
		if known == nil then
			known = (constantOf({ k = "LocalVar", var = var }))
			constantVars[var] = known
		end
		return known
	end

	-- A function's upvalues without those of constant locals: old index ->
	-- new index, and how many are left.
	local function upvalueMap(node)
		local map = node.upvalueMap
		if map == nil then
			map = {}
			local count = 0
			for i, var in node.upvalueVars do
				if not isConstantVar(var) then
					count += 1
					map[i] = count
				end
			end
			node.upvalueMap, node.upvalueCount = map, count
		end
		return map, node.upvalueCount
	end

	local function stringId(s)
		local id = stringIds[s]
		if id == nil then
			id = #strings + 1
			strings[id] = s
			stringIds[s] = id
		end
		return id
	end

	-- Luau's rule for sharing a closure (DUPCLOSURE): every upvalue keeps
	-- its value, and is a top-level local outside loops or a function that
	-- is itself shared.
	-- The low byte of Luau's string hash of each string, by its id.
	local stringHashes = {}
	local function hashByte(text)
		local h = #text
		for i = #text, 1, -1 do
			h = bit32.bxor(h, lshift(h, 5) + rshift(h, 2) + string.byte(text, i))
		end
		return band(h, 255)
	end

	-- Whether control never runs off the end of the statement list: no
	-- jump or return is needed after it.
	local function terminates(list)
		local last = list[#list]
		if last == nil then
			return false
		end
		local k = last.k
		if k == "Return" or k == "Break" or k == "Continue" then
			return true
		elseif k == "Do" then
			return terminates(last.body)
		elseif k == "If" and last.elseBlock then
			for _, body in last.blocks do
				if not terminates(body) then
					return false
				end
			end
			return terminates(last.elseBlock)
		end
		return false
	end

	local function canShare(node)
		local known = shareable[node]
		if known ~= nil then
			return known
		end
		shareable[node] = false -- while deciding: a cycle shares nothing
		if fenvUsed or not optimize then
			return false
		end
		for _, var in node.upvalueVars do
			if isConstantVar(var) then
				continue -- not captured
			end
			if var.written then
				return false
			end
			if var.functionDepth ~= 0 or var.loopDepth ~= 0 then
				local init = var.init
				if init == nil or (init ~= node and not canShare(init)) then
					return false
				end
			end
		end
		shareable[node] = true
		return true
	end

	local compileFunction

	compileFunction = function(node)
		local code, lines = {}, {}
		local constants, constantIds = {}, {}
		local children = {} -- global ids of the functions made here
		local line = if node.line and node.line > 0 then node.line else 1
		local freeReg, maxStack = 0, 0
		local localTop = 0 -- registers below this hold locals (or loop state)
		local active, activeCount = {}, 0
		local loops = {}
		local upvalueVars = node.upvalueVars
		local upvalueIndex, upvalueCount = upvalueMap(node)

		local function fail(message)
			error(format("%s:%d: %s", chunkName, line, message), 0)
		end

		------------------------------------------------------------ emitting

		local function emit(word)
			local n = #code + 1
			code[n] = word
			lines[n] = line
			return n
		end
		local function emitABC(op, a, b, c)
			return emit(bor(LOP[op], lshift(a, 8), lshift(b, 16), lshift(c, 24)))
		end
		local function emitAD(op, a, d)
			return emit(bor(LOP[op], lshift(a, 8), lshift(band(d, 0xffff), 16)))
		end

		local function constant(key, tag, value)
			local id = constantIds[key]
			if id == nil then
				id = #constants
				constants[id + 1] = { tag, value }
				constantIds[key] = id
			end
			return id
		end
		-- Strings and numbers have maps of their own: they are most constants,
		-- and need no key built.
		local stringConstantIds, numberIds = {}, {}
		local function stringConstant(s)
			local id = stringConstantIds[s]
			if id == nil then
				id = #constants
				constants[id + 1] = { 3, stringId(s) }
				stringConstantIds[s] = id
			end
			return id
		end
		-- An instruction that names a string constant: the key's hash goes
		-- in its C byte (Luau's VM guesses the table slot from it), the
		-- constant in the next word.
		local function emitKeyed(op, a, b, id)
			local stringNumber = constants[id + 1][2]
			local hash = stringHashes[stringNumber]
			if hash == nil then
				hash = hashByte(strings[stringNumber])
				stringHashes[stringNumber] = hash
			end
			emitABC(op, a, b, hash)
			emit(id)
		end
		local function numberConstant(n)
			if n ~= n or n == 0 then -- NaN is not a table key; 0 and -0 are one key
				return constant(if n ~= n then "nan" elseif 1 / n < 0 then "-0" else "0", 2, n)
			end
			local id = numberIds[n]
			if id == nil then
				id = #constants
				constants[id + 1] = { 2, n }
				numberIds[n] = id
			end
			return id
		end

		local function allocate(count)
			local reg = freeReg
			freeReg += count
			if freeReg > MAX_REGISTERS then
				fail(format("Out of registers when trying to allocate %d registers: exceeded limit %d", count, MAX_REGISTERS))
			end
			if freeReg > maxStack then
				maxStack = freeReg
			end
			return reg
		end

		-- Jumps: emitted with offset 0, patched once the target is known. A
		-- target more than 32,767 instructions away is fixed at the end (see
		-- expandJumps).
		local jumpTargets = {} -- jump instruction -> its target
		local hasLongJumps = false
		local function here()
			return #code + 1
		end
		local function patch(at, target)
			jumpTargets[at] = target
			local offset = target - (at + 1)
			if offset < -32768 or offset > 32767 then
				hasLongJumps = true
				return
			end
			code[at] = bor(band(code[at], 0xffff), lshift(band(offset, 0xffff), 16))
		end
		local function patchAll(list, target)
			for _, at in list do
				patch(at, target)
			end
		end
		local function jumpBack(op, a, target)
			local at = emitAD(op, a, 0)
			patch(at, target)
			return at
		end

		------------------------------------------------------------ scopes

		local function activate(var, reg)
			activeCount += 1
			active[activeCount] = var
			varReg[var] = reg
			if reg + 1 > localTop then
				localTop = reg + 1
			end
		end

		local function openScope()
			return { count = activeCount, top = localTop }
		end

		-- Whether a local declared since `scope` was opened is captured by
		-- reference, so that leaving the scope must close it.
		local function needsClose(scope)
			for i = scope.count + 1, activeCount do
				local var = active[i]
				if var.captured and var.written then
					return true
				end
			end
			return false
		end

		-- Before returning: Luau's RETURN leaves upvalues open, so every local
		-- captured by reference is closed first.
		local function closeForReturn()
			for i = 1, activeCount do
				local var = active[i]
				if var.captured and var.written then
					emitABC("CLOSEUPVALS", varReg[var], 0, 0)
					return
				end
			end
		end

		local function closeScope(scope, emitClose)
			if emitClose and needsClose(scope) then
				emitABC("CLOSEUPVALS", scope.top, 0, 0)
			end
			activeCount, localTop = scope.count, scope.top
			freeReg = localTop
		end

		------------------------------------------------------------ expressions

		local exprTo, exprAny, exprMulti, compileCall, condition, block, operand, importOf

		local function loadNumber(n, target)
			if n == math.floor(n) and n >= -32768 and n <= 32767 and not (n == 0 and 1 / n < 0) then
				emitAD("LOADN", target, n)
			else
				local id = numberConstant(n)
				if id <= 32767 then
					emitAD("LOADK", target, id)
				else
					emitAD("LOADKX", target, 0)
					emit(id)
				end
			end
		end

		local function loadConstant(value, target)
			local kind = type(value)
			if value == nil then
				emitABC("LOADNIL", target, 0, 0)
			elseif kind == "boolean" then
				emitABC("LOADB", target, if value then 1 else 0, 0)
			elseif kind == "number" then
				loadNumber(value, target)
			else
				local id = stringConstant(value)
				if id <= 32767 then
					emitAD("LOADK", target, id)
				else
					emitAD("LOADKX", target, 0)
					emit(id)
				end
			end
		end

		-- A key that fits in the instruction: ("string", constant id),
		-- ("number", n) for 1..256, or nil.
		local function constantKey(key)
			local isConstant, value = constantOf(key)
			if isConstant then
				if type(value) == "string" then
					return "string", stringConstant(value)
				elseif type(value) == "number" and value >= 1 and value <= 256 and value == math.floor(value) then
					return "number", value
				end
			end
			return nil
		end

		local function closure(fnNode, target)
			local id = compileFunction(fnNode)
			if #children >= 32768 then
				-- NEWCLOSURE numbers a function's children in 16 signed bits.
				-- Luau's own compiler refuses the same code with this message.
				fail("Exceeded closure limit; simplify the code to compile")
			end
			children[#children + 1] = id
			if canShare(fnNode) then
				emitAD("DUPCLOSURE", target, constant("c" .. id, 6, id))
			else
				emitAD("NEWCLOSURE", target, #children - 1)
			end
			local map = upvalueMap(fnNode)
			for i, desc in fnNode.upvals do
				if not map[i] then
					continue -- a constant
				elseif desc.fromParentLocal then
					local var = fnNode.upvalueVars[i]
					emitABC("CAPTURE", if var.written then CAPTURE_REF else CAPTURE_VAL, varReg[var], 0)
				else
					emitABC("CAPTURE", CAPTURE_UPVAL, upvalueIndex[desc.index] - 1, 0)
				end
			end
		end

		-- Operands of a concatenation chain (`a .. b .. c` is a .. (b .. c)),
		-- and the line of its last operand, where Luau reports an error.
		local function concatOperands(node, list)
			list[#list + 1] = node.left
			local right = node.right
			if right.k == "Binary" and right.op == ".." then
				return concatOperands(right, list)
			end
			list[#list + 1] = right
			return list, node.line
		end

		-- Luau's DUPTABLE for a table of 1 to 32 `name = value` items, from
		-- version 7 on: a template with every key, holding the value of
		-- each key whose every value is a constant (so that no register or
		-- instruction is needed for it). Returns the keys the template
		-- holds values for, or nil when the table is not made this way.
		local function tableTemplate(items, target)
			if version < 14 or not optimize or #items == 0 or #items > 32 then
				return nil
			end
			local keys, settled, values = {}, {}, {}
			for _, item in items do
				if not item.record then
					return nil
				end
				local key = item.key.value
				if settled[key] == nil then
					keys[#keys + 1] = key
					settled[key] = true
				end
				local isConstant, value = constantOf(item.value)
				if isConstant then
					values[key] = { value }
				else
					settled[key] = false
				end
			end
			local entries, any = {}, false
			for i, key in keys do
				local valueId = -1
				if settled[key] then
					any = true
					local value = values[key][1]
					if value == nil then
						valueId = constant("nil", 0, 0)
					elseif type(value) == "boolean" then
						valueId = constant(tostring(value), 1, if value then 1 else 0)
					elseif type(value) == "number" then
						valueId = numberConstant(value)
					else
						valueId = stringConstant(value)
					end
				end
				entries[i] = { stringConstant(key), valueId }
			end
			local shape = {}
			for i, entry in entries do
				shape[i] = (if any then entry[1] .. "=" .. entry[2] else tostring(entry[1]))
			end
			local tag = if any then 8 else 5
			local id = constant("t" .. tag .. ":" .. table.concat(shape, ","), tag, entries)
			if id > 32767 then
				return nil
			end
			emitAD("DUPTABLE", target, id)
			return settled
		end

		local function compileTable(node, target)
			local items = node.items
			local settled = tableTemplate(items, target)
			if settled then
				for _, item in items do
					if not settled[item.key.value] then
						local saved = freeReg
						emitKeyed("SETTABLEKS", exprAny(item.value), target, stringConstant(item.key.value))
						freeReg = saved
					end
				end
				return
			end
			local hashCount, arrayCount = 0, 0
			for _, item in items do
				if item.key then
					hashCount += 1
				else
					arrayCount += 1
				end
			end
			local hashLog = 0
			while lshift(1, hashLog) < hashCount do
				hashLog += 1
			end
			emitABC("NEWTABLE", target, if hashCount == 0 then 0 else hashLog + 1, 0)
			emit(arrayCount)
			local pendingBase, pending, nextIndex = 0, 0, 1
			local function flush()
				if pending > 0 then
					emitABC("SETLIST", target, pendingBase, pending + 1)
					emit(nextIndex)
					nextIndex += pending
					pending = 0
					freeReg = pendingBase
				end
			end
			for i, item in items do
				if item.key == nil then
					if pending == 0 then
						pendingBase = freeReg
					end
					if i == #items and isMultiValue(item.value) then
						exprMulti(item.value, allocate(1), -1)
						emitABC("SETLIST", target, pendingBase, 0)
						emit(nextIndex)
						pending = 0
						freeReg = pendingBase
					else
						exprTo(item.value, allocate(1))
						pending += 1
						if pending == 16 then
							flush()
						end
					end
				else
					flush()
					local saved = freeReg
					local keyKind, keyValue = constantKey(item.key)
					if keyKind == "string" then
						local value = exprAny(item.value)
						emitKeyed("SETTABLEKS", value, target, keyValue)
					elseif keyKind == "number" then
						local value = exprAny(item.value)
						emitABC("SETTABLEN", value, target, keyValue - 1)
					else
						local key = exprAny(item.key)
						local value = exprAny(item.value)
						emitABC("SETTABLE", value, target, key)
					end
					freeReg = saved
				end
			end
			flush()
		end

		local function interpolated(node, target)
			-- As Luau does, a part that is a constant string goes into the
			-- format string itself.
			local parts, values = {}, {}
			for i, s in node.strings do
				parts[#parts + 1] = (string.gsub(s, "%%", "%%%%"))
				local e = node.exprs[i]
				if e then
					local isConstant, value = constantOf(e)
					if isConstant and type(value) == "string" then
						parts[#parts + 1] = (string.gsub(value, "%%", "%%%%"))
					else
						parts[#parts + 1] = "%*"
						values[#values + 1] = e
					end
				end
			end
			local base = allocate(2)
			emitAD("LOADK", base, stringConstant(table.concat(parts)))
			for _, e in values do
				exprTo(e, allocate(1))
			end
			emitKeyed("NAMECALL", base, base, stringConstant("format"))
			emitABC("CALL", base, #values + 2, 2)
			if target ~= base then
				emitABC("MOVE", target, base, 0)
			end
		end


		-- For a global or a field of one, up to two levels (`print`,
		-- `math.floor`, `a.b.c`), with no getfenv or setfenv in the script:
		-- the import constant and the word GETIMPORT carries, as Luau makes
		-- them.
		function importOf(node)
			if fenvUsed or not optimize then
				return nil
			end
			local names = {}
			while node.k == "Index" do
				local key = node.key
				if key.k ~= "Const" or type(key.value) ~= "string" or node.bracket then
					return nil
				end
				table.insert(names, 1, key.value)
				node = node.obj
			end
			-- Luau resolves an import when the script loads, so a global
			-- the script assigns is read each time instead.
			if node.k ~= "Global" or #names > 2 or writtenGlobals[node.name] then
				return nil
			end
			table.insert(names, 1, node.name)
			local path = lshift(#names, 30)
			local key = "i"
			for i, name in names do
				local id = stringConstant(name)
				if id >= 1024 then
					return nil
				end
				path = bor(path, lshift(id, 20 - (i - 1) * 10))
				key ..= "." .. name
			end
			local id = constant(key, 4, path)
			if id > 32767 then
				return nil
			end
			return id, path
		end

		-- The value of `node` in register `target`.
		exprTo = function(node, target)
			local k = node.k
			local saved = freeReg
			if FOLDABLE[k] then
				local isConstant, value = constantOf(node)
				if isConstant then
					loadConstant(value, target)
					return
				end
			end
			if k == "Const" then
				loadConstant(node.value, target)
			elseif k == "LocalVar" then
				local reg = varReg[node.var]
				if reg ~= target then
					emitABC("MOVE", target, reg, 0)
				end
			elseif k == "Upvalue" then
				emitABC("GETUPVAL", target, upvalueIndex[node.index] - 1, 0)
			elseif k == "Global" then
				local id, path = importOf(node)
				if id then
					emitAD("GETIMPORT", target, id)
					emit(path)
				else
					emitKeyed("GETGLOBAL", target, 0, stringConstant(node.name))
				end
			elseif k == "Vararg" then
				emitABC("GETVARARGS", target, 2, 0)
			elseif k == "Index" and importOf(node) then
				-- `math.floor`: one instruction, which Luau resolves once.
				local id, path = importOf(node)
				line = node.line or line
				emitAD("GETIMPORT", target, id)
				emit(path)
			elseif k == "Index" then
				-- As Luau does: `t.name` may build `t` in `target`, `t[key]`
				-- builds it in a register of its own.
				local obj = if node.bracket then exprAny(node.obj) else operand(node.obj, target)
				local keyKind, keyValue = constantKey(node.key)
				if keyKind == nil then
					local key = exprAny(node.key)
					line = node.line or line
					emitABC("GETTABLE", target, obj, key)
				else
					line = node.line or line
					if keyKind == "string" then
						emitKeyed("GETTABLEKS", target, obj, keyValue)
					else
						emitABC("GETTABLEN", target, obj, keyValue - 1)
					end
				end
			elseif k == "Call" or k == "Method" or k == "Interpolated" then
				-- A call puts its result where the function was: build it in
				-- `target` itself when that is the newest temporary.
				local onTop = target >= localTop and target == freeReg - 1
				if k == "Interpolated" then
					if onTop then
						freeReg = target
					end
					interpolated(node, target)
				else
					local base = compileCall(node, 1, if onTop then target else nil)
					if base ~= target then
						emitABC("MOVE", target, base, 0)
					end
				end
			elseif k == "Function" then
				closure(node, target)
			elseif k == "Paren" then
				exprTo(node.inner, target)
			elseif k == "Binary" then
				local op = node.op
				if op == "and" or op == "or" then
					exprTo(node.left, target)
					local skip = emitAD(if op == "and" then "JUMPIFNOT" else "JUMPIF", target, 0)
					exprTo(node.right, target)
					patch(skip, here())
				elseif op == ".." then
					local operands, lastLine = concatOperands(node, {})
					-- One CONCAT joins consecutive registers, as Luau allocates
					-- them: all at once, each operand then free to use the
					-- registers above its own (they are not written yet).
					local count = #operands
					local base = allocate(count)
					for i = 0, count - 1 do
						freeReg = base + i + 1
						exprTo(operands[i + 1], base + i)
					end
					freeReg = base + count
					line = lastLine or line
					emitABC("CONCAT", target, base, base + count - 1)
				elseif COMPARISON[op] then
					local jumps = condition(node, true)
					emitABC("LOADB", target, 0, 1)
					patchAll(jumps, here())
					emitABC("LOADB", target, 1, 0)
				else
					-- As Luau does: each operand in a register of its own,
					-- or a constant number in the instruction.
					local function constantNumber(e)
						local isConstant, value = constantOf(e)
						if isConstant and type(value) == "number" then
							return numberConstant(value)
						end
						return nil
					end
					local id = constantNumber(node.right)
					if id and id <= 255 then
						local left = exprAny(node.left)
						line = node.line or line
						emitABC(ARITHMETIC_LOP[op] .. "K", target, left, id)
					else
						local leftId = if op == "-" or op == "/" then constantNumber(node.left) else nil
						if leftId and leftId <= 255 then
							local rightReg = exprAny(node.right)
							line = node.line or line
							emitABC(if op == "-" then "SUBRK" else "DIVRK", target, leftId, rightReg)
						else
							local left = exprAny(node.left)
							local rightReg = exprAny(node.right)
							line = node.line or line
							emitABC(ARITHMETIC_LOP[op], target, left, rightReg)
						end
					end
				end
			elseif k == "Unary" then
				-- As Luau does: the operand in a register of its own.
				local value = exprAny(node.operand)
				line = node.line or line
				emitABC(if node.op == "not" then "NOT" elseif node.op == "-" then "MINUS" else "LENGTH", target, value, 0)
			elseif k == "Table" then
				compileTable(node, target)
			elseif k == "IfExpr" then
				-- As Luau does, a branch whose condition is known is either
				-- the only one compiled from there on or left out.
				local exits = {}
				local settled = false
				for i, cond in node.conds do
					local condConstant, condValue = constantOf(cond)
					if condConstant then
						if condValue ~= nil and condValue ~= false then
							exprTo(node.values[i], target)
							settled = true
							break
						end
						continue
					end
					local otherwise = condition(cond, false)
					exprTo(node.values[i], target)
					exits[#exits + 1] = emitAD("JUMP", 0, 0)
					patchAll(otherwise, here())
				end
				if not settled then
					exprTo(node.elseValue, target)
				end
				patchAll(exits, here())
			elseif k == "IfLocalExpr" then
				-- As Luau compiles it: the local gets a register of its own,
				-- seen only by the then value.
				local scope = openScope()
				local reg = allocate(1)
				exprTo(node.init, reg)
				activate(node.var, reg)
				local otherwise = condition({ k = "LocalVar", var = node.var }, false)
				exprTo(node.value, target)
				closeScope(scope, true)
				local exit = emitAD("JUMP", 0, 0)
				patchAll(otherwise, here())
				freeReg = saved
				exprTo(node.elseValue, target)
				patch(exit, here())
			else
				error("cannot compile " .. tostring(k))
			end
			freeReg = saved
		end

		-- A register holding the value of `node` as an operand of an
		-- operation whose result goes to `target`: a local's own register, or
		-- `target` itself when it is a temporary (so that `a + b + c` and
		-- `t.x.y.z` use one register however long they are), or else a new
		-- temporary.
		operand = function(node, target)
			if node.k == "LocalVar" and varReg[node.var] then
				return varReg[node.var]
			elseif target >= localTop then
				exprTo(node, target)
				return target
			end
			return exprAny(node)
		end

		-- A register holding the value of `node`: a local's own register, or
		-- a new temporary.
		exprAny = function(node)
			if node.k == "LocalVar" and varReg[node.var] then
				return varReg[node.var]
			end
			local reg = allocate(1)
			exprTo(node, reg)
			freeReg = reg + 1
			return reg
		end

		-- `count` values of `node` (all of them for -1) from register
		-- `target`, which must be the newest temporary.
		exprMulti = function(node, target, count)
			local k = node.k
			if k == "Call" or k == "Method" then
				compileCall(node, count, target)
			elseif k == "Vararg" then
				emitABC("GETVARARGS", target, count + 1, 0)
			else
				exprTo(node, target)
				for i = 1, count - 1 do
					emitABC("LOADNIL", target + i, 0, 0)
				end
			end
			if count > 0 then
				freeReg = target + count
				if freeReg > maxStack then
					maxStack = freeReg
				end
			end
		end

		-- Evaluates `exprs` into registers from `base` (the next free one),
		-- giving exactly `want` values, or every value for -1.
		local function exprList(exprs, base, want)
			freeReg = base
			local count = #exprs
			for i, e in exprs do
				if i == count and isMultiValue(e) then
					local needed = if want < 0 then -1 else math.max(want - (i - 1), 0)
					exprMulti(e, allocate(1), needed)
					if needed >= 0 then
						freeReg = base + math.max(want, i - 1 + needed)
					end
					return
				end
				exprTo(e, allocate(1))
			end
			for i = count, want - 1 do
				emitABC("LOADNIL", allocate(1), 0, 0)
			end
		end

		-- Calls `node` with its function in `base` (default: the next free
		-- register) and the arguments after it. Returns `base`, where the
		-- `results` results (-1: all) start.
		compileCall = function(node, results, base)
			if base == nil then
				base = freeReg
			end
			freeReg = base
			allocate(1)
			local isMethod = node.k == "Method"
			local objReg
			if isMethod then
				if node.obj.k == "LocalVar" and varReg[node.obj.var] then
					objReg = varReg[node.obj.var]
				else
					-- As Luau does: the object goes where the function will,
					-- so that a chain `o:a():b():c()` needs no more registers
					-- however long it is.
					objReg = base
					exprTo(node.obj, objReg)
				end
				allocate(1)
			else
				exprTo(node.fn, base)
			end
			local args = node.args
			local argCount = #args + (if isMethod then 1 else 0)
			for i, arg in args do
				if i == #args and isMultiValue(arg) then
					exprMulti(arg, allocate(1), -1)
					argCount = -1
				else
					exprTo(arg, allocate(1))
				end
			end
			line = node.line or line
			if isMethod then
				emitKeyed("NAMECALL", base, objReg, stringConstant(node.name))
			end
			emitABC("CALL", base, argCount + 1, results + 1)
			freeReg = base + math.max(results, 0)
			return base
		end

		-- Emits jumps taken when the truth of `node` is `when`, and returns
		-- them; otherwise execution falls through.
		condition = function(node, when)
			local k = node.k
			local isConstant, value = k == "Const", node.value
			if FOLDABLE[k] then
				isConstant, value = constantOf(node)
			end
			if isConstant then
				if (value ~= nil and value ~= false) == when then
					return { emitAD("JUMP", 0, 0) }
				end
				return {}
			elseif k == "Paren" then
				return condition(node.inner, when)
			elseif k == "Unary" and node.op == "not" then
				return condition(node.operand, not when)
			elseif k == "Binary" then
				local op = node.op
				if op == "and" or op == "or" then
					if (op == "and") ~= when then
						-- and/false, or/true: either side settles it.
						local jumps = condition(node.left, when)
						for _, at in condition(node.right, when) do
							jumps[#jumps + 1] = at
						end
						return jumps
					end
					local skip = condition(node.left, not when)
					local jumps = condition(node.right, when)
					patchAll(skip, here())
					return jumps
				elseif COMPARISON[op] then
					local saved = freeReg
					local isEquality = op == "==" or op == "~="
					local leftNode, rightNode = node.left, node.right
					-- As Luau does: `==` and `~=` with a constant on either
					-- side compare against the constant itself (JUMPXEQK*).
					local rightConstant, rightValue = constantOf(rightNode)
					if isEquality and not rightConstant then
						rightConstant, rightValue = constantOf(leftNode)
						if rightConstant then
							leftNode, rightNode = rightNode, leftNode
						end
					end
					local left = exprAny(leftNode)
					if isEquality and rightConstant then
						freeReg = saved
						local kind, id = type(rightValue), 0
						local name = if rightValue == nil
							then "JUMPXEQKNIL"
							elseif kind == "boolean" then "JUMPXEQKB"
							elseif kind == "number" then "JUMPXEQKN"
							else "JUMPXEQKS"
						if kind == "boolean" then
							id = if rightValue then 1 else 0
						elseif kind == "number" then
							id = numberConstant(rightValue)
						elseif kind == "string" then
							id = stringConstant(rightValue)
						end
						-- The high bit of the AUX word: jump when not equal.
						local flip = if (op == "==") ~= when then 0x80000000 else 0
						line = node.line or line
						local at = emitAD(name, left, 0)
						emit(bor(id, flip))
						return { at }
					end
					local right = exprAny(rightNode)
					freeReg = saved
					if op == ">" or op == ">=" then
						left, right = right, left
						op = if op == ">" then "<" else "<="
					end
					local name
					if op == "==" or op == "~=" then
						name = if (op == "==") == when then "JUMPIFEQ" else "JUMPIFNOTEQ"
					elseif op == "<" then
						name = if when then "JUMPIFLT" else "JUMPIFNOTLT"
					else
						name = if when then "JUMPIFLE" else "JUMPIFNOTLE"
					end
					line = node.line or line
					local at = emitAD(name, left, 0)
					emit(right)
					return { at }
				end
			end
			local saved = freeReg
			local reg = exprAny(node)
			freeReg = saved
			return { emitAD(if when then "JUMPIF" else "JUMPIFNOT", reg, 0) }
		end

		------------------------------------------------------------ assignments

		-- Evaluates the parts of an assignment target and returns how to store
		-- into it.
		-- `assigned`: locals the same statement assigns, whose registers must
		-- not stand for a table or key that is read before them.
		local function lvalue(target, assigned)
			local function part(node)
				if assigned and node.k == "LocalVar" and assigned[node.var] then
					local reg = allocate(1)
					emitABC("MOVE", reg, varReg[node.var], 0)
					return reg
				end
				return exprAny(node)
			end
			local k = target.k
			if k == "LocalVar" then
				return { kind = "local", reg = varReg[target.var] }
			elseif k == "Upvalue" then
				return { kind = "upvalue", index = upvalueIndex[target.index] - 1 }
			elseif k == "Global" then
				return { kind = "global", id = stringConstant(target.name) }
			end
			local obj = part(target.obj)
			local keyKind, keyValue = constantKey(target.key)
			if keyKind == "string" then
				return { kind = "field", obj = obj, id = keyValue, line = target.line }
			elseif keyKind == "number" then
				return { kind = "number", obj = obj, n = keyValue, line = target.line }
			end
			return { kind = "index", obj = obj, key = part(target.key), line = target.line }
		end

		local function store(place, value)
			local kind = place.kind
			if kind == "local" then
				if place.reg ~= value then
					emitABC("MOVE", place.reg, value, 0)
				end
			elseif kind == "upvalue" then
				emitABC("SETUPVAL", value, place.index, 0)
			elseif kind == "global" then
				emitKeyed("SETGLOBAL", value, 0, place.id)
			else
				line = place.line or line
				if kind == "field" then
					emitKeyed("SETTABLEKS", value, place.obj, place.id)
				elseif kind == "number" then
					emitABC("SETTABLEN", value, place.obj, place.n - 1)
				else
					emitABC("SETTABLE", value, place.obj, place.key)
				end
			end
		end

		-- The current value of an assignment target, for compound assignment.
		local function load(place, target)
			local kind = place.kind
			if kind == "upvalue" then
				emitABC("GETUPVAL", target, place.index, 0)
			elseif kind == "global" then
				emitKeyed("GETGLOBAL", target, 0, place.id)
			else
				line = place.line or line
				if kind == "field" then
					emitKeyed("GETTABLEKS", target, place.obj, place.id)
				elseif kind == "number" then
					emitABC("GETTABLEN", target, place.obj, place.n - 1)
				else
					emitABC("GETTABLE", target, place.obj, place.key)
				end
			end
		end

		-- Whether `node` can be compiled straight into a local's register:
		-- it reads everything it needs before writing its result.
		local function writesLast(node)
			local k = node.k
			if k == "Paren" then
				return writesLast(node.inner)
			elseif k == "Binary" then
				return node.op ~= "and" and node.op ~= "or"
			end
			return k ~= "Table" and k ~= "IfExpr" and k ~= "IfLocalExpr"
		end

		------------------------------------------------------------ statements

		local function breakOrContinue(isBreak)
			local loop = loops[#loops]
			if isBreak or not loop.continueFrom then
				if needsClose(loop.scope) then
					emitABC("CLOSEUPVALS", loop.scope.top, 0, 0)
				end
			else
				-- In repeat..until, continue leaves open the locals declared
				-- directly in the body before the statement holding the first
				-- continue: the condition it jumps to may still use them.
				loop.continued = true
				for i = loop.continueFrom + 1, activeCount do
					local var = active[i]
					if var.captured and var.written then
						emitABC("CLOSEUPVALS", varReg[var], 0, 0)
						break
					end
				end
			end
			local at = emitAD("JUMP", 0, 0)
			local list = if isBreak then loop.breaks else loop.continues
			list[#list + 1] = at
		end

		local function statement(node)
			local k = node.k
			line = node.line or line
			if k == "Local" then
				local vars = node.vars
				-- Constant locals take no register and need no code: their
				-- uses are the constants (any value past the last local
				-- would still have to run).
				local redundant = #node.exprs <= #vars
				for _, var in vars do
					redundant = redundant and isConstantVar(var) and not var.exported
				end
				if redundant then
					return
				end
				local base = freeReg
				if #node.exprs == 0 then
					for i = 1, #vars do
						emitABC("LOADNIL", allocate(1), 0, 0)
					end
				else
					exprList(node.exprs, base, #vars)
				end
				for i, var in vars do
					activate(var, base + i - 1)
				end
				freeReg = localTop
			elseif k == "LocalFunction" then
				local reg = allocate(1)
				activate(node.var, reg)
				closure(node.func, reg)
			elseif k == "Assign" then
				local targets, exprs = node.targets, node.exprs
				if #targets == 1 and #exprs == 1 then
					local target, value = targets[1], exprs[1]
					if target.k == "LocalVar" and writesLast(value) then
						exprTo(value, varReg[target.var])
					else
						local place = lvalue(target)
						store(place, exprAny(value))
					end
				else
					local assigned = {}
					for _, target in targets do
						if target.k == "LocalVar" then
							assigned[target.var] = true
						end
					end
					local places = {}
					for i, target in targets do
						places[i] = lvalue(target, assigned)
					end
					local base = freeReg
					exprList(exprs, base, #targets)
					line = node.line or line
					for i, place in places do
						store(place, base + i - 1)
					end
				end
			elseif k == "CompoundAssign" then
				local place = lvalue(node.target)
				local current
				if place.kind == "local" then
					current = place.reg
				else
					current = allocate(1)
					load(place, current)
				end
				local op = node.op
				if op == ".." then
					local base = allocate(2)
					emitABC("MOVE", base, current, 0)
					exprTo(node.value, base + 1)
					line = node.line or line
					emitABC("CONCAT", current, base, base + 1)
				else
					local value = node.value
					local id = if value.k == "Const" and type(value.value) == "number" then numberConstant(value.value) else nil
					if id and id <= 255 then
						line = node.line or line
						emitABC(ARITHMETIC_LOP[op] .. "K", current, current, id)
					else
						local valueReg = exprAny(value)
						line = node.line or line
						emitABC(ARITHMETIC_LOP[op], current, current, valueReg)
					end
				end
				if place.kind ~= "local" then
					store(place, current)
				end
			elseif k == "CallStatement" then
				compileCall(node.call, 0)
			elseif k == "Do" then
				block(node.body)
			elseif k == "If" then
				local exits = {}
				local count = #node.conds
				for i, cond in node.conds do
					local otherwise = condition(cond, false)
					block(node.blocks[i])
					if (i < count or node.elseBlock) and not (optimize and terminates(node.blocks[i])) then
						exits[#exits + 1] = emitAD("JUMP", 0, 0)
					end
					patchAll(otherwise, here())
				end
				if node.elseBlock then
					block(node.elseBlock)
				end
				patchAll(exits, here())
			elseif k == "While" then
				local start = here()
				local exit = condition(node.cond, false)
				local scope = openScope()
				local loop = { scope = scope, breaks = {}, continues = {} }
				loops[#loops + 1] = loop
				for _, s in node.body do
					statement(s)
					freeReg = localTop
				end
				loops[#loops] = nil
				patchAll(loop.continues, here())
				closeScope(scope, true)
				jumpBack("JUMPBACK", 0, start)
				patchAll(exit, here())
				patchAll(loop.breaks, here())
			elseif k == "Repeat" then
				local start = here()
				local scope = openScope()
				local loop = { scope = scope, breaks = {}, continues = {}, continueFrom = scope.count }
				loops[#loops + 1] = loop
				for _, s in node.body do
					statement(s)
					freeReg = localTop
					if not loop.continued then
						loop.continueFrom = activeCount
					end
				end
				loops[#loops] = nil
				patchAll(loop.continues, here())
				local close = needsClose(scope)
				local exit = condition(node.cond, true)
				if close then
					emitABC("CLOSEUPVALS", scope.top, 0, 0)
				end
				jumpBack("JUMPBACK", 0, start)
				patchAll(exit, here())
				closeScope(scope, true)
				patchAll(loop.breaks, here())
			elseif k == "NumericFor" then
				local base = allocate(3)
				exprTo(node.start, base + 2)
				exprTo(node.limit, base)
				if node.step then
					exprTo(node.step, base + 1)
				else
					emitAD("LOADN", base + 1, 1)
				end
				line = node.line or line
				local prep = emitAD("FORNPREP", base, 0)
				local outer = openScope()
				localTop = base + 3
				local scope = openScope()
				local body = here()
				local var = node.var
				if var.written then
					local copy = allocate(1)
					emitABC("MOVE", copy, base + 2, 0)
					activate(var, copy)
				else
					activate(var, base + 2)
				end
				local loop = { scope = scope, breaks = {}, continues = {} }
				loops[#loops + 1] = loop
				for _, s in node.body do
					statement(s)
					freeReg = localTop
				end
				loops[#loops] = nil
				patchAll(loop.continues, here())
				closeScope(scope, true)
				line = node.line or line
				jumpBack("FORNLOOP", base, body)
				patch(prep, here())
				patchAll(loop.breaks, here())
				closeScope(outer, false)
			elseif k == "GenericFor" then
				local base = freeReg
				exprList(node.exprs, base, 3)
				freeReg = base + 3
				line = node.line or line
				local prep = emitAD("FORGPREP", base, 0)
				local outer = openScope()
				localTop = base + 3
				local scope = openScope()
				local varCount = #node.vars
				local first = allocate(math.max(varCount, 2))
				for i, var in node.vars do
					activate(var, first + i - 1)
				end
				localTop = first + math.max(varCount, 2)
				local body = here()
				local loop = { scope = scope, breaks = {}, continues = {} }
				loops[#loops + 1] = loop
				for _, s in node.body do
					statement(s)
					freeReg = localTop
				end
				loops[#loops] = nil
				patchAll(loop.continues, here())
				closeScope(scope, true)
				patch(prep, here())
				line = node.line or line
				jumpBack("FORGLOOP", base, body)
				emit(varCount)
				patchAll(loop.breaks, here())
				closeScope(outer, false)
			elseif k == "Return" then
				local exprs = node.exprs
				local count = #exprs
				if count == 0 then
					closeForReturn()
					emitABC("RETURN", 0, 1, 0)
				elseif count == 1 and not isMultiValue(exprs[1]) then
					local reg = exprAny(exprs[1])
					closeForReturn()
					emitABC("RETURN", reg, 2, 0)
				else
					local base = freeReg
					exprList(exprs, base, -1)
					line = node.line or line
					closeForReturn()
					emitABC("RETURN", base, if isMultiValue(exprs[count]) then 0 else count + 1, 0)
				end
			elseif k == "Break" then
				breakOrContinue(true)
			elseif k == "Continue" then
				breakOrContinue(false)
			else
				error("cannot compile " .. tostring(k))
			end
		end

		block = function(list)
			local scope = openScope()
			for _, s in list do
				statement(s)
				freeReg = localTop
			end
			closeScope(scope, true)
		end

		------------------------------------------------------------ the function

		local params = node.params
		for i, var in params do
			activate(var, allocate(1))
		end
		if node.isVararg then
			emitABC("PREPVARARGS", #params, 0, 0)
		end
		for _, s in node.body do
			statement(s)
			freeReg = localTop
		end
		if not (optimize and terminates(node.body)) then
			closeForReturn()
			emitABC("RETURN", 0, 1, 0)
		end

		-- As Luau does: an unconditional jump that is too long becomes JUMPX
		-- (24-bit offset); any other jumps to a JUMPX placed right after it,
		-- which the next instruction steps over.
		if hasLongJumps then
			local long = {}
			-- Instructions followed by an AUX word, among those emitted here.
			local function wordsOf(op)
				return if LOP_HAS_AUX[op] then 2 else 1
			end
			local function fits(offset)
				return offset >= -32768 and offset <= 32767
			end
			local newIndex = {}
			while true do
				local shift = 0
				local i = 1
				while i <= #code do
					local op = band(code[i], 255)
					local width = wordsOf(op)
					for w = 0, width - 1 do
						newIndex[i + w] = i + w + shift
					end
					if long[i] and op ~= LOP.JUMP and op ~= LOP.JUMPBACK then
						shift += 2 -- a JUMP and a JUMPX after the jump and its AUX word
					end
					i += width
				end
				newIndex[#code + 1] = #code + 1 + shift
				local grew = false
				for at, target in jumpTargets do
					if not long[at] and not fits(newIndex[target] - (newIndex[at] + 1)) then
						long[at] = true
						grew = true
					end
				end
				if not grew then
					break
				end
			end
			local newCode, newLines = {}, {}
			local function put(word, wordLine)
				newCode[#newCode + 1] = word
				newLines[#newLines + 1] = wordLine
			end
			local i = 1
			while i <= #code do
				local word, op = code[i], band(code[i], 255)
				local target = jumpTargets[i]
				local width = wordsOf(op)
				if target and long[i] and (op == LOP.JUMP or op == LOP.JUMPBACK) then
					local at = #newCode + 1
					put(bor(LOP.JUMPX, lshift(band(newIndex[target] - (at + 1), 0xffffff), 8)), lines[i])
				elseif target and long[i] then
					local at = #newCode + 1
					put(bor(band(word, 0xffff), lshift(width, 16)), lines[i]) -- to the JUMPX
					if width == 2 then
						put(code[i + 1], lines[i])
					end
					put(bor(LOP.JUMP, lshift(1, 16)), lines[i]) -- not taken: over the JUMPX
					local jumpx = #newCode + 1
					put(bor(LOP.JUMPX, lshift(band(newIndex[target] - (jumpx + 1), 0xffffff), 8)), lines[i])
					assert(jumpx == at + width + 1)
				else
					local at = #newCode + 1
					if target then
						word = bor(band(word, 0xffff), lshift(band(newIndex[target] - (at + 1), 0xffff), 16))
					end
					put(word, lines[i])
					if width == 2 then
						put(code[i + 1], lines[i + 1])
					end
				end
				i += width
			end
			code, lines = newCode, newLines
		end

		local name = node.name
		if name == "main chunk" then
			name = nil
		elseif name then
			name = string.match(name, "[^.:]+$")
		end
		local id = #protos
		protos[id + 1] = {
			maxStack = maxStack,
			numParams = #params,
			numUpvalues = upvalueCount,
			isVararg = node.isVararg,
			code = code,
			lines = lines,
			constants = constants,
			children = children,
			lineDefined = if node.line and node.line > 0 then node.line else 1,
			flags = if node.usesExport then 16 else 0, -- LPF_USES_EXPORT: the main chunk returns its exports
			name = if name then stringId(name) else 0,
		}
		return id
	end

	local mainId = compileFunction(main)

	------------------------------------------------------------ writing

	-- A buffer that doubles when full.
	local out, size = buffer.create(4096), 0
	local function reserve(count)
		local capacity = buffer.len(out)
		if size + count > capacity then
			repeat
				capacity *= 2
			until size + count <= capacity
			local grown = buffer.create(capacity)
			buffer.copy(grown, 0, out, 0, size)
			out = grown
		end
	end
	local function byte(n)
		reserve(1)
		buffer.writeu8(out, size, n)
		size += 1
	end
	local function varint(n)
		reserve(5)
		repeat
			local low = n % 128
			n = (n - low) / 128
			buffer.writeu8(out, size, if n > 0 then low + 128 else low)
			size += 1
		until n == 0
	end
	local function u32(n)
		reserve(4)
		buffer.writeu32(out, size, n)
		size += 4
	end
	local function text(s)
		reserve(#s)
		buffer.writestring(out, size, s)
		size += #s
	end

	-- Line numbers: one byte per instruction, an offset from the lowest
	-- line of its span (2^gapLog instructions), as Luau writes them.
	local function writeLines(lines)
		local count = #lines
		local span = lshift(1, 24)
		local offset = 1
		while offset <= count do
			local low, high = lines[offset], lines[offset]
			local nextIndex = offset
			while nextIndex <= count and nextIndex < offset + span do
				low, high = math.min(low, lines[nextIndex]), math.max(high, lines[nextIndex])
				if high - low > 255 then
					break
				end
				nextIndex += 1
			end
			if nextIndex <= count and nextIndex - offset < span then
				local length = nextIndex - offset
				local log = 0
				while lshift(1, log + 1) <= length do
					log += 1
				end
				span = lshift(1, log)
			end
			offset += span
		end
		local gapLog = 0
		while lshift(1, gapLog) < span do
			gapLog += 1
		end
		local baselines = {}
		for start = 1, count, span do
			local low = lines[start]
			for i = start, math.min(start + span - 1, count) do
				low = math.min(low, lines[i])
			end
			baselines[#baselines + 1] = low
		end
		byte(gapLog)
		local last = 0
		for i = 1, count do
			local delta = lines[i] - baselines[rshift(i - 1, gapLog) + 1]
			byte(band(delta - last, 255))
			last = delta
		end
		local lastLine = 0
		for _, baseline in baselines do
			reserve(4)
			buffer.writei32(out, size, baseline - lastLine)
			size += 4
			lastLine = baseline
		end
	end

	byte(version)
	byte(if version >= 14 then 3 else LBC_TYPES_VERSION)
	varint(#strings)
	for _, s in strings do
		varint(#s)
		text(s)
	end
	if version >= 14 then
		byte(0) -- no userdata type names
	end
	varint(#protos)
	local whole, wholeSize = out, size
	for _, p in protos do
		if version >= 14 then
			-- each function follows its size, so it is written apart first
			out, size = buffer.create(256), 0
		end
		byte(p.maxStack)
		byte(p.numParams)
		byte(p.numUpvalues)
		byte(if p.isVararg then 1 else 0)
		byte(p.flags)
		varint(0) -- type information
		varint(#p.code)
		for _, word in p.code do
			u32(word)
		end
		varint(#p.constants)
		for _, c in p.constants do
			local tag, value = c[1], c[2]
			byte(tag)
			if tag == 0 then -- nil
			elseif tag == 2 then
				reserve(8)
				buffer.writef64(out, size, value)
				size += 8
			elseif tag == 4 then
				u32(value)
			elseif tag == 5 then -- table template: its keys
				varint(#value)
				for _, entry in value do
					varint(entry[1])
				end
			elseif tag == 8 then -- template with values: key, value (-1: none)
				varint(#value)
				for _, entry in value do
					varint(entry[1])
					u32(band(entry[2], 0xffffffff))
				end
			else
				varint(value)
			end
		end
		varint(#p.children)
		for _, child in p.children do
			varint(child)
		end
		varint(p.lineDefined)
		varint(if debugInfo then p.name else 0)
		if debugInfo then
			byte(1) -- line information
			writeLines(p.lines)
		else
			byte(0)
		end
		byte(0) -- no local or upvalue names
		if version >= 14 then
			varint(0) -- no feedback slots
			local body, bodySize = out, size
			out, size = whole, wholeSize
			varint(bodySize)
			reserve(bodySize)
			buffer.copy(out, size, body, 0, bodySize)
			size += bodySize
			whole, wholeSize = out, size
		end
	end
	varint(mainId)
	return buffer.readstring(out, 0, size)
end
