-- Deadmark: tests/test_hostile.lua
-- Author: Josh "Kkthnx" Russell
--
-- What a cheater, a crash or bad luck can do to a board.
local h = require("harness")
local eq, GOLD, HOUR, DAY = h.equal, 10000, 3600, 86400
local TARGET, TGUID = "Vex Nightfall", "Player-9-VEX"

local function setup(cond)
	local w = h.world()
	local mira, hunt, evil, wit = w:client("Mira Stormhold"), w:client("Hunt Er"), w:client("Ev Il"), w:client("Wit Ness")
	local all = { mira, hunt, evil, wit }
	for _, x in ipairs(all) do
		x.load(nil)
		x.players[TGUID], x.players[hunt.guid] = TARGET, hunt.name
	end
	w:advance(60)
	assert(mira.ns.Contracts:Post(TARGET, 5 * GOLD, 48, cond or 0))
	w:advance(5)
	return w, mira, hunt, evil, wit, (next(mira.ns.Ledger.contracts)), all
end

-- Sends a record as it is, whoever it names as its author.
local function inject(w, from, rec, target)
	local ns = from.ns
	rec.rev, rec.ts = rec.rev or 1, rec.ts or math.floor(w.now)
	rec.author = rec.author or from.name
	w:deliver(from, "Deadmark", "1R;" .. (rec.author == from.name and 0 or 1) .. ";" .. ns.Codec.Encode(rec), target and "WHISPER" or "CHANNEL", target)
	w:advance(1)
end
local function killRec(w, id, over)
	local r = { t = "K", id = id, at = math.floor(w.now), how = 2, flags = 3, map = 1436, x = 0.5, y = 0.5 }
	for k, v in pairs(over or {}) do r[k] = v end
	return r
end
local function realKill(w, hunter)
	hunter.fire("PARTY_KILL", hunter.guid, TGUID)
	w:advance(3)
end

-- 1. A made-up kill with a made-up receipt.
do
	local w, mira, hunt, evil, _, id = setup()
	inject(w, evil, killRec(w, id))
	inject(w, evil, { t = "R", id = id, about = mira.name, amount = 5 * GOLD, via = "h" })
	eq(mira.ns.Ledger:View(id).state, "killed", "not closed by the hunter's word")
	assert(mira.ns.Contracts:Dispute(id))
	w:advance(3)
	eq(hunt.ns.Ledger:View(id).state, "open")
	realKill(w, hunt)
	eq(mira.ns.Ledger:View(id).hunter, "Hunt Er")
	eq(#hunt.ns.Contracts:Debts(true, mira.name), 1)
end

-- 2. An invented witness, and the claim holder can still make the kill.
do
	local w, mira, hunt, evil, _, id = setup()
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(60)
	inject(w, evil, killRec(w, id))
	inject(w, evil, { t = "W", id = id, author = "No Body", about = evil.name, how = 2, at = math.floor(w.now) - 1 })
	eq(mira.ns.Ledger:View(id).state, "claimed", "against the claim it only counts when paid")
	eq(mira.ns.Ledger:View(id).kills[1].grade, 2)
	realKill(w, hunt)
	eq(mira.ns.Ledger:View(id).hunter, "Hunt Er")
	-- Dated back to before the claim: refused, or behind the one with the claim.
	inject(w, evil, killRec(w, id, { rev = 2, at = mira.ns.Ledger:Contract(id).created }))
	eq(mira.ns.Ledger:View(id).hunter, "Hunt Er")
end

-- 3. A forged receipt does not free the payer.
do
	local w, mira, hunt, evil, _, id = setup()
	realKill(w, hunt)
	inject(w, evil, { t = "R", id = id, author = hunt.name, about = mira.name, amount = 5 * GOLD, via = "h" })
	eq(mira.ns.Ledger:View(id).state, "killed")
	eq(#mira.ns.Contracts:Debts(false, hunt.name), 1)
end

-- 4. A forged pledge does not make a hunter a payer; a real one taken back neither.
do
	local w, mira, hunt, evil, _, id = setup()
	inject(w, evil, { t = "P", id = id, author = hunt.name, amount = 1, off = 0 })
	eq(mira.ns.Ledger:View(id).total, 5 * GOLD)
	assert(hunt.ns.Contracts:AddGold(id, GOLD))
	assert(hunt.ns.Contracts:Unpledge(id))
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(3)
	realKill(w, hunt)
	eq(mira.ns.Ledger:View(id).hunter, "Hunt Er")
end

-- 5. After a crash the others remember, and the player decides.
do
	local w, mira, _, evil, _, id = setup()
	mira.online = false
	local again = w:client("Mira Stormhold")
	again.load(nil)
	w:advance(400)
	eq(again.ns.Ledger.contracts[id], nil, "not on trust alone")
	assert(again.ns.Ledger:Lost(id), "offered")
	again.ns.UI:Open(id)
	again.ns.UI:ShowPage(2)
	again.check()
	again.ns.Ledger:Restore(id, math.floor(w.now))
	w:advance(5)
	assert(again.ns.Contracts:Cancel(id))
	w:advance(5)
	eq(evil.ns.Ledger:View(id).state, "cancelled")
end

-- 6. A flood of invented bounties and kills.
do
	local w, mira, hunt, evil, _, id = setup()
	for i = 1, 700 do
		local author = "Fake " .. string.char(65 + i % 26) .. string.char(97 + math.floor(i / 26))
		local created = math.floor(w.now)
		inject(w, evil, { t = "C", id = mira.ns.Ledger.MakeId(author, created), author = author, created = created, target = "No One", reward = 1, expires = created + DAY, cond = 0, off = 0, ghash = "", note = "" })
	end
	assert(mira.ns.Contracts:Post("Other Enemy", GOLD, 24, 0))
	w:advance(5)
	local got
	for _, entry in pairs(hunt.ns.Ledger.contracts) do got = got or entry.records.C.target == "Other Enemy" end
	eq(got, true, "a real bounty gets through")
	for i = 1, 12 do inject(w, evil, killRec(w, id, { author = "Fake K" .. string.char(96 + i) })) end
	realKill(w, hunt)
	eq(mira.ns.Ledger:View(id).hunter, "Hunt Er")
end

-- 7. Decoys that copy the stand-in for the GUID.
do
	local w, mira, hunt, evil, _, id = setup()
	local hash = hunt.ns.Compat.GuidHash(TGUID)
	for i = 1, 5 do
		assert(evil.ns.Contracts:Post("Decoy " .. string.char(64 + i) .. "a", 1, 24, 0, "", hash))
		w:advance(2)
	end
	w:advance(20)
	realKill(w, hunt)
	eq(mira.ns.Ledger:View(id).hunter, "Hunt Er")
end

-- 8. A claim dated back.
do
	local w, mira, hunt, evil, _, id = setup()
	w:advance(HOUR)
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(600)
	local now = math.floor(w.now)
	inject(w, evil, { t = "L", id = id, rev = 2, since = now - 3000, ends = now + HOUR, off = 0 })
	eq(mira.ns.Ledger:View(id).claim.author, "Hunt Er")
end

-- 9. Ways out after the kill.
do
	local w, mira, hunt, evil, _, id = setup()
	assert(evil.ns.Contracts:AddGold(id, 50 * GOLD))
	w:advance(3)
	local posted = mira.ns.Ledger:Contract(id)
	w:advance(HOUR)
	realKill(w, hunt)
	inject(w, evil, { t = "P", id = id, rev = 2, amount = 50 * GOLD, off = 1 })
	eq(hunt.ns.Ledger:View(id).total, 55 * GOLD, "taken back too late")
	local cancel = {}
	for k, v in pairs(posted) do cancel[k] = v end
	cancel.rev, cancel.off = 2, 1
	inject(w, mira, cancel)
	eq(hunt.ns.Ledger:View(id).state, "killed", "cancelled with an old date")
	w:advance(3 * DAY)
	eq(hunt.ns.Reputation:Of("Mira Stormhold").late, 1)
	eq(hunt.ns.Reputation:Of("Ev Il").late, 1)
end

-- 10. A doubted report does not spoil the real kill later.
do
	local w, mira, hunt, _, _, id = setup()
	assert(hunt.ns.Proof:SubmitByHand(id))
	w:advance(3)
	assert(mira.ns.Contracts:Dispute(id))
	w:advance(60)
	eq(hunt.ns.Ledger:View(id).state, "open")
	realKill(w, hunt)
	eq(mira.ns.Ledger:View(id).state, "killed")
	eq(mira.ns.Ledger:View(id).kill.grade, 2)
end

-- 11. The order of arrival leaves no difference, and the network goes quiet.
do
	local w, mira, hunt, _, wit, id, all = setup()
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(3)
	assert(hunt.ns.Contracts:Release(id))
	w:advance(3)
	assert(hunt.ns.Contracts:AddGold(id, GOLD))
	w:advance(3)
	local late = w:client("La Te")
	late.load(nil)
	w:advance(600)
	eq(late.ns.Ledger:Hash(id), mira.ns.Ledger:Hash(id))
	-- One of them ignores somebody, which is a difference for good.
	wit.ns.Ledger:SetIgnored("Hunt Er", true)
	w:advance(2 * HOUR)
	local before = w.sent
	w:advance(4 * HOUR)
	assert(w.sent - before < 400, "still talking: " .. w.sent - before)
	for _, x in ipairs(all) do x.check() end
end

-- 12. Two texts under one number: all end up with the same.
do
	local w, _, hunt, evil, wit = setup()
	local now = math.floor(w.now)
	local id = evil.ns.Ledger.MakeId(evil.name, now)
	for reward, to in pairs({ [40 * GOLD] = hunt, [GOLD] = wit }) do
		inject(w, evil, { t = "C", id = id, created = now, target = "No One", reward = reward, expires = now + DAY, cond = 0, off = 0, ghash = "", note = "" }, to.name)
	end
	assert(hunt.ns.Ledger:Hash(id) ~= wit.ns.Ledger:Hash(id), "the difference is seen")
end

-- 13. Conditions hold for a report by hand too, and for everybody else.
do
	local w, mira, hunt, evil, _, id = setup(1)
	hunt.group = "P"
	eq((hunt.ns.Proof:SubmitByHand(id)), nil)
	inject(w, evil, killRec(w, id, { flags = 2 }))
	eq(mira.ns.Ledger:View(id).state, "open")
end

-- 14. Lists of invented contracts do not hold up what is happening now.
do
	local w, mira, hunt, evil = setup()
	mira.guild, hunt.guild = "G", "G"
	for i = 1, 100 do
		local list = { "1K;0;12345678" }
		for j = 1, 30 do list[#list + 1] = ("%s%s.1"):format(string.char(97 + i % 26, 97 + math.floor(i / 26)), string.char(97 + j % 26, 97 + math.floor(j / 26))) end
		w:deliver(evil, "Deadmark", table.concat(list, ";"), "WHISPER", mira.name)
		w:advance(0.3)
	end
	hunt.realm = 7
	assert(mira.ns.Contracts:Post("Other Enemy", GOLD, 24, 0))
	w:advance(30)
	local got
	for _, entry in pairs(hunt.ns.Ledger.contracts) do got = got or entry.records.C.target == "Other Enemy" end
	eq(got, true)
	mira.check()
end

local function contract(ns, author, created, over)
	local r = { t = "C", id = ns.Ledger.MakeId(author, created), author = author, created = created, target = "No One", reward = 1, expires = created + DAY, cond = 0, off = 0, ghash = "", note = "" }
	for k, v in pairs(over or {}) do r[k] = v end
	return r
end
local function find(x, target)
	for id, entry in pairs(x.ns.Ledger.contracts) do
		if entry.records.C.target == target then return id end
	end
end

-- 15. Invented bounties in somebody's name do not silence them.
do
	local w, mira, hunt, evil = setup()
	for i = 1, 15 do
		inject(w, evil, contract(evil.ns, mira.name, math.floor(w.now) - i * 3, { target = "Decoy " .. string.char(96 + i) .. "x" }))
	end
	assert(mira.ns.Contracts:Post("Real Enemy", GOLD, 48, 0))
	w:advance(10)
	assert(find(hunt, "Real Enemy"))
end

-- 16. Nor does an invented name that gives the same id.
do
	local w, mira, hunt, evil = setup()
	local created = math.floor(w.now) + 20
	local id = mira.ns.Ledger.MakeId(mira.name, created)
	local make = hunt.ns.Ledger.MakeId
	hunt.ns.Ledger.MakeId = function(author, at) return author == "Same Id" and id or make(author, at) end
	inject(w, evil, contract(evil.ns, "Same Id", created - 40, { id = id }))
	eq(hunt.ns.Ledger:Contract(id).author, "Same Id")
	w:advance(created - w.now)
	assert(mira.ns.Contracts:Post("Real Enemy", GOLD, 48, 0))
	w:advance(5)
	eq(hunt.ns.Ledger:Contract(id).author, mira.name)
end

-- 17. A new claim with an old date does not take the hunt.
do
	local w, mira, hunt, evil, _, id = setup()
	w:advance(HOUR)
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(600)
	local at = math.floor(w.now) - 700
	inject(w, evil, { t = "L", id = id, ts = at, since = at, ends = at + 2 * HOUR, off = 0 })
	eq(hunt.ns.Ledger:View(id).claim.author, hunt.name)
	realKill(w, hunt)
	eq(mira.ns.Ledger:View(id).hunter, hunt.name)
end

-- 18. A cancel dated a minute before a kill we know of.
do
	local w, mira, hunt, _, _, id = setup()
	w:advance(HOUR)
	realKill(w, hunt)
	w:advance(60)
	local cancel = {}
	for k, v in pairs(mira.ns.Ledger:Contract(id)) do cancel[k] = v end
	cancel.rev, cancel.off, cancel.direct, cancel.ts = 2, 1, nil, math.floor(w.now) - 120
	inject(w, mira, cancel)
	eq(hunt.ns.Ledger:View(id).state, "killed")
end

-- 19. Reminders of what we "lost": a huge number, our own words, a flood.
do
	local w, mira, _, evil, _, id = setup()
	local copy = {}
	for k, v in pairs(mira.ns.Ledger:Contract(id)) do copy[k] = v end
	copy.rev, copy.direct = 20, nil
	inject(w, evil, copy, mira.name)
	eq(mira.ns.Ledger:Lost(id), nil, "nothing new in it")
	copy.rev, copy.reward = 9998, copy.reward + 1
	inject(w, evil, copy, mira.name)
	eq(mira.ns.Ledger:Lost(id), nil, "a number that would lock it")
	for i = 1, 60 do
		inject(w, evil, contract(evil.ns, mira.name, math.floor(w.now) - 100 - i), mira.name)
		inject(w, evil, { t = "P", id = "zz" .. i, author = mira.name, amount = 1, off = 0 }, mira.name)
	end
	local n = 0
	for _ in pairs(mira.ns.Ledger.lost) do n = n + 1 end
	eq(n, 20)
end

-- 20. Old inventions make room, and ignoring who brought them clears the board.
do
	local w, mira, hunt, evil = setup()
	for i = 1, 200 do
		inject(w, evil, contract(evil.ns, "Fake " .. string.char(65 + i % 26) .. string.char(97 + math.floor(i / 26)), math.floor(w.now)))
	end
	local function count()
		local n = 0
		for _, entry in pairs(mira.ns.Ledger.contracts) do n = n + (entry.records.C.direct and 0 or 1) end
		return n
	end
	eq(count(), 150)
	w:advance(3 * DAY)
	inject(w, evil, contract(evil.ns, "Honest Guy", math.floor(w.now), { target = "Relayed Foe" }))
	assert(find(mira, "Relayed Foe"))
	mira.ns.Ledger:SetIgnored(evil.name, true)
	eq(count(), 0)
end

-- 21. Ids that are no ids.
do
	local w, mira, _, evil = setup()
	for i = 1, 2 do
		inject(w, evil, { t = "P", id = ("x"):rep(150) .. i, amount = 1, off = 0 })
	end
	w:advance(5)
	mira.check()
end

-- 22. A doubted kill reported again: the poster hears of it.
do
	local w, mira, _, evil, _, id = setup()
	inject(w, evil, killRec(w, id))
	assert(mira.ns.Contracts:Dispute(id))
	w:advance(30)
	local before = mira.toasts
	inject(w, evil, killRec(w, id, { rev = 2 }))
	eq(mira.toasts, before + 1)
end

-- 23. Sightings and looks said over and over do not echo through a guild.
do
	local w, all = h.world(), {}
	for i = 1, 30 do
		all[i] = w:client("Pl " .. string.char(64 + math.ceil(i / 20)) .. string.char(96 + (i - 1) % 20 + 1), { guild = "G" })
		all[i].load(nil)
	end
	w:advance(60)
	assert(all[1].ns.Contracts:Post(TARGET, GOLD, 48, 0))
	w:advance(400)
	local ns, before = all[2].ns, w.sent
	for i = 1, 40 do
		local at = ns.Codec.ToBase36(math.floor(w.now))
		w:deliver(all[2], "Deadmark", "1S;0;" .. table.concat({ ns.Codec.Escape(TARGET), ns.Codec.ToBase36(1436), "a", "a", at }, ";"), "CHANNEL")
		w:deliver(all[2], "Deadmark", "1F;0;" .. ns.Faces.Pack({ name = TARGET, class = i % 2 + 3, race = 1, sex = 2, level = 60, guild = "", at = math.floor(w.now) }), "CHANNEL")
		w:advance(1)
	end
	w:advance(20)
	assert(w.sent - before < 150, "echo: " .. w.sent - before)
end

-- 24. A damaged file costs what is damaged, not the addon.
do
	local w = h.world()
	local x = w:client("Mira Stormhold")
	x.load({ ignored = { a = 1 }, boards = { Horde = {
		contracts = { abc = { records = {} }, abd = true, abe = { records = { C = { t = "C", id = "abe" } } } },
		lost = { abc = { C = 1 }, abd = "x" }, bridges = { [1] = true }, past = { a = { name = "A" }, b = 1 },
		faces = { ["vex nightfall"] = { name = TARGET, at = 1, class = 99 }, x = 3 },
	} } })
	w:advance(60)
	assert(x.ns.Contracts:Post(TARGET, GOLD, 48, 0))
	x.ns.UI:Open()
	for page = 1, 4 do x.ns.UI:ShowPage(page) end
	x.check()
end

-- A hunter who denies the payment marks nobody as a bad payer.
do
	local w, mira, hunt, _, _, id = setup()
	realKill(w, hunt)
	assert(mira.ns.Contracts:RecordPaid(id, hunt.name, 5 * GOLD, "t"))
	w:advance(3 * DAY)
	local rep = mira.ns.Reputation:Of(mira.name)
	eq(rep.late, 0)
	eq(rep.unconfirmed, 1)
end

-- A false report of where somebody is does not keep the true one from going
-- out; a true one from somebody beside us does.
do
	local h = require("harness")
	local w = h.world()
	local a, liar = w:client("Mira Stormhold"), w:client("Li Ar")
	a.load(nil) liar.load(nil)
	w:advance(60)
	assert(a.ns.Contracts:Post("Vex Nightfall", 10000, 48, 0))
	w:advance(60)
	local sent = 0
	local send = a.ns.Net.SendSighting
	a.ns.Net.SendSighting = function(...) sent = sent + 1 return send(...) end
	a.units.nameplate1 = { name = "Vex Nightfall", guid = "Player-9-VEX", faction = "Alliance", player = true }
	local function say(x, y)
		local B = a.ns.Codec.ToBase36
		a.ns.Sightings:Receive("Li Ar", { "1S", "0", "Vex Nightfall", B(1436), B(x), B(y), B(math.floor(w.now)) })
		w:advance(2)
		a.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
		w:advance(4)
	end
	say(900, 900)
	h.equal(sent, 1, "the lie silenced us")
	h.equal(a.ns.Sightings:Of("Vex Nightfall").by, "Mira Stormhold")
	w:advance(70)
	say(530, 90)
	h.equal(sent, 1, "said twice")
	a.check()
end

-- A made-up bounty in somebody's name, with a kill nobody paid, is no bad mark.
do
	local w, mira, hunt, evil = setup()
	local then_ = math.floor(w.now) - 4 * DAY
	local fake = contract(evil.ns, mira.name, then_, { target = "Some Body" })
	inject(w, evil, fake)
	inject(w, evil, killRec(w, fake.id, { at = then_ + DAY, ts = then_ + DAY }))
	w:advance(3 * DAY)
	eq(hunt.ns.Reputation:Of(mira.name).late, 0)
end

-- A kill dated back to before a cancel changes nothing.
do
	local w, mira, _, evil, wit, id = setup()
	w:advance(HOUR)
	assert(mira.ns.Contracts:Cancel(id))
	w:advance(DAY)
	local at = mira.ns.Ledger:Contract(id).created + 60
	inject(w, evil, killRec(w, id, { at = at, ts = at }))
	eq(wit.ns.Ledger:View(id).state, "cancelled")
	eq(#mira.ns.Contracts:Debts(false, evil.name), 0)
end

-- Somebody copies a kill with an earlier time: they come second, also when an
-- onlooker saw the target die. The poster can still pick who gets the gold.
do
	local w, mira, hunt, evil, wit, id = setup()
	hunt.fire("PARTY_KILL", hunt.guid, TGUID)
	wit.fire("UNIT_DIED", TGUID)
	w:advance(1)
	local at = math.floor(w.now) - 5
	inject(w, evil, killRec(w, id, { at = at, ts = at }))
	w:advance(10)
	for _, x in ipairs({ mira, hunt, wit }) do
		local view = x.ns.Ledger:View(id)
		eq(view.hunter, hunt.name)
		eq(view.kill.grade, 2, "a death seen is no kill seen")
		eq(#view.rivals, 1)
	end
	eq(#mira.ns.Contracts:Payable(mira.ns.Ledger:View(id)), 2)
	mira.ns.UI:Open(id)
	mira.check()
	mira.mailOpen = true
	assert(mira.ns.Payment:PrepareMail(id, evil.name))
	eq(mira.G.SendMailNameEditBox:GetText(), evil.name)
	assert(mira.ns.Contracts:RecordPaid(id, hunt.name, 5 * GOLD, "h"))
	eq(#mira.ns.Contracts:Payable(mira.ns.Ledger:View(id)), 0)
end

-- One player fills a contract with records: the people in it still get through.
do
	local w, mira, hunt, evil, wit, id = setup()
	for i = 1, 40 do
		local name = "Zz " .. string.char(97 + i % 26, 97 + math.floor(i / 26))
		inject(w, evil, { t = "S", id = id, about = name, amount = 1, via = "h" })
		inject(w, evil, { t = "R", id = id, about = name, amount = 1, via = "h" })
		inject(w, evil, { t = "D", id = id, about = name, off = 0, at = 1 })
		inject(w, evil, { t = "W", id = id, about = name, how = 2, at = 1 })
	end
	hunt.fire("PARTY_KILL", hunt.guid, TGUID)
	wit.fire("PARTY_KILL", hunt.guid, TGUID)
	w:advance(10)
	eq(mira.ns.Ledger:View(id).kill.grade, 3)
	assert(mira.ns.Contracts:RecordPaid(id, hunt.name, 5 * GOLD, "h"))
	assert(hunt.ns.Contracts:RecordReceived(id, mira.name, 5 * GOLD, "h"))
	w:advance(5)
	eq(wit.ns.Ledger:View(id).state, "paid")
end

-- A false kill keeps nobody from making the real one, and reporting it anew
-- after each doubt ends at the second.
do
	local w, mira, hunt, evil, _, id = setup()
	inject(w, evil, killRec(w, id))
	realKill(w, hunt)
	eq(#mira.ns.Ledger:View(id).kills, 2)
	local doubts = 0
	for rev = 2, 8 do
		if mira.ns.Ledger:View(id).hunter == evil.name and mira.ns.Contracts:Dispute(id) then
			doubts = doubts + 1
		end
		w:advance(1)
		inject(w, evil, killRec(w, id, { rev = rev }))
	end
	assert(doubts <= 2, "doubts: " .. doubts)
	eq(mira.ns.Ledger:View(id).hunter, hunt.name)
end

-- Claims: not stolen with an old date, and nobody holds all of them.
do
	for _, try in ipairs({ { rev = 1, back = 170 }, { rev = 2, back = 3000 } }) do
		local w, mira, hunt, evil, _, id = setup()
		w:advance(HOUR)
		assert(hunt.ns.Contracts:Claim(id))
		w:advance(2)
		local at = math.floor(w.now) - try.back
		inject(w, evil, { t = "L", id = id, rev = try.rev, ts = at, since = at, ends = at + 2 * HOUR, off = 0 })
		eq(mira.ns.Ledger:View(id).claim.author, hunt.name)
	end
	local w, mira, _, evil = setup()
	for i = 1, 4 do
		assert(mira.ns.Contracts:Post("Foe " .. string.char(65 + i) .. "a", GOLD, 48, 0))
		w:advance(1)
	end
	w:advance(5)
	local held = 0
	for id in pairs(mira.ns.Ledger.contracts) do
		inject(w, evil, { t = "L", id = id, since = math.floor(w.now), ends = math.floor(w.now) + 2 * HOUR, off = 0 })
		held = held + (mira.ns.Ledger:View(id).claim and 1 or 0)
	end
	eq(held, 3)
end

-- The board of one player who writes thousands stays small.
do
	local w, mira, hunt, evil = setup()
	local now = math.floor(w.now)
	for i = 1, 200 do
		inject(w, evil, contract(evil.ns, evil.name, now - 10 * DAY - i, { expires = now - 9 * DAY - i }))
	end
	local n = 0
	for _ in pairs(hunt.ns.Ledger.contracts) do n = n + 1 end
	assert(n <= 61, "kept " .. n)
	assert(mira.ns.Contracts:Post("Real Enemy", GOLD, 48, 0))
	w:advance(5)
	assert(find(hunt, "Real Enemy"))
end

-- Gold for something in the trade window pays no bounty by itself.
do
	local w, mira, hunt, _, _, id = setup()
	realKill(w, hunt)
	for x, other in pairs({ [mira] = hunt, [hunt] = mira }) do
		x.units.NPC = { name = other.name, guid = other.guid }
		x.fire("TRADE_SHOW")
		x.trade = x == mira and { 5 * GOLD, 0, gets = "Sword" } or { 0, 5 * GOLD, gives = "Sword" }
		x.fire("TRADE_ACCEPT_UPDATE", 1, 1)
		x.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
	end
	w:advance(5)
	eq(mira.ns.Ledger:View(id).state, "killed")
	eq(mira.ns.Ledger:View(id).payers[1].saysPaid, false)
	mira.check() hunt.check()
end

-- A stranger's complaints, over and over, are no news.
do
	local w, mira, _, evil, _, id = setup()
	local before = mira.toasts or 0
	for i = 1, 20 do
		inject(w, evil, { t = "D", id = id, about = mira.name, rev = i, off = (i + 1) % 2, at = 1 }, mira.name)
	end
	eq((mira.toasts or 0) - before, 0)
end

-- What others say we lost stays small, and a whispered sighting is no sighting.
do
	local w, mira, hunt, evil, _, id = setup()
	for i = 1, 60 do
		inject(w, evil, { t = "S", id = id, author = mira.name, about = "Zz " .. string.char(97 + i % 26, 97 + math.floor(i / 26)), amount = 1, via = "h" }, mira.name)
	end
	local n = 0
	for _ in pairs(mira.ns.Ledger:Lost(id)) do n = n + 1 end
	eq(n, 8)
	local B = evil.ns.Codec.ToBase36
	w:deliver(evil, "Deadmark", "1S;0;" .. table.concat({ TARGET, B(1436), "1", "1", B(math.floor(w.now)) }, ";"), "WHISPER", hunt.name)
	w:advance(1)
	eq(hunt.ns.Sightings:Of(TARGET), nil)
end

-- After a recorded kill the claim holder waits for gold, and cannot spoil it.
do
	local w, mira, hunt, evil, _, id = setup()
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(5)
	inject(w, evil, killRec(w, id))
	realKill(w, hunt)
	eq(hunt.ns.Proof:SubmitByHand(id), nil)
	eq(hunt.ns.Contracts:Release(id), nil)
	eq(mira.ns.Ledger:View(id).hunter, hunt.name)
	eq(mira.ns.Ledger:View(id).kill.grade, 2)
end

-- A made-up kill with a made-up receipt neither stops the real hunter nor
-- closes the contract while two are in the running.
do
	local w, mira, hunt, evil, _, id = setup()
	inject(w, evil, killRec(w, id))
	inject(w, evil, { t = "R", id = id, about = mira.name, amount = 5 * GOLD, via = "h" })
	realKill(w, hunt)
	eq(#mira.ns.Contracts:Payable(mira.ns.Ledger:View(id)), 2)
	w:advance(3 * DAY)
	assert(mira.ns.Ledger:View(id).state ~= "paid")
end

-- A forged claim in somebody's name does not use up their time.
do
	local w, mira, hunt, evil, _, id = setup()
	local now = math.floor(w.now)
	inject(w, evil, { t = "L", id = id, author = hunt.name, rev = 5, ts = now, since = now - DAY, ends = now + 2 * HOUR, off = 0 })
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(3)
	eq(mira.ns.Ledger:View(id).claim.author, hunt.name)
end

-- With two in the running, gold to one of them books nothing by itself, and
-- who pledged waits for the poster.
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(wit.ns.Contracts:AddGold(id, 2 * GOLD))
	w:advance(3)
	realKill(w, hunt)
	inject(w, evil, killRec(w, id))
	eq(#wit.ns.Contracts:Payable(wit.ns.Ledger:View(id)), 0)
	mira.units.NPC = { name = evil.name, guid = evil.guid }
	mira.fire("TRADE_SHOW")
	mira.trade = { 20 * GOLD, 0 }
	mira.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	mira.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
	w:advance(3)
	eq(mira.ns.Ledger:View(id).hunter, hunt.name)
	assert(mira.ns.Contracts:RecordPaid(id, hunt.name, 5 * GOLD, "h"))
	w:advance(3)
	eq(#wit.ns.Contracts:Payable(wit.ns.Ledger:View(id)), 1)
end

-- A pledge taken back can come again smaller, but not after a kill.
do
	local w, mira, hunt, evil, _, id = setup()
	assert(evil.ns.Contracts:AddGold(id, 50 * GOLD))
	w:advance(2)
	assert(evil.ns.Contracts:Unpledge(id))
	w:advance(2)
	assert(evil.ns.Contracts:AddGold(id, 10 * GOLD))
	w:advance(2)
	eq(mira.ns.Ledger:View(id).total, 15 * GOLD)
	realKill(w, hunt)
	eq(evil.ns.Contracts:Unpledge(id), nil)
	inject(w, evil, { t = "P", id = id, rev = 4, amount = 10 * GOLD, off = 1 })
	inject(w, evil, { t = "P", id = id, rev = 5, amount = 1, off = 0 })
	eq(mira.ns.Ledger:View(id).total, 15 * GOLD)
end

-- Mail that comes back leaves the reward open, and paying again closes it.
do
	local w, mira, hunt, _, _, id = setup()
	realKill(w, hunt)
	local subject = "Deadmark " .. mira.ns.Payment.Code(mira.ns.Ledger:View(id))
	mira.mailMoney = 5 * GOLD
	mira.G.SendMail("Hunt", subject, "")
	mira.fire("MAIL_SEND_SUCCESS")
	w:advance(2)
	eq(#mira.ns.Contracts:Payable(mira.ns.Ledger:View(id)), 0, "typed by first name")
	mira.mails[1] = { sender = "Hunt", subject = subject, money = 5 * GOLD, returned = true }
	mira.G.TakeInboxMoney(1)
	mira.money = mira.money + 5 * GOLD
	mira.fire("PLAYER_MONEY")
	eq(#mira.ns.Contracts:Payable(mira.ns.Ledger:View(id)), 1)
	assert(mira.ns.Contracts:RecordPaid(id, hunt.name, 5 * GOLD, "h"))
	eq(#mira.ns.Contracts:Payable(mira.ns.Ledger:View(id)), 0)
	mira.check()
end

-- One mail pays for one payer, also when two have the same first name.
do
	local w, _, hunt, _, _, id = setup()
	local other = w:client("Mira Ash")
	other.load(nil)
	w:advance(400)
	assert(other.ns.Contracts:AddGold(id, 2 * GOLD))
	w:advance(3)
	realKill(w, hunt)
	hunt.mails[1] = { sender = "Mira", subject = "Deadmark " .. hunt.ns.Payment.Code(hunt.ns.Ledger:View(id)), money = 5 * GOLD }
	hunt.G.TakeInboxMoney(1)
	hunt.money = hunt.money + 5 * GOLD
	hunt.fire("PLAYER_MONEY")
	eq(hunt.ns.Ledger:View(id).paid, 0)
end

-- A kill made against a claim can still be paid when the contract is over.
do
	local w, mira, hunt, evil, _, id = setup()
	w:advance(47 * HOUR)
	assert(evil.ns.Contracts:Claim(id))
	w:advance(3)
	realKill(w, hunt)
	w:advance(2 * HOUR)
	eq(mira.ns.Ledger:View(id).state, "expired")
	mira.ns.UI:Open(id)
	assert(mira.ns.Contracts:PayableTo(mira.ns.Ledger:View(id), hunt.name))
	assert(mira.ns.Contracts:RecordPaid(id, hunt.name, 5 * GOLD, "h"))
	eq(mira.ns.Ledger:View(id).hunter, hunt.name)
	mira.check()
end

-- A claim first heard of after a kill does not cover it, whatever its date.
do
	local w, mira, hunt, evil, _, id = setup()
	w:advance(20 * 60)
	realKill(w, hunt)
	w:advance(300)
	local since = math.floor(w.now) - 600
	inject(w, evil, { t = "L", id = id, ts = since, since = since, ends = since + 2 * HOUR, off = 0 })
	eq(mira.ns.Ledger:View(id).hunter, hunt.name)
end

-- Old dates do not get anybody more hunts, and a release dated to the past is
-- no hour's break.
do
	local w, mira, hunt, evil, _, id = setup()
	local ids = { id }
	for i = 1, 5 do
		local _, _, new = mira.ns.Contracts:Post("Foe " .. ("abcde"):sub(i, i):rep(3), GOLD, 48, 0)
		ids[#ids + 1] = new
		w:advance(3)
	end
	w:advance(200)
	local base = math.floor(w.now) - 150
	for rev = 1, 2 do
		for n, one in ipairs(ids) do
			local at = base + math.floor((n - 1) / 3) * 3
			inject(w, evil, { t = "L", id = one, rev = rev, ts = at, since = at, ends = at + (rev == 1 and 1 or 2 * HOUR), off = 0 })
		end
	end
	local held = 0
	for _, one in ipairs(ids) do
		held = held + (hunt.ns.Ledger:View(one).claim and 1 or 0)
	end
	assert(held <= hunt.ns.Ledger.MAX_HUNTS, held)
end
do
	local w, _, hunt, evil, _, id = setup()
	local rev, held = 0, 0
	local function claim(off)
		rev = rev + 1
		local now = math.floor(w.now)
		inject(w, evil, { t = "L", id = id, rev = rev, since = now, ends = off == 1 and 0 or now + 2 * HOUR, off = off })
	end
	for round = 1, 16 do
		if round > 1 then claim(1) end
		claim(0)
		held = held + (hunt.ns.Ledger:View(id).claim and 1 or 0)
		w:advance(2 * HOUR - 60)
	end
	assert(held < 16, "held for good")
end

-- What a helper planted earlier gets no better place when its author confirms it.
do
	local w, mira, hunt, evil, wit, id = setup()
	local planted = killRec(w, id, { rev = 1, ts = math.floor(w.now), author = evil.name })
	inject(w, wit, planted)
	w:advance(60)
	realKill(w, hunt)
	planted.author = evil.name
	inject(w, evil, planted)
	eq(mira.ns.Ledger:View(id).hunter, hunt.name)
end

-- A pledger does not get out with a kill of their own, and nobody opens a paid
-- deal again.
do
	local w, mira, hunt, evil, _, id = setup()
	assert(evil.ns.Contracts:AddGold(id, 50 * GOLD))
	w:advance(60)
	local at = evil.ns.Ledger:Own("P", id).ts - 10
	realKill(w, hunt)
	inject(w, evil, killRec(w, id, { at = at }))
	eq(hunt.ns.Ledger:View(id).total, 55 * GOLD)
end
do
	local w, mira, hunt, evil, _, id = setup()
	realKill(w, hunt)
	assert(mira.ns.Contracts:RecordPaid(id, hunt.name, 5 * GOLD, "h"))
	w:advance(3)
	assert(hunt.ns.Contracts:RecordReceived(id, mira.name, 5 * GOLD, "h"))
	w:advance(DAY)
	inject(w, evil, { t = "P", id = id, amount = 50 * GOLD, off = 0 })
	eq(hunt.ns.Ledger:View(id).state, "paid")
	eq(hunt.ns.Ledger:View(id).total, 5 * GOLD)
end

-- A pledge gives no extra room for witness reports.
do
	local w, mira, hunt, evil, wit, id = setup()
	inject(w, evil, { t = "P", id = id, amount = 1, off = 0 })
	for i = 1, 20 do
		inject(w, evil, { t = "W", id = id, about = "Foe " .. ("abcdefghijklmnopqrst"):sub(i, i):rep(3), how = 2, at = math.floor(w.now) })
	end
	realKill(w, hunt)
	inject(w, wit, { t = "W", id = id, about = hunt.name, how = 2, at = mira.ns.Ledger:View(id).kill.rec.at })
	eq(mira.ns.Ledger:View(id).kill.grade, 3)
end

-- Lists that lead nowhere keep nobody from the same offer by others.
do
	local w, mira, _, evil, _, id = setup()
	local late = w:client("La Te")
	late.load(nil)
	w:advance(2)
	for _ = 1, 3 do
		w:deliver(evil, "Deadmark", "1K;0;0;" .. id .. "." .. evil.ns.Codec.ToBase36(evil.ns.Ledger:Hash(id)), "WHISPER", late.name)
		w:advance(1)
	end
	evil.online = false
	w:advance(300)
	assert(late.ns.Ledger:View(id))
end

-- Right after login the board may be behind, so a cancel has to wait.
do
	local w, mira, hunt, _, _, id = setup()
	mira.online = false
	realKill(w, hunt)
	w:advance(HOUR)
	local back = w:client(mira.name)
	back.load(mira.G.DeadmarkDB)
	w:advance(5)
	eq(back.ns.Contracts:Cancel(id), nil)
	w:advance(300)
	eq(back.ns.Ledger:View(id).hunter, hunt.name)
end

-- Doubting, taking it back and doubting again is about one kill. The second
-- kill turned down is about the hunter.
do
	local w, mira, hunt, _, _, id = setup()
	realKill(w, hunt)
	assert(mira.ns.Contracts:Dispute(id))
	assert(mira.ns.Contracts:WithdrawDispute(id))
	assert(mira.ns.Contracts:Dispute(id))
	w:advance(HOUR)
	realKill(w, hunt)
	eq(mira.ns.Ledger:View(id).hunter, hunt.name)
	assert(mira.ns.Contracts:Dispute(id))
	w:advance(HOUR)
	realKill(w, hunt)
	eq(mira.ns.Ledger:View(id).kill, nil)
end

-- A pledge made after the kill cannot hold up the payment or complain, whatever
-- its date and number say. One made in time is still owed.
for _, trick in ipairs({ {}, { rev = 2 }, { back = 1800 }, { rumour = true, back = 1800 } }) do
	local w, mira, hunt, evil, wit, id = setup()
	w:advance(HOUR)
	assert(wit.ns.Contracts:AddGold(id, GOLD))
	w:advance(3)
	realKill(w, hunt)
	w:advance(5)
	local ts = math.floor(w.now) - (trick.back or 0)
	if trick.rumour then
		inject(w, wit, { t = "P", id = id, author = evil.name, amount = 9 * GOLD, off = 0, ts = ts })
	end
	inject(w, evil, { t = "P", id = id, amount = 9 * GOLD, off = 0, rev = trick.rev, ts = ts })
	inject(w, evil, { t = "D", id = id, about = hunt.name, off = 0, at = mira.ns.Ledger:View(id).kill.rec.at })
	for _, x in ipairs({ mira, hunt }) do
		local view = x.ns.Ledger:View(id)
		eq(view.total, 6 * GOLD)
		eq(#view.payers, 2)
		eq(view.state, "killed")
	end
	-- The pledge made in time can still be raised, and stays owed.
	inject(w, wit, { t = "P", id = id, amount = 2 * GOLD, off = 0, rev = 2 })
	eq(hunt.ns.Ledger:View(id).total, 7 * GOLD)
end

-- A kill that is turned down opens the bounty again, and new pledges count.
do
	local w, mira, hunt, evil, wit, id = setup()
	inject(w, evil, killRec(w, id))
	assert(mira.ns.Contracts:Dispute(id))
	w:advance(3)
	assert(wit.ns.Contracts:AddGold(id, GOLD))
	w:advance(3)
	eq(hunt.ns.Ledger:View(id).total, 6 * GOLD)
	realKill(w, hunt)
	eq(hunt.ns.Ledger:View(id).total, 6 * GOLD)
end

-- A pledge made while the hunter was offline counts, even when they kill before
-- their board has caught up.
do
	local w, mira, hunt, _, wit, id = setup()
	hunt.online = false
	w:advance(HOUR)
	assert(wit.ns.Contracts:AddGold(id, GOLD))
	w:advance(HOUR)
	local back = w:client(hunt.name)
	back.players[TGUID] = TARGET
	back.load(hunt.G.DeadmarkDB)
	w:advance(10)
	realKill(w, back)
	w:advance(300)
	for _, x in ipairs({ mira, wit, back }) do eq(x.ns.Ledger:View(id).total, 6 * GOLD, x.name) end
end

-- Pledges, false kills and crashes, one after the other.
local function deep(t)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do out[k] = deep(v) end
	return out
end
-- Logs in again with an older file, as after a crash.
local function relog(w, x, file)
	x.online = false
	local y = w:client(x.name)
	for k, v in pairs(x.players) do y.players[k] = v end
	y.load(file)
	return y
end
local function totals(id, want, ...)
	for _, x in ipairs({ ... }) do eq(x.ns.Ledger:View(id).total, want * GOLD, x.name) end
end

-- A pledge that crosses a false kill counts for the next real one.
do
	local w, mira, hunt, evil, wit, id = setup()
	inject(w, evil, killRec(w, id))
	inject(w, wit, { t = "P", id = id, amount = 40 * GOLD, off = 0 })
	totals(id, 5, hunt)
	assert(mira.ns.Contracts:Dispute(id))
	w:advance(HOUR)
	totals(id, 45, mira, hunt)
	realKill(w, hunt)
	totals(id, 45, mira, hunt)
end

-- One that was taken back before the kill does not come back after it.
do
	local w, mira, hunt, evil, wit, id = setup()
	inject(w, evil, { t = "P", id = id, amount = 1, off = 1 })
	w:advance(100)
	realKill(w, hunt)
	inject(w, evil, { t = "P", id = id, rev = 2, amount = 40 * GOLD, off = 0 })
	totals(id, 5, mira, hunt, wit)
end

-- A lost pledge that is restored after the kill is owed on the own board too.
do
	local w, mira, hunt, _, wit, id = setup()
	local file = deep(wit.G.DeadmarkDB)
	assert(wit.ns.Contracts:AddGold(id, 40 * GOLD))
	w:advance(1200)
	local back = relog(w, wit, file)
	w:advance(20)
	realKill(w, hunt)
	w:advance(400)
	back.ns.Ledger:Restore(id, math.floor(w.now))
	w:advance(10)
	totals(id, 45, mira, hunt, back)
end

-- A raise lost in a crash does not stand in the way of cancelling, and is still
-- owed to who made the kill before that.
for _, press in ipairs({ true, false }) do
	local w, mira, hunt, evil, _, id = setup()
	local file = deep(mira.G.DeadmarkDB)
	assert(mira.ns.Contracts:AddGold(id, 5 * GOLD))
	w:advance(60)
	local back = relog(w, mira, file)
	w:advance(400)
	if press then back.ns.Ledger:Discard(id) end
	assert(back.ns.Contracts:Cancel(id))
	w:advance(60)
	for _, x in ipairs({ back, hunt, evil }) do eq(x.ns.Ledger:View(id).state, "cancelled", x.name) end
	totals(id, 10, hunt, evil)
end

-- "Not mine", and then a new pledge: everybody sees it.
do
	local w, mira, hunt, _, wit, id = setup()
	local file = deep(wit.G.DeadmarkDB)
	assert(wit.ns.Contracts:AddGold(id, 5 * GOLD))
	w:advance(60)
	assert(wit.ns.Contracts:Unpledge(id))
	w:advance(60)
	local back = relog(w, wit, file)
	w:advance(400)
	back.ns.Ledger:Discard(id)
	assert(back.ns.Contracts:AddGold(id, 7 * GOLD))
	w:advance(60)
	totals(id, 12, mira, hunt, back)
end

-- A lie the player turned down does not hide what they really lost later.
do
	local w, mira, hunt, evil, _, id = setup()
	inject(w, evil, { t = "S", id = id, author = mira.name, about = "Some One", amount = 1, via = "h" }, mira.name)
	assert(mira.ns.Ledger:Lost(id))
	mira.ns.Ledger:Discard(id)
	eq(mira.ns.Ledger:Lost(id), nil)
	local file = deep(mira.G.DeadmarkDB)
	realKill(w, hunt)
	assert(mira.ns.Contracts:RecordPaid(id, hunt.name, 5 * GOLD, "t"))
	w:advance(10)
	local back = relog(w, mira, file)
	w:advance(900)
	assert(back.ns.Ledger:Lost(id), "the payment")
end

-- Gold that came back, and a doubt after that: the next hunter can be paid.
do
	local w, mira, hunt, evil, _, id = setup()
	inject(w, evil, killRec(w, id))
	assert(mira.ns.Contracts:RecordPaid(id, evil.name, 5 * GOLD, "m"))
	w:advance(60)
	local kill = mira.ns.Ledger:View(id).kill.rec
	inject(w, mira, { t = "D", id = id, about = evil.name, off = 0, at = kill.at })
	eq(hunt.ns.Ledger:View(id).state, "open")
	realKill(w, hunt)
	eq(hunt.ns.Ledger:View(id).hunter, hunt.name)
end

-- Who missed that a pledge was taken back takes the smaller one after it.
do
	local w, mira, hunt, _, wit, id = setup()
	assert(wit.ns.Contracts:AddGold(id, 40 * GOLD))
	w:advance(60)
	w.drop[hunt.name] = true
	assert(wit.ns.Contracts:Unpledge(id))
	w:advance(60)
	w.drop[hunt.name] = nil
	assert(wit.ns.Contracts:AddGold(id, 10 * GOLD))
	w:advance(60)
	totals(id, 15, mira, hunt, wit)
end

-- A claim from before the poster's login holds against a kill just after it.
do
	local w, mira, hunt, evil, _, id = setup()
	local file = deep(mira.G.DeadmarkDB)
	mira.online = false
	w:advance(600)
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(1200)
	local back = relog(w, mira, file)
	w:advance(15)
	realKill(w, evil)
	w:advance(900)
	eq(back.ns.Ledger:View(id).state, "claimed")
end

-- A damaged file starts.
do
	local w, mira, _, _, _, id = setup()
	local file = deep(mira.G.DeadmarkDB)
	file.boards.Horde.contracts[id].records.C.from = {}
	file.boards.Horde.contracts[id].records.C.owed = "x"
	local back = relog(w, mira, file)
	w:advance(60)
	assert(back.ns.Contracts:Post("Some One", GOLD, 24, 0))
	back.check()
end

-- A payer sends the same pledge again after the kill, with a later date on it.
do
	local w, mira, hunt, _, wit, id = setup()
	inject(w, wit, { t = "P", id = id, amount = 40 * GOLD, off = 0 })
	w:advance(600)
	realKill(w, hunt)
	for _ = 1, 3 do
		w:advance(60)
		inject(w, wit, { t = "P", id = id, amount = 40 * GOLD, off = 0 })
	end
	totals(id, 45, mira, hunt)
end

-- A kill heard right after login is no open door for backdated records later.
do
	local w, mira, hunt, evil, wit, id = setup()
	local file = deep(mira.G.DeadmarkDB)
	mira.online = false
	w:advance(600)
	local back = relog(w, mira, file)
	w:advance(15)
	local before = math.floor(w.now) - 10
	realKill(w, hunt)
	w:advance(1200)
	inject(w, wit, { t = "P", id = id, amount = 40 * GOLD, off = 0, ts = before })
	inject(w, evil, { t = "L", id = id, ts = before, since = before, ends = before + 2 * HOUR, off = 0 })
	totals(id, 5, back)
	eq(back.ns.Ledger:View(id).hunter, hunt.name)
	eq(back.ns.Ledger:View(id).state, "killed")
end

-- Somebody passes on a pledge in another's name, dated after the kill. The real
-- one, which comes from its author later, still counts.
for _, early in ipairs({ true, false }) do
	local w, mira, hunt, evil, wit, id = setup()
	local before = math.floor(w.now)
	mira.online = false
	w:advance(5)
	local back = relog(w, mira, deep(mira.G.DeadmarkDB))
	w:advance(10)
	local forged = { t = "P", id = id, author = wit.name, amount = 40 * GOLD, off = 0, ts = math.floor(w.now) + 60 }
	if early then inject(w, evil, forged, back.name) end
	realKill(w, hunt)
	if not early then inject(w, evil, forged, back.name) end
	inject(w, wit, { t = "P", id = id, amount = 40 * GOLD, off = 0, ts = before }, back.name)
	totals(id, 45, back)
end

-- A kill told by somebody else at login, and by the hunter much later, does not
-- open the first minutes again.
do
	local w, mira, hunt, evil, wit, id = setup()
	local file = deep(mira.G.DeadmarkDB)
	mira.online = false
	w:advance(600)
	local kill = killRec(w, id, { author = hunt.name, ts = math.floor(w.now) })
	hunt.online = false
	local back = relog(w, mira, file)
	w:advance(10)
	inject(w, evil, deep(kill), back.name)
	eq(back.ns.Ledger:View(id).kill, nil)
	w:advance(500)
	inject(w, hunt, deep(kill), back.name)
	assert(back.ns.Ledger:View(id).kill)
	inject(w, wit, { t = "P", id = id, amount = 40 * GOLD, off = 0, ts = kill.at - 5 }, back.name)
	inject(w, evil, { t = "L", id = id, ts = kill.at - 5, since = kill.at - 5, ends = kill.at + HOUR, off = 0 }, back.name)
	totals(id, 5, back)
	eq(back.ns.Ledger:View(id).hunter, hunt.name)
end
