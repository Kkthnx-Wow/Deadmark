-- Deadmark: tests/test_tricks.lua
-- Author: Josh "Kkthnx" Russell
--
-- Tricks with the order of kills, pledges that shrink, receipts, and players who
-- keep others busy. Each one worked before the rule it tests.
local A = dofile("tests/scene.lua")
local eq, GOLD, HOUR, DAY = A.h.equal, A.GOLD, A.HOUR, A.DAY

local function setup(cond)
	local w, a, id = A.setup(cond or 0)
	return w, a[1], a[2], a[3], a[4], id
end
local function view(x, id) return x.ns.Ledger:View(id) end
local function now(w) return math.floor(w.now) end
local function late(x, who) return x.ns.Reputation:Of(who.name).late end
local function silent(x) x.ns.Ledger.MyWord = function() return {} end end
local function word(w, id, from, about, at, place, sure)
	local C = from.ns.Codec
	w:deliver(from, "Deadmark", ("1T;%s;K;%s;%s;%s;%s"):format(id, C.Escape(about), C.ToBase36(at), place, sure), "CHANNEL")
	w:advance(1)
end
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local function counted(x, op)
	local out, real = { n = 0 }, x.G.C_ChatInfo.SendAddonMessage
	x.G.C_ChatInfo.SendAddonMessage = function(prefix, text, ...)
		if text:sub(2, 2) == op then out.n = out.n + 1 end
		return real(prefix, text, ...)
	end
	return out
end

-- A claim dated before the kill, from a stranger. Nobody had the poster's word on
-- it, also after logging in again.
do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira) w:advance(HOUR)
	wit = A.relog(w, wit, wit.G.DeadmarkDB) w:advance(20)
	A.kill(w, hunt)
	local at = view(hunt, id).kill.rec.at
	w:advance(HOUR)
	A.inject(w, evil, { t = "L", id = id, since = at - 60, ends = at + HOUR, off = 0, ts = at - 60 })
	wit = A.relog(w, wit, A.deep(wit.G.DeadmarkDB)) w:advance(30)
	eq(view(wit, id).hunter, hunt.name)
	w:advance(3 * DAY)
	eq(late(wit, mira), 1)
end

-- The poster cancels after an honest kill, and a friend has one from after that.
for _, how in ipairs({ "word", "claim", "payment" }) do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira) w:advance(HOUR)
	A.kill(w, hunt)
	local at = view(hunt, id).kill.rec.at
	w:advance(60)
	local c = A.copy(mira.ns.Ledger:Contract(id)) c.rev, c.off, c.ts = c.rev + 1, 1, now(w)
	A.inject(w, mira, c) w:advance(5)
	if how == "claim" then A.inject(w, evil, { t = "L", id = id, since = now(w), ends = now(w) + HOUR, off = 0 }) end
	w:advance(5)
	local e = now(w)
	A.inject(w, evil, A.killRec(w, id, { at = e }))
	if how == "word" then word(w, id, mira, evil.name, e, 1, 1) word(w, id, mira, hunt.name, at, 2, 1) end
	if how == "payment" then A.inject(w, mira, { t = "S", id = id, about = evil.name, amount = 5 * GOLD, via = "h" }) end
	for _, x in ipairs({ hunt, wit }) do assert(view(x, id).state ~= "cancelled", how) end
end

-- A later kill of a friend, put first, gives the poster no more time.
for _, how in ipairs({ "word", "claim" }) do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira) A.kill(w, hunt)
	local at = view(hunt, id).kill.rec.at
	w:advance(40 * HOUR)
	local e = now(w)
	if how == "claim" then A.inject(w, evil, { t = "L", id = id, since = e, ends = e + HOUR, off = 0 }) w:advance(9) end
	A.inject(w, evil, A.killRec(w, id, { at = e }))
	if how == "word" then word(w, id, mira, evil.name, e, 1, 1) word(w, id, mira, hunt.name, at, 2, 1) end
	w:advance(9 * HOUR)
	eq(late(wit, mira), 1, how)
end

-- A receipt over one copper makes nobody owe for a kill that misses the terms.
do
	local w, mira, hunt, evil, wit, id = setup(2)
	assert(wit.ns.Contracts:AddGold(id, 40 * GOLD)) w:advance(HOUR)
	A.inject(w, evil, A.killRec(w, id, { flags = 0 }))
	A.inject(w, mira, { t = "S", id = id, about = evil.name, amount = 5 * GOLD, via = "h" })
	A.inject(w, evil, { t = "R", id = id, about = wit.name, amount = 1, via = "h" })
	eq(#wit.ns.Contracts:Debts(false, evil.name), 0)
	w:advance(3 * DAY)
	eq(late(hunt, wit), 0)
end

-- A made-up kill is turned down for the pledger first and for all others later.
-- What they pledged before it is not owed for the next kill.
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(wit.ns.Contracts:AddGold(id, 40 * GOLD)) w:advance(HOUR)
	A.inject(w, evil, A.killRec(w, id))
	local d = { t = "D", id = id, about = evil.name, off = 0, at = view(wit, id).kill.rec.at, ts = now(w), rev = 1 }
	w:advance(30)
	A.inject(w, mira, A.deep(d), wit.name) w:advance(60)
	assert(wit.ns.Contracts:Unpledge(id)) w:advance(60)
	assert(wit.ns.Contracts:AddGold(id, GOLD)) w:advance(60)
	A.inject(w, mira, A.deep(d)) w:advance(600)
	A.kill(w, hunt) w:advance(60)
	for _, x in ipairs({ hunt, wit }) do eq(view(x, id).total, 6 * GOLD, x.name) end
end

-- Made smaller twice: once under a made-up kill, once after the true one.
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(evil.ns.Contracts:AddGold(id, 40 * GOLD)) w:advance(HOUR)
	A.inject(w, wit, A.killRec(w, id)) w:advance(60)
	A.inject(w, evil, { t = "P", id = id, rev = 2, amount = 39 * GOLD, off = 0 }) w:advance(60)
	assert(mira.ns.Contracts:Dispute(id)) w:advance(600)
	A.kill(w, hunt) w:advance(600)
	for _, x in ipairs({ mira, hunt }) do eq(view(x, id).total, 44 * GOLD, x.name) end
	A.inject(w, evil, { t = "P", id = id, rev = 3, amount = 1, off = 0 }) w:advance(60)
	for _, x in ipairs({ mira, hunt }) do eq(view(x, id).total, 44 * GOLD, x.name) end
end

-- A made-up receipt does not hold a pledge at an older amount.
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(wit.ns.Contracts:AddGold(id, GOLD)) w:advance(300)
	w.drop[hunt.name] = true
	assert(wit.ns.Contracts:AddGold(id, 39 * GOLD)) w:advance(2)
	w.drop[hunt.name] = nil
	A.inject(w, evil, A.killRec(w, id))
	A.inject(w, evil, { t = "R", id = id, about = wit.name, amount = GOLD, via = "h" }) w:advance(300)
	assert(mira.ns.Contracts:Dispute(id)) w:advance(300)
	A.kill(w, hunt) w:advance(HOUR)
	eq(view(hunt, id).total, 45 * GOLD)
end

-- Somebody reports a new kill all the time: the poster does not tell the order
-- each time.
do
	local w, mira, hunt, evil, _, id = setup()
	A.kill(w, hunt) w:advance(400)
	local sent = counted(mira, "T")
	for rev = 1, 60 do
		A.inject(w, evil, A.killRec(w, id, { rev = rev })) w:advance(11)
	end
	assert(sent.n < 40, "told " .. sent.n .. " times")
end

-- Who says that all bounties are their own and sends none stops no newcomer.
do
	local w = A.h.world()
	local all = {}
	for i, name in ipairs({ "Aa Aa", "Bb Bb", "Cc Cc", "Ev Il" }) do all[i] = w:client(name) all[i].load(nil) end
	w:advance(60)
	local ids = {}
	for i = 1, 100 do
		local author = "Auth " .. string.char(97 + math.floor(i / 26), 97 + i % 26)
		ids[i] = all[1].ns.Ledger.MakeId(author, now(w))
		for _, x in ipairs(all) do
			assert(x.ns.Ledger:Accept({ t = "C", id = ids[i], author = author, rev = 1, ts = now(w), target = "Prey " .. author:sub(6), reward = GOLD, created = now(w), expires = now(w) + DAY, cond = 0, note = "", off = 0, ghash = "" }, true, now(w)) == "new")
		end
	end
	w:advance(60)
	local evil, new = all[4], w:client("New Comer")
	local real = evil.G.C_ChatInfo.SendAddonMessage
	evil.G.C_ChatInfo.SendAddonMessage = function(prefix, text, ...)
		return text:find("^1[BRF]") and 0 or real(prefix, text, ...)
	end
	w:after(20, function()
		for i = 1, 100, 20 do
			local line = "1K;0;0"
			for j = i, i + 19 do line = line .. ";" .. ids[j] .. "!1" end
			w:deliver(evil, "Deadmark", line, "WHISPER", new.name)
		end
	end)
	for i = 1, 60 do w:after(20 + i * 20, function() w:deliver(evil, "Deadmark", "1B;1;x", "WHISPER", new.name) end) end
	new.load(nil)
	w:advance(900)
	eq(count(new.ns.Ledger.contracts), 100)
	new.check()
end

-- Three questions of somebody else do not stop a link in chat from opening.
do
	local w, mira, hunt, evil, wit, id = setup()
	w.drop[mira.name] = true
	local new = w:client("New Comer") new.load(nil) w:advance(60)
	w.drop[mira.name] = nil
	new.ns.Ledger.contracts[id] = nil
	for _, x in ipairs({ hunt, wit }) do x.online = false end
	w:deliver(evil, "Deadmark", "1H;x", "WHISPER", mira.name) w:advance(1)
	for _ = 1, 4 do w:deliver(evil, "Deadmark", "1G" .. (";" .. id):rep(20), "WHISPER", mira.name) end
	evil.online = false
	w:advance(20)
	new.ns.Net:OnMessage("Deadmark", "1Z", "CHANNEL", mira.name)
	new.ns.Net:Fetch(mira.name, id) w:advance(20)
	assert(new.ns.Ledger.contracts[id])
end
