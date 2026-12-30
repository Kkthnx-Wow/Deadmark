-- Deadmark: tests/test_libs.lua
-- Author: Josh "Kkthnx" Russell
--
-- The libraries by themselves: events, record text, settings, send queue.
local h = require("harness")
local w = h.world()
local c = w:client("Mira Stormhold")
local ns = c.load(nil)
local Codec = ns.Codec

for _, n in ipairs({ 0, 35, 36, 1800000000, 1e10, 4294967290 }) do
	h.equal(Codec.FromBase36(Codec.ToBase36(n)), n)
end
h.equal(Codec.FromBase36(""), nil)
h.equal(Codec.FromBase36("-1"), nil)
h.equal(Codec.FromBase36("zzzzzzzzzzzzzzz"), nil)
h.equal(Codec.Unescape(Codec.Escape("a;b,c%d|e~\n")), "a;b,c%d|e~\n")

-- The queue: urgent first, at most a burst, then one after another.
do
	local got = {}
	local wire = ns.Wire.New(function(m) got[#got + 1] = m return 0 end)
	for i = 1, 20 do wire:Push(3, "slow" .. i, "GUILD") end
	wire:Push(1, "now", "GUILD")
	w:advance(0.01)
	h.equal(got[1], "now")
	h.equal(#got, 8, "burst")
	w:advance(60)
	h.equal(#got, 21, "all go out in the end")
end
-- Refused by the server: nothing is lost, and the order stays.
do
	local got, result = {}, 3
	local wire = ns.Wire.New(function(m) if result == 0 then got[#got + 1] = m end return result end)
	wire:Push(2, "a", "GUILD") wire:Push(2, "b", "GUILD")
	w:advance(1)
	h.equal(#got, 0)
	result = 11
	w:advance(10)
	result = 0
	w:advance(30)
	h.equal(table.concat(got), "ab")
end
-- A newer message takes the place of one that still waits.
do
	local got = {}
	local wire = ns.Wire.New(function(m) got[#got + 1] = m return 0 end)
	wire:Push(2, "old", "GUILD", nil, "k") wire:Push(2, "new", "GUILD", nil, "k")
	w:advance(5)
	h.equal(table.concat(got, ","), "new")
end
-- Settings: only what differs is saved, and rubbish is dropped.
do
	local store = ns.Store.New({ a = true, n = 5 }, function() end)
	local saved = { a = "x", gone = 1 }
	store:Load(saved)
	h.equal(next(saved), nil)
	store:Set("n", 7) h.equal(saved.n, 7)
	store:Set("n", 5) h.equal(saved.n, nil)
end
c.check()

-- A listener that fails does not stop the next one, and a send that fails does
-- not hold up the queue.
do
	local clock = h.world()
	local lib = clock:client("Bram Oakfist").load(nil)
	local heard = 0
	lib.Bus:On("TEST", function() error("on purpose") end)
	lib.Bus:On("TEST", function() heard = heard + 1 end)
	lib.Bus:Emit("TEST")
	h.equal(heard, 1)
	local sent = 0
	local wire = lib.Wire.New(function(message)
		if message == "bad" then error("on purpose") end
		sent = sent + 1
		return 0
	end)
	wire:Push(1, "bad", "GUILD")
	wire:Push(1, "good", "GUILD")
	clock:advance(5)
	h.equal(sent, 1)
end
