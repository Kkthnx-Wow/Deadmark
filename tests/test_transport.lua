-- Deadmark: tests/test_transport.lua
-- Author: Josh "Kkthnx" Russell
--
-- The way from one computer to the other when something is in the way: a
-- throttled route, a channel that is not there, somebody who has left.
local h = require("harness")
local eq, GOLD = h.equal, 10000
math.randomseed(7)

local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local function has(x, target)
	for _, entry in pairs(x.ns.Ledger.contracts) do
		if entry.records.C.target == target then return true end
	end
	return false
end
-- before(message, route, target) can answer in place of the game.
local function onSend(x, before)
	local real = x.G.C_ChatInfo.SendAddonMessage
	x.G.C_ChatInfo.SendAddonMessage = function(prefix, message, route, target)
		return before(message, route, target) or real(prefix, message, route, target)
	end
end
-- A board with many bounties of others and a few pledges on each.
local function fill(x, bounties, pledges)
	local now = math.floor(x.G.GetServerTime())
	for i = 1, bounties do
		local tail = string.char(97 + math.floor(i / 26), 97 + i % 26)
		local id = x.ns.Ledger.MakeId("Auth " .. tail, now)
		eq(x.ns.Ledger:Accept({ t = "C", id = id, author = "Auth " .. tail, rev = 1, ts = now, target = "Prey " .. tail, reward = GOLD, created = now, expires = now + 86400, cond = 0, note = "", off = 0, ghash = "" }, true, now), "new")
		for j = 1, pledges do
			x.ns.Ledger:Accept({ t = "P", id = id, author = "Pay " .. tail .. string.char(96 + j), rev = 1, ts = now, amount = GOLD, off = 0 }, true, now)
		end
	end
end

-- A throttled channel does not silence the guild, and nothing on it is lost.
for _, code in ipairs({ 3, 8 }) do
	local w = h.world()
	local a, mate, near = w:client("Mira Stormhold", { guild = "G" }), w:client("Hunt Er", { guild = "G", realm = 2 }), w:client("Wit Ness")
	for _, x in ipairs({ a, mate, near }) do x.load(nil) end
	w:advance(60)
	local busy = true
	onSend(a, function(_, route) return busy and route == "CHANNEL" and code or nil end)
	assert(a.ns.Contracts:Post("Vex Nightfall", GOLD, 48, 0))
	w:advance(30)
	assert(has(mate, "Vex Nightfall"), "the guild has to wait for the channel")
	assert(not has(near, "Vex Nightfall"))
	busy = false
	w:advance(10)
	assert(has(near, "Vex Nightfall"), "lost while the channel was busy")
end

-- Posted before the channel is joined: it waits, and then goes out.
do
	local w = h.world()
	local a, b = w:client("Mira Stormhold"), w:client("Hunt Er")
	b.load(nil)
	w:advance(100)
	a.load(nil)
	w:advance(1)
	local heard
	onSend(a, function(message, route) heard = heard or route == "CHANNEL" and message:sub(2, 3) == "R;" end)
	assert(a.ns.Contracts:Post("Vex Nightfall", GOLD, 48, 0))
	w:advance(18)
	eq(heard, true, "sent on the channel, before any list")
	assert(has(b, "Vex Nightfall"))
end

-- A join that fails, or a channel that gets lost, is tried again, but not
-- without end.
for _, case in ipairs({ "refused", "lost" }) do
	local w = h.world()
	local a, b = w:client("Mira Stormhold"), w:client("Hunt Er")
	b.load(nil)
	local real, joins = a.G.JoinTemporaryChannel, 0
	a.G.JoinTemporaryChannel = function(name)
		joins = joins + 1
		if case == "refused" and joins == 1 then return end
		real(name)
	end
	a.load(nil)
	w:advance(100)
	if case == "lost" then a.joined = nil end
	w:advance(1000)
	assert(a.ns.Contracts:Post("Vex Nightfall", GOLD, 48, 0))
	w:advance(20)
	assert(has(b, "Vex Nightfall"), case)
	a.G.JoinTemporaryChannel = function() joins = joins + 1 end
	a.joined, joins = nil, 0
	w:advance(3 * 3600)
	eq(joins, 2, "three times in one session at most")
end

-- The hello to other realms goes to whoever was heard last.
for i = 1, 8 do
	local w = h.world()
	local a, far = w:client("Mira Stormhold"), w:client("Far Away", { realm = 2 })
	far.load(nil)
	w:advance(60)
	assert(far.ns.Contracts:Post("Vex Nightfall", GOLD, 48, 0))
	w:advance(5)
	local bridges = { ["Far Away"] = w.now - 60 }
	for j = 1, 12 do bridges["Old " .. string.char(96 + j, 96 + i)] = w.now - 86400 * j end
	a.load({ boards = { Horde = { bridges = bridges } } })
	w:advance(120)
	assert(has(a, "Vex Nightfall"), "the live one was not asked")
end

-- Nobody whispers on for a quarter of an hour to somebody who has left.
do
	local w = h.world()
	local old, gone = w:client("Old Hand"), w:client("Gone Away")
	old.load(nil)
	w:advance(60)
	fill(old, 140, 2)
	gone.load(nil)
	w:advance(60)
	gone.online = false
	local n = 0
	onSend(old, function(_, _, target)
		if target == "Gone Away" then
			n = n + 1
			w:after(110, function() old.fire("CHAT_MSG_SYSTEM", old.G.ERR_CHAT_PLAYER_NOT_FOUND_S:format("Gone Away")) end)
		end
	end)
	old.fire("CHAT_MSG_SYSTEM", old.secret)
	w:advance(1200)
	assert(n < 160, n .. " whispers to nobody")
	old.check()
end

-- What goes over the limit for one player waits for the next share.
do
	local w = h.world()
	local old, new = w:client("Old Hand"), w:client("New Comer")
	old.load(nil)
	w:advance(60)
	fill(old, 140, 4)
	new.load(nil)
	w:advance(1250)
	eq(count(new.ns.Ledger.contracts), 140)
	for id, entry in pairs(old.ns.Ledger.contracts) do
		eq(count(new.ns.Ledger.contracts[id].records), count(entry.records))
	end
end
