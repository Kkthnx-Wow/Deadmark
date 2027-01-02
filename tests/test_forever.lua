-- Deadmark: tests/test_forever.lua
-- Author: Josh "Kkthnx" Russell
--
-- Full names, changes of the layer, lost messages and payments on WoW Forever.
local package = package
package.path = "tests/?.lua;" .. package.path
local dofile, ipairs, pairs, pcall = dofile, ipairs, pairs, pcall
local assert, print, error, tostring = assert, print, error, tostring
local math_floor, math_randomseed, string_char = math.floor, math.randomseed, string.char
local table_concat = table.concat
local A = dofile("tests/scene.lua")
local h, eq, GOLD = A.h, A.h.equal, A.GOLD
local failed, total = {}, 0

local function test(label, fn)
	math_randomseed(7)
	total = total + 1
	local ok, why = pcall(fn)
	if not ok then
		failed[#failed + 1] = label .. " - " .. tostring(why)
	end
end

local function view(client, id)
	return client.ns.Ledger:View(id)
end

local function check(world)
	for _, client in ipairs(world.clients) do
		client.check()
	end
end

local function observe(client, before)
	local original = client.G.C_ChatInfo.SendAddonMessage
	client.G.C_ChatInfo.SendAddonMessage = function(prefix, message, route, target)
		return before(message, route, target) or original(prefix, message, route, target)
	end
end

test("Two hunters sharing a first name", function()
	local w, c, id = A.setup(0, { "Mira Stormhold", "Hunt Red", "Hunt Blue", "Wit Ness" })
	c[4].fire("PARTY_KILL", c[2].guid, A.TGUID)
	A.kill(w, c[3])
	w:advance(12)
	eq(view(c[1], id).hunter, "Hunt Blue")
	eq(view(c[1], id).kill.witnesses, 0)
	eq(view(c[1], id).kill.onlookers, 0)
	check(w)
end)

test("Partial attacker names never establish a witness", function()
	local w, c, id = A.setup()
	c[4].players[c[2].guid] = "Hunt"
	c[4].fire("PARTY_KILL", c[2].guid, A.TGUID)
	A.kill(w, c[2])
	w:advance(12)
	local kill = view(c[1], id).kill
	eq(kill.witnesses, 0)
	eq(kill.onlookers, 1)
	eq(kill.grade, c[1].ns.Ledger.RECORDED)
	check(w)
end)

test("A visible unit supplies the missing surname", function()
	local w, c, id = A.setup()
	local witness = c[4]
	witness.players[c[2].guid] = "Hunt"
	witness.units.party1 = { guid = c[2].guid, name = "Hunt Red", player = true }
	witness.fire("PARTY_KILL", c[2].guid, A.TGUID)
	A.kill(w, c[2])
	w:advance(12)
	eq(view(c[1], id).kill.witnesses, 0)
	check(w)
end)

test("Both split names and two death events", function()
	local w = h.world()
	local p, a, x = w:client("Mira Stormhold"), w:client("Hunt Blue"), w:client("Wit Ness")
	x.G.GetPlayerInfoByGUID = function(guid)
		if guid == a.guid then return "Rogue", "ROGUE", "Human", "Human", 2, "Hunt", "Blue" end
		if guid == A.TGUID then return "Rogue", "ROGUE", "Human", "Human", 2, "Vex", "Nightfall" end
	end
	for _, client in ipairs(w.clients) do client.load() end
	a.players[A.TGUID] = A.TARGET
	w:advance(60)
	local ok, _, id = p.ns.Contracts:Post(A.TARGET, GOLD, 24, 0)
	assert(ok)
	w:advance(5)
	a.fire("PARTY_KILL", a.guid, A.TGUID)
	w:advance(0.2)
	x.fire("UNIT_DIED", A.TGUID)
	x.fire("PARTY_KILL", a.guid, A.TGUID)
	w:advance(12)
	eq(view(p, id).kill.witnesses, 1)
	eq(x.ns.Ledger:Own("W", id, a.name).rev, 1)
	check(w)
end)

test("A known pet owner can be witnessed", function()
	local w, c, id = A.setup()
	local pet = "Pet-0-Test"
	c[4].units.partypet1 = { guid = pet, owner = c[2].guid }
	c[4].fire("PARTY_KILL", pet, A.TGUID)
	A.kill(w, c[2])
	w:advance(12)
	eq(view(c[1], id).kill.witnesses, 1)
	check(w)
end)

local function target(x)
	x.units.target = { player = true, faction = "Alliance", name = A.TARGET, guid = A.TGUID }
	x.fire("PLAYER_TARGET_CHANGED")
end

local function sighting(x, from, hop, at)
	local b = x.ns.Codec.ToBase36
	return x.ns.Sightings:Receive(from, { "1S", hop, A.TARGET, b(1420), b(300), b(300), b(at) })
end

test("The local sighting wins the same second", function()
	local w, c = A.setup()
	local x = c[2]
	assert(sighting(x, c[1].name, "0", math_floor(w.now)))
	target(x)
	eq(x.ns.Sightings:Of(A.TARGET).by, x.name)
	eq(x.ns.Sightings:Of(A.TARGET).map, 1436)
	check(w)
end)

test("Relays name the forwarder and give way to the observer", function()
	local w, c = A.setup()
	local x = c[2]
	assert(sighting(x, c[3].name, "1", math_floor(w.now)))
	eq(x.ns.Sightings:Of(A.TARGET).relayed, true)
	assert(sighting(x, c[1].name, "0", math_floor(w.now)))
	eq(x.ns.Sightings:Of(A.TARGET).relayed, false)
	eq(x.ns.Sightings:Of(A.TARGET).by, c[1].name)
	check(w)
end)

test("A completed transfer clears observations and preserves the claim", function()
	local w, c, id = A.setup()
	local x = c[2]
	assert(x.ns.Contracts:Claim(id))
	w:advance(10)
	local old = math_floor(w.now)
	target(x)
	x.fire("SHARD_TRANSFER_IMMINENT")
	x.fire("SHARD_TRANSFER_CANCELLED")
	assert(x.ns.Sightings:Of(A.TARGET))
	x.fire("SHARD_TRANSFER")
	eq(x.ns.Sightings:Of(A.TARGET), nil)
	w:advance(8)
	eq(c[1].ns.Sightings:Of(A.TARGET), nil, "pending sighting leaked")
	eq(sighting(x, c[1].name, "0", old), false)
	eq(view(x, id).claim.author, x.name)
	x.map = 1441
	target(x)
	eq(x.ns.Sightings:Of(A.TARGET).map, 1441)
	check(w)
end)

test("Only one greeting in a transfer burst", function()
	local w, c = A.setup()
	local calls = 0
	observe(c[1], function(m, r)
		if r == "CHANNEL" and m:find("^1H;") then calls = calls + 1 end
	end)
	for _ = 1, 5 do c[1].fire("SHARD_TRANSFER") end
	w:advance(15)
	eq(calls, 1)
	check(w)
end)

for _, event in ipairs({ "transfer", "disable" }) do
	test("Withdraw queued observations on " .. event, function()
		local w, c = A.setup()
		local x = c[2]
		x.result = 11
		target(x)
		w:advance(5)
		if event == "transfer" then x.fire("SHARD_TRANSFER") else x.ns.settings:Set("shareSightings", false) end
		x.result = nil
		w:advance(20)
		eq(c[1].ns.Sightings:Of(A.TARGET), nil)
		check(w)
	end)
end

local function split()
	-- Different custom channel audiences, a shared party, then whispers only.
	-- The harness's realm number is a routing partition, never a layer ID.
	local w = h.world()
	local p = w:client("Mira Stormhold", { realm = 1, group = "P" })
	local a = w:client("Hunt Er", { realm = 2, group = "P" })
	p.load()
	a.load()
	a.players[A.TGUID] = A.TARGET
	w:advance(60)
	local ok, _, id = p.ns.Contracts:Post(A.TARGET, GOLD, 48, 0)
	assert(ok)
	w:advance(10)
	assert(a.ns.Contracts:Claim(id))
	w:advance(10)
	p.group, a.group = nil, nil
	p.fire("GROUP_ROSTER_UPDATE")
	a.fire("GROUP_ROSTER_UPDATE")
	return w, p, a, id
end

for _, wait in ipairs({ 0, 1200 }) do
	test("A split party after " .. wait .. " seconds", function()
		local w, p, a, id = split()
		w:advance(wait)
		local sent = 0
		observe(a, function(m, r, t)
			if r == "WHISPER" and t == p.name and m:find("^1R;0;K;") then
				sent = sent + 1
				if wait == 0 and sent == 1 then return 0 end
			end
		end)
		A.kill(w, a)
		w:advance(45)
		eq(view(p, id).state, "killed")
		eq(view(p, id).hunter, a.name)
		w:advance(200)
		assert(sent >= 1 and sent <= 3)
		check(w)
	end)
end

test("A lost payment whisper is retried", function()
	local w, p, a, id = split()
	A.kill(w, a)
	w:advance(5)
	local sent = 0
	observe(p, function(m, r, t)
		if r == "WHISPER" and t == a.name and m:find("^1R;0;S;") then
			sent = sent + 1
			if sent == 1 then return 0 end
		end
	end)
	assert(p.ns.Contracts:RecordPaid(id, a.name, GOLD, "h"))
	w:advance(45)
	eq(view(a, id).payers[1].saysPaid, true)
	check(w)
end)

test("Stop retrying when the game says offline", function()
	local w, p, a = split()
	local sent = 0
	observe(a, function(m, r, t)
		if r == "WHISPER" and t == p.name and m:find("^1R;0;K;") then
			sent = sent + 1
			return 12
		end
	end)
	A.kill(w, a)
	w:advance(220)
	eq(sent, 1)
	eq(a.ns.Net.stats.lastError, 12)
	check(w)
end)

test("Somebody away stays away after a relog", function()
	local w, p, a, id = split()
	p.online = false
	local b = A.relog(w, a, a.G.DeadmarkDB)
	b.players[A.TGUID] = A.TARGET
	local sent = 0
	observe(b, function(m, r, t)
		if r == "WHISPER" and t == p.name then
			sent = sent + (m:find("^1R;") and 1 or 0)
			return 12
		end
	end)
	assert(b.ns.Contracts:Release(id))
	w:advance(400)
	A.kill(w, b)
	w:advance(400)
	eq(sent <= 1, true, "whispers to somebody offline")
	check(w)
end)

test("Somebody back without a word is told again", function()
	local w, p, a = split()
	p.online = false
	observe(a, function(_, r, t)
		if r == "WHISPER" and t == p.name and not p.online then return 12 end
	end)
	A.kill(w, a)
	w:advance(3 * 3600)
	p.online = true
	local sent = 0
	observe(a, function(m, r, t)
		if r == "WHISPER" and t == p.name and m:find("^1R;0;K;") then sent = sent + 1 end
	end)
	for _, entry in pairs(a.ns.Ledger.contracts) do
		for _, rec in pairs(entry.records) do
			if rec.t == "K" then a.ns.Net:Publish(rec) end
		end
	end
	w:advance(5)
	eq(sent, 1)
	check(w)
end)

test("Made-up news makes only a few ask the author", function()
	local w = h.world()
	local author, listeners = w:client("Auth Or"), {}
	author.load()
	for i = 1, 30 do
		listeners[i] = w:client("List " .. string_char(97 + math_floor(i / 26), 97 + i % 26))
		listeners[i].load()
	end
	local evil = w:client("Ev Il")
	evil.load()
	w:advance(100)
	local ok, _, id = author.ns.Contracts:Post(A.TARGET, GOLD, 48, 0)
	assert(ok)
	w:advance(700)
	local asked = 0
	for _, x in ipairs(listeners) do
		observe(x, function(m, r, t)
			if r == "WHISPER" and t == author.name and m:find("^1G;") then asked = asked + 1 end
		end)
	end
	local fake = A.copy(author.ns.Ledger:Contract(id))
	fake.rev, fake.reward = fake.rev + 1, fake.reward + 1
	w:deliver(evil, "Deadmark", "1R;1;" .. evil.ns.Codec.Encode(fake), "CHANNEL")
	w:advance(620)
	eq(asked <= 10, true, "asked " .. asked)
	check(w)
end)

test("A record renewed while it is sent still arrives", function()
	local w = h.world()
	local s, far = w:client("Old Hand", { realm = 1 }), w:client("Far Away", { realm = 2 })
	s.load()
	far.load()
	w:advance(100)
	local L, now = s.ns.Ledger, math_floor(w.now)
	local id = L.MakeId("Auth Or", now)
	L:Accept({ t = "C", id = id, author = "Auth Or", rev = 1, ts = now, target = "Prey X", reward = GOLD,
		created = now, expires = now + 86400, cond = 0, note = "", off = 0, ghash = "" }, true, now)
	for j = 1, 20 do
		L:Accept({ t = "P", id = id, author = "Pay " .. string_char(96 + j), rev = 1, ts = now, amount = GOLD, off = 0 }, true, now)
	end
	for j = 1, 6 do
		L:Accept({ t = "L", id = id, author = "Hunt " .. string_char(96 + j), rev = 1, ts = now, since = now, ends = now + 7200, off = 0 }, true, now)
	end
	w:deliver(far, "Deadmark", "1G;" .. id, "WHISPER", s.name)
	w:advance(0.5)
	local t = math_floor(w.now) + 1
	eq(L:Accept({ t = "L", id = id, author = "Hunt f", rev = 2, ts = t, since = now, ends = t + 7200, off = 0 }, true, t), "new")
	w:advance(120)
	eq(far.ns.Ledger.contracts[id].records["L;hunt f"].rev, 2)
	check(w)
end)

test("A waiting relay goes on with the newest record", function()
	local w = h.world()
	local via = w:client("Via One", { realm = 1, guild = "G" })
	local author = w:client("Auth Or", { realm = 2 })
	local mate = w:client("Guild Mate", { realm = 3, guild = "G" })
	for _, client in ipairs(w.clients) do client.load() end
	w:advance(100)
	local now, encode = math_floor(w.now), author.ns.Codec.Encode
	local rec = { t = "C", id = author.ns.Ledger.MakeId("Auth Or", now), author = "Auth Or", rev = 1, ts = now, target = "Prey X",
		reward = GOLD, created = now, expires = now + 86400, cond = 0, note = "", off = 0, ghash = "" }
	w:deliver(author, "Deadmark", "1R;0;" .. encode(rec), "WHISPER", via.name)
	w:advance(1)
	rec.rev, rec.reward = 2, 2 * GOLD
	w:deliver(author, "Deadmark", "1B;1;" .. encode(rec), "WHISPER", via.name)
	w:advance(60)
	eq(mate.ns.Ledger:Contract(rec.id).reward, 2 * GOLD)
	check(w)
end)

test("Many transfers mean few greetings, and the last one counts", function()
	local w, c = A.setup()
	local sent = 0
	observe(c[1], function(m, r)
		if r == "CHANNEL" and m:find("^1H;") then sent = sent + 1 end
	end)
	c[1].fire("SHARD_TRANSFER")
	w:advance(20)
	eq(sent, 1)
	c[1].fire("SHARD_TRANSFER")
	w:advance(180)
	eq(sent, 2)
	check(w)
end)

test("A newer relay prompts verification of an old direct record", function()
	local w, c, id = A.setup()
	local p, a, via = c[1], c[2], c[3]
	w.drop[a.name] = true
	assert(p.ns.Contracts:AddGold(id, GOLD))
	w:advance(3)
	w.drop[a.name] = nil
	local sent = 0
	observe(a, function(m, r, t)
		if r == "WHISPER" and t == p.name and m == "1G;" .. id .. ";." then sent = sent + 1 end
	end)
	local record = via.ns.Codec.Encode(via.ns.Ledger:Contract(id))
	w:deliver(via, "Deadmark", "1R;1;" .. record, "WHISPER", a.name)
	w:advance(1)
	eq(view(a, id).total, 5 * GOLD, "relay is no proof")
	w:advance(70)
	eq(sent, 1)
	eq(view(a, id).total, 6 * GOLD)
	check(w)
end)

test("A fast channel rejoin sends a greeting", function()
	local w = h.world()
	local a = w:client("Mira Stormhold")
	a.load()
	w:advance(100)
	local sent = 0
	observe(a, function(m, r)
		if r == "CHANNEL" and m:find("^1H;") then sent = sent + 1 end
	end)
	a.joined = nil
	w:advance(240)
	eq(a.joined, "DeadmarkNet")
	eq(sent, 1)
	check(w)
end)

test("Keep the tail of a contract across the 400 reply boundary", function()
	local w = h.world()
	local a, b = w:client("Old Hand"), w:client("New Comer")
	a.load()
	w:advance(60)
	local ledger, now = a.ns.Ledger, math_floor(w.now)
	for i = 1, 140 do
		local suffix = string_char(97 + math_floor(i / 26), 97 + i % 26)
		local author = "Auth " .. suffix
		local id = ledger.MakeId(author, now)
		eq(ledger:Accept({ t = "C", id = id, author = author, rev = 1, ts = now, target = "Prey " .. suffix,
			reward = GOLD, created = now, expires = now + 86400, cond = 0, note = "", off = 0, ghash = "" }, true, now), "new")
		for j = 1, 2 do
			eq(ledger:Accept({ t = "P", id = id, author = "Pay " .. suffix .. string_char(96 + j),
				rev = 1, ts = now, amount = GOLD, off = 0 }, true, now), "new")
		end
	end
	b.load()
	w:advance(790)
	local received = 0
	for id, entry in pairs(ledger.contracts) do
		local copy = b.ns.Ledger.contracts[id]
		for key, rec in pairs(entry.records) do
			if copy and copy.records[key] and a.ns.Codec.Encode(rec) == b.ns.Codec.Encode(copy.records[key]) then
				received = received + 1
			end
		end
	end
	eq(received, 420)
	check(w)
end)

test("Only successful sends count as accepted", function()
	local w = h.world()
	local a = w:client("Mira Stormhold")
	a.load()
	w:advance(100)
	local stats = a.ns.Net.stats
	local before = stats.sent
	a.result = 8
	a.ns.Net:Hello("CHANNEL")
	w:advance(1)
	eq(stats.sent, before)
	eq(stats.throttled, 1)
	a.result = nil
	w:advance(10)
	eq(stats.sent, before + 1)
	a.G.SlashCmdList.DEADMARK("status")
	assert(table_concat(a.prints, " "):find("Slowed down by the game: 1", 1, true))
	check(w)
end)

test("A previous kill's mail draft cannot select a new kill", function()
	local w, c, id = A.setup()
	local p, a = c[1], c[2]
	A.kill(w, a)
	local before = p.ns.Payment.Code(view(p, id))
	assert(p.ns.Contracts:Dispute(id))
	w:advance(10)
	A.kill(w, a)
	local after = p.ns.Payment.Code(view(p, id))
	assert(before ~= after)
	p.mailMoney = 5 * GOLD
	p.G.SendMail(a.name, "Deadmark " .. before, "")
	p.fire("MAIL_SEND_SUCCESS")
	w:advance(8)
	eq(view(p, id).payers[1].saysPaid, false)
	eq(view(a, id).payers[1].saysPaid, false)
	check(w)
end)

local function trade(p, a, given, taken)
	p.units.NPC = { name = a.name, guid = a.guid }
	p.fire("TRADE_SHOW")
	p.trade[1], p.trade[2] = given, taken
	p.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	p.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
	p.fire("TRADE_CLOSED")
end

test("Both sides offer gold", function()
	local w, c, id = A.setup()
	A.kill(w, c[2])
	trade(c[1], c[2], 5 * GOLD, 5 * GOLD)
	trade(c[2], c[1], 5 * GOLD, 5 * GOLD)
	w:advance(10)
	eq(view(c[1], id).payers[1].saysPaid, false)
	eq(view(c[1], id).paid, 0)
	check(w)
end)

test("Ignore a settled debt when matching the next trade", function()
	local w, c, id = A.setup()
	local p, a = c[1], c[2]
	A.kill(w, a)
	assert(a.ns.Contracts:RecordReceived(id, p.name, 5 * GOLD, "h"))
	w:advance(10)
	local ok, _, second = p.ns.Contracts:Post("Foe Man", 5 * GOLD, 48, 0)
	assert(ok)
	w:advance(5)
	a.players["Player-9-FOE"] = "Foe Man"
	a.fire("PARTY_KILL", a.guid, "Player-9-FOE")
	w:advance(5)
	trade(p, a, 5 * GOLD, 0)
	trade(a, p, 0, 5 * GOLD)
	w:advance(10)
	eq(view(p, id).payers[1].saysPaid, false)
	eq(view(p, second).state, "paid")
	eq(view(a, second).state, "paid")
	check(w)
end)

test("A receipt that arrives before mail confirmation stops the draft", function()
	local w, c, id = A.setup()
	A.kill(w, c[2])
	assert(c[2].ns.Contracts:RecordReceived(id, c[1].name, 5 * GOLD, "h"))
	w:advance(8)
	c[1].mailOpen = true
	eq(c[1].ns.Payment:PrepareMail(id, c[2].name), nil)
	eq(c[1].mailMoney, nil)
	check(w)
end)

test("First name plus a smaller debt is ambiguous", function()
	local w, c, id = A.setup(0, { "Mira Stormhold", "Hunt Blue", "Mira Ash" })
	local a, pledger = c[2], c[3]
	assert(pledger.ns.Contracts:AddGold(id, 2 * GOLD))
	w:advance(5)
	A.kill(w, a)
	a.mails[1] = { sender = "Mira", subject = "Deadmark " .. a.ns.Payment.Code(view(a, id)), money = 2 * GOLD }
	a.G.TakeInboxMoney(1)
	a.money = 2 * GOLD
	a.fire("PLAYER_MONEY")
	eq(view(a, id).paid, 0)
	check(w)
end)

-- The gold of a letter can arrive just after the window closed, so a closed mailbox
-- ends the wait a little later. A failure ends it at once.
for _, case in ipairs({ { "MAIL_FAILED", 0, 0 }, { "MAIL_CLOSED", 2, 5 * GOLD }, { "MAIL_CLOSED", 6, 0 } }) do
	local event, wait, paid = unpack(case)
	test(("Gold %d seconds after %s"):format(wait, event), function()
		local w, c, id = A.setup()
		local p, a = c[1], c[2]
		A.kill(w, a)
		a.mails[1] = { sender = p.name, subject = "Deadmark " .. a.ns.Payment.Code(view(a, id)), money = 5 * GOLD }
		a.G.TakeInboxMoney(1)
		a.fire(event)
		w:advance(wait)
		a.money = 5 * GOLD
		a.fire("PLAYER_MONEY")
		eq(view(a, id).paid, paid)
		check(w)
	end)
end

test("A returned letter cannot undo a trade", function()
	local w, c, id = A.setup()
	local p, a = c[1], c[2]
	A.kill(w, a)
	trade(p, a, 5 * GOLD, 0)
	p.mails[1] = { sender = a.name, subject = "Deadmark " .. p.ns.Payment.Code(view(p, id)), money = 5 * GOLD, returned = true }
	p.G.TakeInboxMoney(1)
	p.money = 5 * GOLD
	p.fire("PLAYER_MONEY")
	eq(view(p, id).payers[1].saysPaid, true)
	check(w)
end)

test("A queued update takes its new priority", function()
	local w = h.world()
	local a = w:client("Ann Fox")
	local ns = a.load()
	local sent = {}
	local wire = ns.Wire.New(function(m)
		sent[#sent + 1] = m
		return 0
	end)
	wire:Push(3, "bulk", "GUILD")
	wire:Push(2, "other", "CHANNEL")
	wire:Push(2, "retry", "GUILD", nil, "claim")
	wire:Push(1, "release", "GUILD", nil, "claim")
	eq(wire.size, 3)
	w:advance(0.2)
	eq(table_concat(sent, ","), "release,other,bulk")
	eq(wire.size, 0)
	check(w)
end)

test("Unknown protocol versions do not create contacts", function()
	local w = h.world()
	local a = w:client("Ann Fox")
	a.load()
	a.fire("CHAT_MSG_ADDON", "Deadmark", "9H;0", "WHISPER", "New Name")
	eq(a.ns.Net:PeerCount(), 0)
	eq(a.ns.Net.bridges["New Name"], nil)
	check(w)
end)

test("Two posts in a single second give a clear retry", function()
	local w = h.world()
	local a = w:client("Ann Fox")
	a.load()
	w:advance(100)
	assert(a.ns.Contracts:Post("Target One", GOLD, 24, 0))
	local ok, why = a.ns.Contracts:Post("Target Two", GOLD, 24, 0)
	eq(ok, nil)
	assert(why:find("Wait a second", 1, true))
	w:advance(1)
	assert(a.ns.Contracts:Post("Target Two", GOLD, 24, 0))
	check(w)
end)

test("An item that does not fit loses no payment", function()
	local w, c, id = A.setup()
	local p, a = c[1], c[2]
	A.kill(w, a)
	a.mails[1] = { sender = p.name, subject = "Deadmark " .. a.ns.Payment.Code(view(a, id)), money = 5 * GOLD }
	a.G.TakeInboxMoney(1)
	a.fire("MAIL_FAILED", 2589)
	a.money = 5 * GOLD
	a.fire("PLAYER_MONEY")
	eq(view(a, id).paid, 5 * GOLD)
	check(w)
end)

test("The mail window of the newer interface ends the wait, too", function()
	local w, c, id = A.setup()
	local p, a = c[1], c[2]
	A.kill(w, a)
	a.mails[1] = { sender = p.name, subject = "Deadmark " .. a.ns.Payment.Code(view(a, id)), money = 5 * GOLD }
	a.G.TakeInboxMoney(1)
	a.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
	w:advance(6)
	a.money = 5 * GOLD
	a.fire("PLAYER_MONEY")
	eq(view(a, id).paid, 0)
	check(w)
end)

test("Returned gold opens a debt that was marked as paid by hand", function()
	local w, c, id = A.setup()
	local p, a = c[1], c[2]
	A.kill(w, a)
	assert(p.ns.Contracts:RecordPaid(id, a.name, 5 * GOLD, "h"))
	w:advance(10)
	p.mails[1] = { sender = a.name, subject = "Deadmark " .. p.ns.Payment.Code(view(p, id)), money = 5 * GOLD, returned = true }
	p.G.TakeInboxMoney(1)
	p.money = 5 * GOLD
	p.fire("PLAYER_MONEY")
	eq(view(p, id).payers[1].saysPaid, false)
	eq(#p.ns.Contracts:Payable(view(p, id)), 1)
	check(w)
end)

test("An old recap does not count a second death", function()
	local w = h.world()
	local a = w:client("Mira Stormhold")
	a.load()
	a.players[A.TGUID] = A.TARGET
	w:advance(60)
	a.recap = { { sourceGUID = A.TGUID, timestamp = 100 } }
	a.fire("PARTY_KILL", A.TGUID, a.guid)
	a.fire("PLAYER_DEAD")
	w:advance(600)
	a.fire("PLAYER_DEAD")
	w:advance(2)
	eq(a.ns.Grudges:Of(A.TARGET).times, 1)
	check(w)
end)

test("A witness who changes the layer is still a witness", function()
	local w, c, id = A.setup()
	A.kill(w, c[2])
	c[4].fire("PARTY_KILL", c[2].guid, A.TGUID)
	w:advance(0.5)
	c[4].fire("SHARD_TRANSFER")
	w:advance(12)
	eq(view(c[1], id).kill.witnesses, 1)
	check(w)
end)

test("A copied mark on another name earns no kill", function()
	local w, c = A.setup()
	local x, guid = c[2], "Player-9-OTHER"
	local ok, _, id = c[3].ns.Contracts:Post("Foe Man", GOLD, 48, 0, "", c[3].ns.Compat.GuidHash(guid))
	assert(ok)
	w:advance(5)
	x.players[guid] = "Somebody"
	x.fire("PARTY_KILL", x.guid, guid)
	w:advance(3)
	eq(view(x, id).state, "open")
	check(w)
end)

test("The bounty form follows the target and keeps what was typed", function()
	local w = h.world()
	local a = w:client("Mira Stormhold")
	a.load()
	w:advance(60)
	local UI, boxes, checks = a.ns.UI, {}, {}
	local function aim(name)
		a.units.target = name and { name = name, guid = "Player-9-" .. name, faction = "Alliance", player = true }
	end
	aim("Vex Nightfall")
	a.G.SlashCmdList.DEADMARK("post")
	for _, f in ipairs(a.frames) do
		if f.template == "InputBoxTemplate" then boxes[#boxes + 1] = f end
		if f.template == "UICheckButtonTemplate" then checks[#checks + 1] = f end
	end
	local function again(target)
		UI.Detail:ShowNothing()
		UI.Detail:ShowPost(target)
		return boxes[1]:GetText()
	end
	-- Only ticks: kept for the same target.
	checks[1]:SetChecked(true)
	eq(again(), "Vex Nightfall")
	eq(checks[1]:GetChecked(), true)
	-- Gold for one enemy does not go to the next.
	a.G.DeadmarkMoney.amount = 10 * GOLD
	boxes[2]:SetText("camps mine")
	aim("Other Enemy")
	eq(again(), "Other Enemy")
	eq(a.G.DeadmarkMoney.amount, 0)
	eq(boxes[2]:GetText(), "")
	eq(checks[1]:GetChecked(), false)
	-- A name typed by hand stays, with its gold.
	boxes[1]:SetText("Some Body")
	a.G.DeadmarkMoney.amount = GOLD
	aim("Vex Nightfall")
	eq(again(), "Some Body")
	eq(a.G.DeadmarkMoney.amount, GOLD)
	-- Small letters in the command are no reason to keep it.
	a.G.SlashCmdList.DEADMARK("post bob smith")
	eq(again(), "Vex Nightfall")
	-- With gold on it, a player who was asked for stays.
	a.G.SlashCmdList.DEADMARK("post Bob Smith")
	a.G.DeadmarkMoney.amount = 2 * GOLD
	eq(again(), "Bob Smith")
	eq(a.G.DeadmarkMoney.amount, 2 * GOLD)
	check(w)
end)

print(("       Forever regression cases passed %d/%d"):format(total - #failed, total))
if #failed > 0 then
	error(table_concat(failed, "\n"))
end
