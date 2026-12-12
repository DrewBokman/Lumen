-- Downloads the loaders that tests/benchmark.luau compares Lumen with, into
-- tests/vendor/ (ignored by git: this repository does not redistribute them).
--
--   lune run tests/fetch-competitors                         -- Adonis and vLuau
--   lune run tests/fetch-competitors path/to/LuauVM.rbxm     -- and LuauVM too
--
-- Needs git. Each loader is copied as-is, apart from its `require` calls,
-- which are rewritten from Roblox instance paths to file paths.

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local VENDOR = "tests/vendor"
local CACHE = VENDOR .. "/.cache"

local function run(program, args)
	local result = process.exec(program, args)
	if not result.ok then
		error(("%s %s failed:\n%s"):format(program, table.concat(args, " "), result.stderr), 0)
	end
end

local function clone(url, into)
	if fs.isDir(into) then
		fs.removeDir(into)
	end
	print("Cloning " .. url)
	run("git", { "clone", "--quiet", "--depth", "1", url, into })
end

local function fresh(dir)
	if fs.isDir(dir) then
		fs.removeDir(dir)
	end
	fs.writeDir(dir)
end

local function copy(from, to, patch)
	local source = fs.readFile(from)
	fs.writeFile(to, if patch then patch(source) else source)
end

fs.writeDir(CACHE)

-- Adonis: Yueliang (LuaX, LuaY, LuaK, ...) + FiOne.
do
	clone("https://github.com/Epix-Incorporated/Adonis.git", CACHE .. "/Adonis")
	local from = CACHE .. "/Adonis/MainModule/Server/Dependencies/Loadstring/"
	local to = VENDOR .. "/adonis/"
	fresh(to)
	local function patch(source)
		source = source:gsub('require%(script and script%.Parent%.(%w+) or "%w+"%)', 'require("./%1")')
		source = source:gsub("require%(script%.Parent%.(%w+)%)", 'require("./%1")')
		source = source:gsub('require%(script and script%.(%w+) or "%w+"%)', 'require("./%1")')
		return source
	end
	for _, name in fs.readDir(from) do
		if name:match("%.luau$") then
			-- init.luau becomes Loadstring.luau, so "./X" resolves next to it.
			copy(from .. name, to .. (if name == "init.luau" then "Loadstring.luau" else name), patch)
		end
	end
	copy(CACHE .. "/Adonis/MainModule/Shared/FiOne/init.luau", to .. "FiOne.luau")
	print("  -> " .. to)
end

-- vLuau: LuauCeption (the Luau compiler, transpiled to Luau) + Fiu.
do
	clone("https://github.com/kosuke14/vLuau.git", CACHE .. "/vLuau")
	local to = VENDOR .. "/vluau/"
	fresh(to)
	copy(CACHE .. "/vLuau/init.lua", to .. "init.luau", function(source)
		return (source:gsub('require%(script:WaitForChild%("(%w+)"%)%)', 'require("@self/%1")'))
	end)
	copy(CACHE .. "/vLuau/Fiu.luau", to .. "Fiu.luau")
	copy(CACHE .. "/vLuau/Ception.luau", to .. "Ception.luau")
	print("  -> " .. to)
end

-- LuauVM: LuauCeption + Fiu, distributed as a Roblox model file.
local rbxm = process.args[1]
if rbxm then
	local model = roblox.deserializeModel(fs.readFile(rbxm))
	local root = model[1]
	local to = VENDOR .. "/luauvm/"
	fresh(to)
	fs.writeFile(to .. "init.luau", root.Source)
	for _, child in root:GetChildren() do
		if child:IsA("ModuleScript") then
			fs.writeFile(to .. child.Name .. ".luau", child.Source)
		end
	end
	print("  -> " .. to .. " (from " .. rbxm .. ")")
else
	print("Skipped LuauVM: pass the path to LuauVM.rbxm to include it.")
end

fs.removeDir(CACHE)
print("Done. Run: lune run tests/benchmark")
