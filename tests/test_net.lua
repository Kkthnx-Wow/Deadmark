-- Deadmark: tests/test_net.lua
-- Author: Josh "Kkthnx" Russell
--
-- Boards of many players grow alike, and the network stays quiet doing it.
local h = require("harness")
local eq, GOLD = h.equal, 10000
math.randomseed(7)

local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local function first(ns) return (next(ns.Ledger.contracts)) end

-- Everybody on the channel sees a new bounty, straight from its author.
do
	local w = h.world()
	local a, b, c = w:client("Mira Stormhold"), w:client("Hunt Er"), w:client("Wit Ness")
	for _, x in ipairs({ a, b, c }) do x.load(nil) end
	w:advance(60)
	assert(a.ns.Contracts:Post("Vex Nightfall", 5 * GOLD, 48, 3, "camps the bridge; every night"))
	w:advance(2)
	local id = first(b.ns)
	eq(b.ns.Ledger:View(id).hearsay, false)
	assert(b.ns.Contracts:Claim(id))
	w:advance(20)
	eq(a.ns.Ledger:View(id).state, "claimed")
	eq(c.ns.Ledger:View(id).claim.author, "Hunt Er")
	for _, x in ipairs({ a, b, c }) do x.check() end
end

-- Another realm hears it through a shared guild, marked as hearsay, and gets
-- the author's own word when they group.
do
	local w = h.world()
	local a = w:client("Mira Stormhold", { realm = 1 })
	local bridge = w:client("Bri Dge", { realm = 1, guild = "G" })
	local far = w:client("Far Away", { realm = 2, guild = "G" })
	for _, x in ipairs({ a, bridge, far }) do x.load(nil) end
	w:advance(60)
	a.ns.Contracts:Post("Vex Nightfall", GOLD, 48, 0)
	w:advance(30)
	local id = first(far.ns)
	assert(id, "the other realm heard it")
	eq(far.ns.Ledger:View(id).hearsay, true)
	a.group, far.group = "P", "P"
	a.fire("GROUP_ROSTER_UPDATE") far.fire("GROUP_ROSTER_UPDATE")
	w:advance(60)
	a.ns.Contracts:AddGold(id, GOLD)
	w:advance(30)
	eq(far.ns.Ledger:View(id).hearsay, false)
	eq(far.ns.Ledger:View(id).total, 2 * GOLD)
end

-- Somebody who was offline catches up at login, with the whole history.
do
	local w = h.world()
	local a, b = w:client("Mira Stormhold"), w:client("Hunt Er")
	a.load(nil) b.load(nil)
	w:advance(60)
	for i = 1, 5 do
		assert(a.ns.Contracts:Post("Tar Get" .. string.char(96 + i), i * GOLD, 48, 0))
		w:advance(3)
	end
	local id
	for k, e in pairs(b.ns.Ledger.contracts) do if e.records.C.target == "Tar Getc" then id = k end end
	b.ns.Contracts:Claim(id)
	b.ns.Contracts:SubmitKill(id, 2, math.floor(w.now), 3)
	w:advance(10)
	local late = w:client("La Te")
	late.load(nil)
	w:advance(300)
	eq(count(late.ns.Ledger.contracts), 5)
	eq(late.ns.Ledger:View(id).state, "killed")
	-- Once alike, the boards go quiet.
	local before = w.sent
	w:advance(1800)
	assert(w.sent - before < 30, "still talking: " .. (w.sent - before))
	for _, x in ipairs({ a, b, late }) do x.check() end
end

-- A stranger lies about somebody else's bounty.
do
	local w = h.world()
	local a, b, evil = w:client("Mira Stormhold"), w:client("Hunt Er"), w:client("Li Ar")
	for _, x in ipairs({ a, b, evil }) do x.load(nil) end
	w:advance(60)
	a.ns.Contracts:Post("Vex Nightfall", 5 * GOLD, 48, 0)
	w:advance(5)
	local id = first(b.ns)
	local rec = {}
	for k, v in pairs(b.ns.Ledger:Contract(id)) do rec[k] = v end
	rec.rev, rec.off = 7, 1
	w:deliver(evil, "Deadmark", "1R;1;" .. b.ns.Codec.Encode(rec), "CHANNEL")
	w:advance(20)
	eq(b.ns.Ledger:View(id).state, "open")
	eq(a.ns.Ledger:View(id).state, "open")
	-- Rubbish does no harm.
	for _, text in ipairs({ "", ";", "1R", "1R;x;C", "1K;1;9;a.b", "1K;1;1", "1H;1,2", "1G", "1S;0;a", "9Z;1", ("1K;1;12345678"):rep(3), "1R;1;" .. ("9;"):rep(100) }) do
		w:deliver(evil, "Deadmark", text, "CHANNEL")
	end
	w:advance(30)
	b.fire("CHAT_MSG_ADDON", b.secret, b.secret, "CHANNEL", b.secret)
	b.fire("CHAT_MSG_ADDON", "Deadmark", b.secret, "CHANNEL", b.secret)
	b.check() a.check()
end

-- The error about an offline whisper is hidden only when we caused it.
do
	local w = h.world()
	local a = w:client("Mira Stormhold")
	a.load({ boards = { Horde = { bridges = { ["Off Line"] = 1800000000 } } } })
	w:advance(60)
	eq(a.filters.CHAT_MSG_SYSTEM(nil, nil, "No player named 'Off Line' is currently playing."), true)
	eq(a.filters.CHAT_MSG_SYSTEM(nil, nil, "No player named 'Some Body' is currently playing."), false)
	eq(a.filters.CHAT_MSG_SYSTEM(nil, nil, "You are now away."), false)
	eq(#a.prints, 1, "silent but for the line after an install")
end

-- Forty players at login do not drown each other.
do
	local w = h.world()
	local all = {}
	for i = 1, 40 do
		all[i] = w:client("Player " .. string.char(65 + i % 26) .. string.char(97 + math.floor(i / 26)) .. "x", { guild = i % 2 == 0 and "G" or nil })
		all[i].load(nil)
	end
	w:advance(60)
	for i = 1, 10 do all[i].ns.Contracts:Post("Tar Get" .. string.char(96 + i), GOLD, 48, 0) end
	w:advance(120)
	for i = 1, 40 do eq(count(all[i].ns.Ledger.contracts), 10, "player " .. i) end
	print(("       40 players, 10 bounties: %d messages, %.1f for each player"):format(w.sent, w.sent / 40))
end

-- Many who see the same player at once do not all say so.
do
	local w = h.world()
	local all = {}
	for i = 1, 30 do
		all[i] = w:client("Look " .. string.char(64 + math.ceil(i / 20)) .. string.char(97 + (i - 1) % 20), { guild = "G" })
		all[i].load(nil)
	end
	w:advance(60)
	all[1].ns.Contracts:Post("Vex Nightfall", GOLD, 48, 0)
	w:advance(60)
	local before = w.sent
	for _, x in ipairs(all) do
		x.units.nameplate1 = { name = "Vex Nightfall", guid = "Player-9-VEX", faction = "Alliance", player = true }
		x.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	end
	w:advance(20)
	assert(all[7].ns.Sightings:Of("Vex Nightfall"))
	assert(w.sent - before < 20, "said by all: " .. w.sent - before)
end

-- A newcomer gets a large board whole, and what happens now is not held up.
do
	local w = h.world()
	local old, new = w:client("Old Hand"), w:client("New Comer")
	old.load(nil)
	w:advance(60)
	local now = math.floor(w.now)
	for i = 1, 140 do
		local letters = string.char(97 + math.floor(i / 26), 97 + i % 26)
		local rec = { t = "C", id = old.ns.Ledger.MakeId("Auth " .. letters, now), author = "Auth " .. letters, rev = 1, ts = now, target = "Prey " .. letters, reward = GOLD, created = now, expires = now + 86400, cond = 0, note = "", off = 0, ghash = "" }
		assert(old.ns.Ledger:Accept(rec, true, now) == "new", letters)
	end
	new.load(nil)
	w:advance(60)
	assert(old.ns.Contracts:Post("Vex Nightfall", GOLD, 48, 0))
	w:advance(5)
	local got
	for _, e in pairs(new.ns.Ledger.contracts) do got = got or e.records.C.target == "Vex Nightfall" end
	assert(got, "the new bounty waits behind the old ones")
	w:advance(600)
	eq(count(new.ns.Ledger.contracts), 141)
	old.check() new.check()
end

-- One login is heard through the channel and the guild. That is one roll of the
-- dice, not two, or a guild would send the newcomer everything several times.
do
	local w = h.world()
	local a = w:client("Mira Stormhold", { guild = "G" })
	a.load(nil)
	w:advance(60)
	assert(a.ns.Contracts:Post("Vex Nightfall", GOLD, 48, 0))
	w:advance(20)
	local real, rolls, answers = math.random, {}, 0
	local ear = a.G.C_ChatInfo.SendAddonMessage
	a.G.C_ChatInfo.SendAddonMessage = function(prefix, message, route, target)
		if target == "New Comer" and message:sub(2, 3) == "K;" then answers = answers + 1 end
		return ear(prefix, message, route, target)
	end
	local function hello(name, route)
		a.fire("CHAT_MSG_ADDON", "Deadmark", "1H;" .. ("zz,"):rep(29) .. "zz", route, name)
	end
	math.random = function(...)
		if select("#", ...) > 0 then return real(...) end
		return table.remove(rolls, 1) or 0
	end
	for i = 1, 30 do rolls = { 0.99 } hello("Old Hand" .. string.char(96 + i % 26 + 1) .. (i > 26 and "b" or ""), "CHANNEL") end
	rolls = { 0.99 }
	hello("New Comer", "CHANNEL")
	hello("New Comer", "GUILD")
	w:advance(20)
	eq(answers, 0, "a second roll for the same login")
	-- The next hello counts again.
	w:advance(20)
	hello("New Comer", "CHANNEL")
	w:advance(20)
	math.random = real
	assert(answers > 0)
	a.check()
end

-- A question for faces never holds more names than anybody answers.
do
	local w = h.world()
	local a = w:client("Mira Stormhold")
	a.load(nil)
	w:advance(60)
	local asked, names = {}, {}
	for i = 1, 23 do names["n" .. i] = { "x" } end
	a.ns.Net.AskFaces = function(_, line) asked[#asked + 1] = select(2, line:gsub(";", "")) end
	a.ns.Ledger.Wanted = function() return { names = names } end
	a.ns.Ledger.View = function() return { target = "Ab" } end
	for _ = 1, 3 do a.ns.Faces:AskMissing() end
	eq(table.concat(asked, ","), "10,10,3")
end

-- What one player sends, by the letter of the message.
local function countFrom(x)
	local sent, real = {}, x.G.C_ChatInfo.SendAddonMessage
	x.G.C_ChatInfo.SendAddonMessage = function(prefix, message, route, target)
		local op = message:sub(2, 2)
		sent[op], sent.all = (sent[op] or 0) + 1, (sent.all or 0) + 1
		return real(prefix, message, route, target)
	end
	return sent
end
local function people(w, n)
	local all = {}
	for i = 1, n do
		all[i] = w:client("Pl " .. string.char(64 + math.ceil(i / 20)) .. string.char(97 + (i - 1) % 20))
		all[i].load(nil)
	end
	w:advance(60)
	return all
end
local function letters(i) return string.char(97 + math.floor(i / 26), 97 + i % 26) end
local function fill(w, clients, n)
	local now = math.floor(w.now)
	for i = 1, n do
		for _, x in ipairs(clients) do
			local author = "Auth " .. letters(i)
			assert(x.ns.Ledger:Accept({ t = "C", id = x.ns.Ledger.MakeId(author, now), author = author, rev = 1, ts = now, target = "Prey " .. letters(i), reward = GOLD, created = now, expires = now + 86400, cond = 0, note = "", off = 0, ghash = "" }, true, now) == "new")
		end
	end
end

-- A question or a list said to all does not have everybody send their board.
do
	local w = h.world()
	local all = people(w, 20)
	fill(w, all, 20)
	w:advance(1200)
	local ids = {}
	for id in pairs(all[1].ns.Ledger.contracts) do ids[#ids + 1] = id end
	local sent = countFrom(all[1])
	w:deliver(all[20], "Deadmark", "1G;" .. table.concat(ids, ";"), "CHANNEL")
	w:deliver(all[20], "Deadmark", "1K;1;0123456789abcdefghijklmnopqrst;zzz1!1", "CHANNEL")
	w:deliver(all[20], "Deadmark", "1D;" .. table.concat(ids, ";;"), "CHANNEL")
	w:advance(60)
	eq(sent.B, nil) eq(sent.K, nil) eq(sent.G, nil)
end

-- Forged pledges in one player's name do not keep that player busy.
do
	local w = h.world()
	local all = people(w, 40)
	fill(w, all, 40)
	w:advance(1300)
	local victim, evil = all[40], all[39]
	local sent = countFrom(victim)
	for id in pairs(evil.ns.Ledger.contracts) do
		w:deliver(evil, "Deadmark", "1R;1;" .. evil.ns.Codec.Encode({ t = "P", id = id, author = victim.name, amount = 1, off = 0, rev = 1, ts = math.floor(w.now) }), "CHANNEL")
		w:advance(1)
	end
	w:advance(1800)
	assert((sent.all or 0) < 150, "the victim sent " .. (sent.all or 0))
	for _, x in ipairs(all) do x.check() end
end

-- Only the missing record of a known contract travels, and a question from
-- 0.1.4, which has no mark, still gets all of it.
do
	local w = h.world()
	local all = people(w, 3)
	local a, b, c = all[1], all[2], all[3]
	fill(w, { a, b }, 1)
	c.online = false
	local id, now = first(a.ns), math.floor(w.now)
	for i = 1, 11 do
		for _, x in ipairs(i < 11 and { a, b } or { a }) do
			assert(x.ns.Ledger:Accept({ t = "P", id = id, author = "Pay " .. letters(i), amount = GOLD, off = 0, rev = 1, ts = now }, true, now) == "new")
		end
	end
	local sent = countFrom(a)
	w:advance(1300)
	eq(count(b.ns.Ledger.contracts[id].records), 12)
	eq(sent.B, 1)
	w:deliver(b, "Deadmark", "1G;" .. id, "WHISPER", a.name)
	w:advance(60)
	eq(sent.B, 13)
	a.check() b.check()
end

-- Who offers everything and sends nothing only costs a newcomer some time.
do
	local w = h.world()
	local all = people(w, 4)
	fill(w, all, 60)
	w:advance(60)
	local evil = all[4]
	local real = evil.G.C_ChatInfo.SendAddonMessage
	evil.G.C_ChatInfo.SendAddonMessage = function(prefix, message, route, target)
		return message:find("^1[BR]") and 0 or real(prefix, message, route, target)
	end
	local new = w:client("New Comer")
	new.load(nil)
	w:advance(400)
	eq(count(new.ns.Ledger.contracts), 60)
	new.check()
end
