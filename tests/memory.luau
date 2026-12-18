-- Memory measurement helpers for tests/benchmark.luau.
--
-- Luau gives a script one number about memory, collectgarbage("count"): the
-- kilobytes its heap holds right now, live objects and garbage not yet swept
-- alike. It cannot start a full collection (collectgarbage("collect") is
-- refused) or report what has been allocated, so both are worked out here
-- from the count, by making garbage of a known size ("pieces", 4 KB each) and
-- watching what the collector does with it. A weak-keyed table shows when a
-- collection cycle has finished marking (its key is cleared then); only after
-- that does the collector free anything, in a sweep that follows.
--
-- Live memory (`Memory.live`): what is still reachable. Pieces are made until
-- two cycles have finished marking; the second began after the measured
-- objects became garbage, so its sweep frees all of them. Pieces made from
-- then on stay counted until a later cycle, so the count minus those pieces is
-- the live heap plus garbage not swept yet. That falls while the sweep runs
-- and then stays flat; its lowest value before the next cycle finishes
-- marking is the live heap. Some memory takes several cycles to go: the
-- collector halves an oversized Luau stack (left by deep recursion, such as a
-- compiler's) only once a cycle. So cycles are run until two lowest values in
-- a row agree within 1 KB. Repeated measurements of an unchanged heap then
-- agree within a few KB.
--
-- Allocation (`Memory.allocated`): everything a function makes, garbage
-- included. A large buffer (ballast) is held, so that the next cycle starts
-- only after hundreds of megabytes more have been allocated. After a cycle
-- has finished marking, pieces are made until the sweep has visibly ended:
-- the count minus the pieces has fallen by at least half the pieces made
-- during that cycle (they are garbage the sweep frees; the sweep can take
-- several MB of allocation to start) and then not fallen for 4 MB of pieces.
-- From then until
-- the next cycle finishes marking, nothing is freed, so the count rises by
-- exactly what the function makes. Afterwards the weak-keyed table must still
-- hold its key (no cycle finished during the function) and 1 MB more pieces
-- must each raise the count by exactly their size (no sweep under way); if
-- not, the measurement is repeated. Memory Luau frees outside a collection
-- (the old array of a table that grew, a string builder's buffer) is not
-- counted, so growing buffers count at their final size. With the ballast
-- held, the collector also does next to no work while the function runs,
-- which gives its running time without collections.
--
-- Everything measured must be reachable from `Memory.hold`, and nothing else
-- should be left reachable by accident: run each measurement inside a
-- function, because a register of the main chunk can keep a value alive after
-- the local that held it is gone. tests/benchmark.luau also runs each loader's
-- memory measurements in a fresh process, so that nothing the timings left
-- behind is counted.

local Memory = {}

local PIECE_TABLES = 64
local sink
local function piece()
	for i = 1, PIECE_TABLES do
		sink = { i }
	end
	sink = nil
end

local function kb()
	return collectgarbage("count")
end

-- The size of one piece: the most common growth over many pieces (a piece
-- made while the collector frees memory grows the count by less).
local PIECE_KB
do
	local counts, best = {}, 0
	local previous = kb()
	for _ = 1, 2000 do
		piece()
		local now = kb()
		local size = math.floor((now - previous) * 1024 + 0.5)
		previous = now
		counts[size] = (counts[size] or 0) + 1
		if counts[size] > best then
			best, PIECE_KB = counts[size], size / 1024
		end
	end
end
Memory.pieceKb = PIECE_KB

local function sentinel()
	local weak = setmetatable({}, { __mode = "k" })
	weak[{}] = true
	return weak
end

-- Makes pieces until a cycle finishes marking; returns the KB made.
local function untilMarked()
	local weak = sentinel()
	local made = 0
	while next(weak) ~= nil do
		piece()
		made += PIECE_KB
	end
	return made
end

-- After a cycle has finished marking: the lowest count minus the pieces made
-- since, watched until `stop(dropKb, piecesSinceLowest)` says so or the next
-- cycle finishes marking. Returns the lowest, and whether it stopped first.
local function sweepLow(stop)
	local weak = sentinel()
	local start = kb()
	local made, lowest, since = 0, start, 0
	while next(weak) ~= nil do
		piece()
		made += PIECE_KB
		local value = kb() - made
		if value < lowest - 0.01 then
			lowest, since = value, 0
		else
			since += 1
		end
		if stop and stop(start - lowest, since) then
			return lowest, true
		end
	end
	return lowest, false
end

Memory.hold = {}

-- Overwrites the Luau stack above the caller with nils: the collector marks
-- the slots that returned calls left behind, which can keep their garbage
-- alive until something else overwrites them. Deep enough to cover a
-- compiler's recursion; the stack this grows is shrunk again by the cycles
-- `Memory.live` runs.
local function scrub(depth)
	local a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p = nil
	if depth > 0 then
		scrub(depth - 1)
	end
	return a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p
end

-- The live heap in KB.
function Memory.live()
	scrub(2000)
	untilMarked()
	untilMarked()
	local previous = sweepLow(nil)
	for _ = 1, 16 do
		local low = sweepLow(nil)
		if math.abs(low - previous) < 1 then
			return low
		end
		previous = low
	end
	return previous
end

local BALLAST_MB = 256
local QUIET_PIECES = math.ceil(4 * 1024 / PIECE_KB)
local CHECK_PIECES = math.ceil(1024 / PIECE_KB)
local quiet -- the sentinel of the current quiet period

local function waitForQuiet()
	for _ = 1, 5 do
		untilMarked()
		local garbage = untilMarked()
		local _, settled = sweepLow(function(drop, since)
			return drop >= garbage / 2 and since >= QUIET_PIECES
		end)
		if settled then
			quiet = sentinel()
			return
		end
	end
	error("the collector never settled")
end

-- Whether making pieces raises the count by exactly their size: no sweep is
-- under way.
local function nothingFreed()
	for _ = 1, CHECK_PIECES do
		local before = kb()
		piece()
		if math.abs(kb() - before - PIECE_KB) > 0.01 then
			return false
		end
	end
	return true
end

-- Holds the ballast or lets it go. Measurements of allocation need it; live
-- ones go faster without it.
function Memory.deferCollections(on)
	Memory.hold.ballast = if on then buffer.create(BALLAST_MB * 1024 * 1024) else nil
	quiet = nil
end

-- Runs fn() and returns the KB it allocated and the seconds it took. If it
-- allocated more than the ballast leaves room for (a cycle finished during
-- it every time), returns nil and the most it allocated in a try, which the
-- true figure exceeds.
function Memory.allocated(fn)
	assert(Memory.hold.ballast, "call Memory.deferCollections(true) first")
	local most = 0
	for _ = 1, 3 do
		if quiet == nil or next(quiet) == nil or not nothingFreed() then
			waitForQuiet()
		end
		local check = quiet
		local before = kb()
		local start = os.clock()
		fn()
		local seconds = os.clock() - start
		local used = kb() - before
		most = math.max(most, used)
		if next(check) ~= nil and nothingFreed() then
			return used, seconds
		end
		quiet = nil
	end
	return nil, most
end

-- The median of a list, and its lowest and highest values.
function Memory.median(list)
	local sorted = table.clone(list)
	table.sort(sorted)
	local n = #sorted
	local mid = if n % 2 == 1 then sorted[(n + 1) // 2] else (sorted[n // 2] + sorted[n // 2 + 1]) / 2
	return mid, sorted[1], sorted[n]
end

return Memory
