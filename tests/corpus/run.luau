-- Runs real obfuscated scripts in native Luau and in Lumen, and compares
-- what they do: the library calls they make, their output, their return
-- values and their error.
--
--   lune run tests/corpus/run [--loader dist/lumen/LumenLite.luau] [--only Luraph] [--jobs 6]
--
-- The samples are the files listed in tests/corpus/samples.txt, from
-- github.com/terrorlua/obfuscator-samples at the commit below. They are
-- downloaded into tests/corpus/samples/ (not committed) the first time.

local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")

local COMMIT = "23d2f161c0709a64244e67286791333cb1e4f9c4"
local BASE = "https://raw.githubusercontent.com/terrorlua/obfuscator-samples/" .. COMMIT .. "/"
local DIR = "tests/corpus/samples"
local MAX_CALLS = "200000" -- library calls before a sample is stopped
local TIMEOUT = 60 -- seconds before a sample's process is stopped

local loader, only, jobs = "dist/lumen/Lumen.luau", nil, 6
do
	local i = 1
	while i <= #process.args do
		local arg, value = process.args[i], process.args[i + 1]
		if arg == "--loader" then
			loader = value
		elseif arg == "--only" then
			only = value
		elseif arg == "--jobs" then
			jobs = assert(tonumber(value), "--jobs takes a number")
		else
			error("unknown argument " .. arg)
		end
		i += 2
	end
end

local samples = {}
for line in string.gmatch(fs.readFile("tests/corpus/samples.txt"), "[^\n]+") do
	if only == nil or string.find(line, only, 1, true) then
		table.insert(samples, line)
	end
end

local function localPath(sample)
	return DIR .. "/" .. string.gsub(sample, "/", "@")
end

if not fs.isDir(DIR) then
	fs.writeDir(DIR)
end
local missing = 0
for _, sample in samples do
	if not fs.isFile(localPath(sample)) then
		missing += 1
	end
end
if missing > 0 then
	print(("Downloading %d samples..."):format(missing))
	for _, sample in samples do
		if not fs.isFile(localPath(sample)) then
			local response = net.request(BASE .. string.gsub(sample, " ", "%%20"))
			assert(response.ok, ("could not download %s: %d"):format(sample, response.statusCode))
			fs.writeFile(localPath(sample), response.body)
		end
	end
end

-- Runs a sample in its own process, so one that hangs or crashes cannot
-- affect the others.
local runCount = 0
local function runSample(sample, which)
	runCount += 1
	-- `lune` may be a shim (Aftman, Rokit) that starts the real Lune as its
	-- own child, which killing the shim leaves running: this tag, passed as
	-- an extra argument, finds it.
	local tag = ("lumencorpus%d_%d"):format(os.time(), runCount)
	local child = process.create("lune", { "run", "tests/corpus/sample", localPath(sample), which, MAX_CALLS, tag })
	local timedOut = false
	local timer = task.delay(TIMEOUT, function()
		timedOut = true
		child:kill()
		pcall(process.exec, "pkill", { "-f", tag }) -- not on Windows; there only the shim is stopped
	end)
	local out = child.stdout:readToEnd()
	local err = child.stderr:readToEnd()
	child:status()
	task.cancel(timer)
	if timedOut then
		return { status = "timeout" }
	end
	local line = string.match(out, "RESULT ([^\n]*)")
	if line == nil then
		return { status = "crash", err = string.sub(err ~= "" and err or out, -300) }
	end
	return serde.decode("json", line)
end

local results, done = {}, 0
local queue = table.clone(samples)
local running = 0
for _ = 1, math.min(jobs, #queue) do
	running += 1
	task.spawn(function()
		while #queue > 0 do
			local sample = table.remove(queue, 1)
			results[sample] = { native = runSample(sample, "native"), lumen = runSample(sample, loader) }
			done += 1
			if done % 25 == 0 then
				print(("%d/%d"):format(done, #samples))
			end
		end
		running -= 1
	end)
end
while running > 0 do
	task.wait(0.2)
end

-- Same chunk name either way: "[string "s"]" and "s" name the same script.
local function normalize(message)
	return message and (string.gsub(message, '%[string "([^"]*)"%]', "%1"))
end

local same, differences = 0, {}
for _, sample in samples do
	local n, l = results[sample].native, results[sample].lumen
	local differs = {}
	for _, key in { "status", "counts", "output", "returns" } do
		if n[key] ~= l[key] then
			table.insert(differs, key)
		end
	end
	-- Both refusing to load counts as the same: the messages' wording differs.
	if not (n.status == "loaderror" and l.status == "loaderror") and normalize(n.err) ~= normalize(l.err) then
		table.insert(differs, "err")
	end
	if #differs == 0 then
		same += 1
	else
		table.insert(differences, { sample = sample, differs = differs, native = n, lumen = l })
	end
end

-- Differences explained under Limits in README.md: reported, but not a failure.
local known = {}
for line in string.gmatch(fs.readFile("tests/corpus/known.txt"), "[^\n]+") do
	local path, reason = string.match(line, "^([^#%s]%S*)%s+(.*)$")
	if path then
		known[path] = reason
	end
end

print(("%d of %d samples behave the same in native Luau and %s"):format(same, #samples, loader))
local unexpected = 0
for _, d in differences do
	local reason = known[d.sample]
	if reason then
		print(("\n%s: %s differ, as expected: %s"):format(d.sample, table.concat(d.differs, ", "), reason))
	else
		unexpected += 1
		print(("\n%s: %s differ"):format(d.sample, table.concat(d.differs, ", ")))
	end
	print(("  native: %s, %d calls  %s"):format(d.native.status, d.native.total or 0, string.sub(d.native.err or "", 1, 160)))
	print(("  %s: %s, %d calls  %s"):format(loader, d.lumen.status, d.lumen.total or 0, string.sub(d.lumen.err or "", 1, 160)))
end
if unexpected > 0 then
	print(("\n%d unexpected difference%s"):format(unexpected, if unexpected == 1 then "" else "s"))
	process.exit(1)
end
