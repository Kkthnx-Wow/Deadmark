-- Deadmark: tests/test_ledger.lua
-- Author: Josh "Kkthnx" Russell
--
-- How records are taken in, and what state of a contract they make together.
local h = require("harness")
local eq = h.equal
local HOUR, DAY, GOLD = 3600, 86400, 10000

local function board(name)
	local w = h.world()
	local c = w:client(name or "Mira Stormhold")
	local ns = c.load(nil)
	return w, c, ns, ns.Ledger, function() return math.floor(w.now) end
end

local function contract(ns, now, over)
	local r = { t = "C", author = "Bram Oakfist", rev = 1, ts = now, created = now, target = "Vex Nightfall", reward = 5 * GOLD, expires = now + 2 * DAY, cond = 0, off = 0, ghash = "", note = "" }
	for k, v in pairs(over or {}) do r[k] = v end
	r.id = r.id or ns.Ledger.MakeId(r.author, r.created)
	return r
end
local function rec(t, id, author, now, fields)
	local r = { t = t, id = id, author = author, rev = 1, ts = now }
	for k, v in pairs(fields) do r[k] = v end
	return r
end
local function claim(id, who, now, rev) return rec("L", id, who, now, { since = now, ends = now + 2 * HOUR, off = 0, rev = rev or 1 }) end
local function kill(id, who, now, how) return rec("K", id, who, now, { at = now, how = how or 2, flags = 3, map = 1436, x = 0.5, y = 0.5 }) end

-- A record survives the trip through the text form, special characters included.
do
	local _, _, ns, _, now = board()
	local a = contract(ns, now(), { note = "50% off; ask ~me, Jörg", target = "Élan Vaire" })
	local b = ns.Codec.Decode(ns.Codec.Split(ns.Codec.Encode(a)), 1)
	for k, v in pairs(a) do eq(b[k], v, k) end
	eq(ns.Codec.Decode(ns.Codec.Split("C;1;2"), 1), nil, "too short")
	eq(ns.Codec.Decode(ns.Codec.Split((ns.Codec.Encode(a):gsub(";0;", ";-1;", 1))), 1), nil, "bad number")
end

-- The whole way: open, claimed, killed, paid.
do
	local w, _, ns, L, now = board()
	local c = contract(ns, now())
	eq(L:Accept(c, true, now()), "new")
	eq(L:View(c.id).state, "open")
	eq(L:Accept(claim(c.id, "Hunt Er", now()), true, now()), "new")
	eq(L:View(c.id).state, "claimed")
	w:advance(600)
	eq(L:Accept(kill(c.id, "Hunt Er", now()), true, now()), "new")
	eq(L:View(c.id).state, "killed")
	eq(L:View(c.id).kill.grade, 2)
	eq(L:Accept(rec("W", c.id, "Wit Ness", now(), { about = "Hunt Er", how = 2, at = now() }), true, now()), "new")
	eq(L:View(c.id).kill.grade, 3)
	eq(L:Accept(rec("S", c.id, "Bram Oakfist", now(), { about = "Hunt Er", amount = 5 * GOLD, via = "t" }), true, now()), "new")
	eq(L:View(c.id).state, "killed", "the payer's word alone does not close it")
	eq(L:Accept(rec("R", c.id, "Hunt Er", now(), { about = "Bram Oakfist", amount = 5 * GOLD, via = "t" }), true, now()), "new")
	eq(L:View(c.id).state, "paid")
	eq(ns.Reputation:Of("bram oakfist").paidDeals, 1)
	eq(ns.Reputation:Of("Hunt Er").witnessed, 1)
end

-- A claim runs out, a late kill counts as overdue after two days.
do
	local w, _, ns, L, now = board()
	local c = contract(ns, now())
	L:Accept(c, true, now())
	L:Accept(claim(c.id, "Hunt Er", now()), true, now())
	w:advance(2 * HOUR + 1)
	eq(L:View(c.id).state, "open", "claim ran out")
	L:Accept(kill(c.id, "Hunt Er", now()), true, now())
	eq(L:View(c.id).overdue, false)
	w:advance(2 * DAY + 1)
	eq(L:View(c.id).overdue, true)
	eq(ns.Reputation:Of("Bram Oakfist").late, 1)
end

-- Nobody changes a contract for somebody else, and hearsay never beats the author.
do
	local _, _, ns, L, now = board()
	local c = contract(ns, now())
	L:Accept(c, true, now())
	local forged = contract(ns, now(), { rev = 9, off = 1 })
	eq(L:Accept(forged, false, now()), "hearsay")
	eq(L:View(c.id).state, "open")
	eq(L:Accept(contract(ns, now(), { author = "Bad Guy", id = c.id }), true, now()), "refused", "stolen id")
	eq(L:Accept(contract(ns, now(), { rev = 2, reward = GOLD }), true, now()), "refused", "a reward cannot shrink")
	eq(L:Accept(contract(ns, now(), { rev = 2, reward = 9 * GOLD }), true, now()), "new")
	eq(L:View(c.id).total, 9 * GOLD)
end

-- A forged relayed record is replaced by the real one, even with a lower revision.
do
	local _, _, ns, L, now = board()
	eq(L:Accept(contract(ns, now(), { rev = 50, off = 1 }), false, now()), "new")
	local real = contract(ns, now())
	eq(L:View(real.id).state, "open", "others cannot cancel it")
	eq(L:View(real.id).saidCancelled, true)
	eq(L:Accept(real, true, now()), "new")
	eq(L:View(real.id).state, "open")
end

-- Two hunters claim in the same second: the order of arrival does not matter.
do
	local names = {}
	for run = 1, 2 do
		local _, _, ns, L, now = board()
		local c = contract(ns, now())
		L:Accept(c, true, now())
		local a, b = claim(c.id, "Aaa Bbb", now()), claim(c.id, "Ccc Ddd", now())
		if run == 2 then a, b = b, a end
		L:Accept(a, true, now())
		L:Accept(b, true, now())
		names[run] = L:View(c.id).claim.author
	end
	eq(names[1], names[2])
end

-- A kill while somebody else holds the claim comes second.
do
	local w, _, ns, L, now = board()
	local c = contract(ns, now())
	L:Accept(c, true, now())
	L:Accept(claim(c.id, "Hunt Er", now()), true, now())
	w:advance(60)
	L:Accept(kill(c.id, "Snea Ky", now()), true, now())
	w:advance(60)
	L:Accept(kill(c.id, "Hunt Er", now()), true, now())
	eq(L:View(c.id).hunter, "Hunt Er")
end

-- The poster turns down a made-up kill: open again. A witnessed one stays.
do
	local _, _, ns, L, now = board()
	local c = contract(ns, now())
	L:Accept(c, true, now())
	L:Accept(kill(c.id, "Li Ar", now()), true, now())
	L:Accept(rec("D", c.id, "Bram Oakfist", now(), { about = "Li Ar", off = 0, at = now() }), true, now())
	eq(L:View(c.id).state, "open")
	eq(ns.Reputation:Of("Li Ar").contested, 1)
	eq(ns.Reputation:Of("Bram Oakfist").rejected, 1)
	L:Accept(rec("W", c.id, "Wit Ness", now(), { about = "Li Ar", how = 2, at = now() }), true, now())
	eq(L:View(c.id).state, "open", "a friend as a witness does not help")
	eq(ns.Reputation:Of("Bram Oakfist").rejectedSeen, 1)
end

-- A cancel after the kill does not save the poster from paying.
do
	local w, _, ns, L, now = board()
	local c = contract(ns, now())
	L:Accept(c, true, now())
	L:Accept(kill(c.id, "Hunt Er", now()), true, now())
	w:advance(60)
	L:Accept(contract(ns, c.created, { rev = 2, ts = now(), off = 1 }), true, now())
	eq(L:View(c.id).state, "killed")
end

-- Nonsense is refused, and what depends on something unseen is asked for.
do
	local _, _, ns, L, now = board()
	local c = contract(ns, now())
	eq(L:Accept(claim(c.id, "Hunt Er", now()), true, now()), "unknown")
	L:Accept(c, true, now())
	eq(L:Accept(rec("S", c.id, "Bram Oakfist", now(), { about = "Hunt Er", amount = 1, via = "t" }), true, now()), "new")
	eq(L:View(c.id).state, "open", "a payment without a kill means nothing")
	L:Accept(kill(c.id, "Vex Nightfall", now()), true, now())
	L:Accept(kill(c.id, "Bram Oakfist", now()), true, now())
	eq(L:View(c.id).state, "open", "neither the target nor the poster can be the hunter")
	eq(L:Accept(claim(c.id, "Hunt Er", now() + DAY), true, now()), "refused", "from the future")
	eq(L:Accept(contract(ns, now(), { created = now() - 50 * DAY, expires = now() - 48 * DAY }), true, now()), "refused", "too old")
	eq(L:Accept(contract(ns, now(), { target = "A|cffff0000", created = now() - 1 }), true, now()), "refused", "escape codes")
	eq(L:Accept(contract(ns, now(), { note = "|TInterface\\x:99|t", created = now() - 2 }), true, now()), "refused", "texture in note")
end

-- The most one player can promise, and for how long.
do
	local _, _, ns, L, now = board()
	eq(L:Accept(contract(ns, now(), { reward = 50 * GOLD + 1 }), true, now()), "refused")
	eq(L:Accept(contract(ns, now(), { expires = now() + 3 * DAY + 1 }), true, now()), "refused")
	eq(L:Accept(contract(ns, now(), { reward = 50 * GOLD, expires = now() + 3 * DAY }), true, now()), "new")
end

-- A bounty nobody went for is passed on for a day after its end, not longer.
do
	local w, _, ns, L, now = board()
	local c = contract(ns, now())
	L:Accept(c, true, now())
	w:advance(2 * DAY + HOUR)
	eq(L:View(c.id).state, "expired")
	eq(L:IsShared(c.id, now()), true)
	w:advance(DAY)
	eq(L:IsShared(c.id, now()), false)
end

-- One player cannot flood the board, and can be ignored.
do
	local _, _, ns, L, now = board()
	local took = 0
	for i = 1, 40 do
		if L:Accept(contract(ns, now(), { created = now() - i, target = "Tar Get" .. string.char(96 + i % 26 + 1) }), true, now()) == "new" then took = took + 1 end
	end
	eq(took, L.MAX_ACTIVE)
	L:SetIgnored("Bram Oakfist", true)
	eq(next(L.contracts), nil)
	eq(L:Accept(contract(ns, now()), true, now()), "refused")
end

-- Finished contracts leave after a while, and the track record stays.
do
	local w, _, ns, L, now = board()
	local c = contract(ns, now())
	L:Accept(c, true, now())
	L:Accept(kill(c.id, "Hunt Er", now()), true, now())
	w:advance(70 * DAY)
	L:Prune(now())
	eq(next(L.contracts), nil)
	eq(ns.Reputation:Of("Hunt Er").kills, 1)
	eq(ns.Reputation:Of("Bram Oakfist").late, 1)
end
