-- Deadmark: tests/test_word.lua
-- Author: Josh "Kkthnx" Russell
--
-- Boards that heard the same records at other times agree by the word of the
-- poster and the hunter. Then everything somebody could try with that word.
local A = dofile("tests/scene.lua")
local eq, GOLD, HOUR, DAY = A.h.equal, A.GOLD, A.HOUR, A.DAY

local function setup()
	local w, a, id = A.setup(0)
	return w, a[1], a[2], a[3], a[4], id
end
-- word(from, "K", hunter, at, place, sure): what a changed addon could send.
local function word(w, id, from, t, about, at, place, sure)
	local C = from.ns.Codec
	w:deliver(from, "Deadmark", ("1T;%s;%s;%s;%s;%s;%s"):format(id, t, C.Escape(about), C.ToBase36(at), place, sure), "CHANNEL")
	w:advance(1)
end
local function silent(x) x.ns.Ledger.MyWord = function() return {} end end
local function view(x, id) return x.ns.Ledger:View(id) end
local function now(w) return math.floor(w.now) end

-- Honest: somebody who was away sees the hunters in the order of the poster.
do
	local w, mira, hunt, evil, wit, id = setup()
	w.drop[wit.name] = true
	A.kill(w, hunt) w:advance(HOUR)
	w.drop[wit.name] = nil
	A.kill(w, evil) w:advance(3 * HOUR)
	for _, x in ipairs({ mira, hunt, evil, wit }) do eq(view(x, id).hunter, hunt.name, x.name) x.check() end
	eq(wit.ns.Ledger:Hash(id), mira.ns.Ledger:Hash(id))
	-- It is still there after logging out.
	local back = A.relog(w, wit, wit.G.DeadmarkDB)
	eq(view(back, id).hunter, hunt.name)
end
-- Honest: a pledge the hunter never heard of before the kill. All say the same.
do
	local w, mira, hunt, evil, wit, id = setup()
	w.drop[hunt.name], w.drop[mira.name] = true, true
	assert(wit.ns.Contracts:AddGold(id, 3 * GOLD)) w:advance(1)
	hunt.fire("PARTY_KILL", hunt.guid, A.TGUID) w:advance(1)
	w.drop[hunt.name], w.drop[mira.name] = nil, nil
	w:advance(3 * HOUR)
	for _, x in ipairs({ mira, hunt, evil, wit }) do eq(view(x, id).total, 5 * GOLD, x.name) end
end
-- Honest: pledged and raised in the seconds before the kill was heard of. Nobody
-- expects it, so it must not make them late on their own board either.
do
	local w, mira, hunt, evil, wit, id = setup()
	w.drop[wit.name] = true
	A.kill(w, hunt)
	assert(wit.ns.Contracts:AddGold(id, GOLD)) w:advance(10)
	assert(wit.ns.Contracts:AddGold(id, GOLD)) w:advance(1)
	w.drop[wit.name] = nil
	w:advance(1500)
	for _, x in ipairs({ mira, hunt, wit }) do eq(view(x, id).total, 5 * GOLD, x.name) end
	w:advance(3 * DAY)
	eq(wit.ns.Reputation:Of(wit.name).late, 0)
end
-- Honest: taken back, pledged again with less, and the kill came here first.
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(evil.ns.Contracts:AddGold(id, 4 * GOLD)) w:advance(5)
	assert(evil.ns.Contracts:Unpledge(id)) w:advance(5)
	wit.online = false
	assert(evil.ns.Contracts:AddGold(id, GOLD)) w:advance(300)
	A.kill(w, hunt)
	local rec = A.copy(hunt.ns.Ledger.contracts[id].records["K;hunt er"])
	wit.online = true
	A.inject(w, hunt, rec) w:advance(2 * HOUR)
	eq(view(wit, id).total, 6 * GOLD)
	eq(wit.ns.Ledger:Hash(id), mira.ns.Ledger:Hash(id))
end
-- A hunter cannot add gold: the pledge would never have counted.
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(evil.ns.Contracts:Claim(id)) w:advance(3)
	A.kill(w, hunt)
	eq(hunt.ns.Contracts:AddGold(id, GOLD), nil)
end

-- Strangers and hunters have no word on the order, and garbage breaks nothing.
do
	local w, mira, hunt, evil, wit, id = setup()
	A.kill(w, hunt) w:advance(60) A.kill(w, evil)
	local first, second = view(wit, id).kills[1].rec.at, view(wit, id).kills[2].rec.at
	word(w, id, evil, "K", evil.name, second, 1, 1) word(w, id, evil, "K", hunt.name, first, 2, 0)
	eq(view(wit, id).hunter, hunt.name)
	for _, text in ipairs({ "1T", "1T;;;;;;", "1T;" .. id .. ";K;;0;0;0", "1T;" .. id .. ";K;Hunt Er;zzzzzzzzzz;999;1", "1T;nope;P;Hunt Er;1;1;1", "1T;" .. id .. ";C;Hunt Er;1;1;1;1" }) do
		w:deliver(mira, "Deadmark", text, "CHANNEL") w:advance(1)
	end
	for _, x in ipairs({ hunt, evil, wit }) do x.check() end
end
-- Poster and accomplice: a kill dated back, put first, "heard in time". The poster
-- is still late for the true one, and who pledged owes nobody and is not late.
do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira)
	assert(wit.ns.Contracts:AddGold(id, 3 * GOLD)) w:advance(HOUR)
	A.kill(w, hunt)
	local at = view(wit, id).kill.rec.at
	w:advance(HOUR)
	A.inject(w, evil, A.killRec(w, id, { at = at - 60, ts = at - 60 }))
	word(w, id, mira, "K", evil.name, at - 60, 1, 1) word(w, id, mira, "K", hunt.name, at, 2, 1)
	eq(#wit.ns.Contracts:Debts(false, evil.name), 0)
	w:advance(3 * DAY)
	eq(view(wit, id).overdue, true)
	eq(wit.ns.Reputation:Of(mira.name).late, 1, "poster")
	eq(wit.ns.Reputation:Of(wit.name).late, 0, "pledger")
end
-- The same with no true kill: a made-up old one makes no pledger late.
do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira)
	assert(wit.ns.Contracts:AddGold(id, 3 * GOLD)) w:advance(3 * HOUR)
	local at = now(w) - 2 * HOUR
	A.inject(w, evil, A.killRec(w, id, { at = at, ts = at }))
	word(w, id, mira, "K", evil.name, at, 1, 1)
	w:advance(3 * DAY)
	eq(hunt.ns.Reputation:Of(wit.name).late, 0)
	eq(wit.ns.Reputation:Of(wit.name).late, 0)
end
-- Poster and accomplice: a claim dated back before the true kill. Who was there
-- does not believe that it stands in the way.
do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira)
	w:advance(HOUR)
	A.kill(w, hunt)
	local at = view(wit, id).kill.rec.at
	w:advance(60)
	A.inject(w, evil, { t = "L", id = id, since = at - 60, ends = at + HOUR, off = 0, ts = at - 60 })
	word(w, id, mira, "K", hunt.name, at, 1, 0)
	eq(view(wit, id).hunter, hunt.name) eq(view(hunt, id).hunter, hunt.name)
	w:advance(3 * DAY)
	eq(wit.ns.Reputation:Of(mira.name).late, 1)
end
-- The poster's word alone stands in nobody's way, also for who was away: it takes
-- a claim from before the kill.
for _, claimed in ipairs({ false, true }) do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira)
	w.drop[wit.name] = true
	A.kill(w, hunt) w:advance(HOUR)
	w.drop[wit.name] = nil
	w:advance(HOUR)
	if claimed then A.inject(w, evil, { t = "L", id = id, since = now(w), ends = now(w) + HOUR, off = 0 }) end
	word(w, id, mira, "K", hunt.name, view(hunt, id).kill.rec.at, 1, 0)
	eq(view(wit, id).hunter, hunt.name)
end
-- A cancel: an old kill put first neither undoes it nor hides one that does.
do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira)
	w:advance(3 * HOUR)
	assert(mira.ns.Contracts:Cancel(id)) w:advance(5)
	local at = now(w) - 2 * HOUR
	A.inject(w, evil, A.killRec(w, id, { at = at, ts = at }))
	word(w, id, mira, "K", evil.name, at, 1, 1)
	eq(view(wit, id).state, "cancelled")
end
do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira)
	w:advance(3 * HOUR)
	A.kill(w, hunt) w:advance(60)
	local at, old = view(wit, id).kill.rec.at, now(w) - 2 * HOUR
	A.inject(w, evil, A.killRec(w, id, { at = old, ts = old }))
	word(w, id, mira, "K", evil.name, old, 1, 1) word(w, id, mira, "K", hunt.name, at, 2, 1)
	local c = A.copy(mira.ns.Ledger:Contract(id)) c.rev, c.off, c.ts = c.rev + 1, 1, now(w)
	A.inject(w, mira, c)
	eq(view(wit, id).state, "killed") eq(view(wit, id).hunter, hunt.name)
end
-- A pledge dated back after the kill, and the poster says they knew it.
do
	local w, mira, hunt, evil, wit, id = setup()
	A.kill(w, hunt)
	local at = view(wit, id).kill.rec.at
	w:advance(60)
	A.inject(w, evil, { t = "P", id = id, amount = GOLD, off = 0, ts = at - 5 })
	word(w, id, mira, "P", evil.name, at, 0, 1)
	word(w, id, evil, "P", evil.name, at, 0, 1)
	eq(view(wit, id).total, 5 * GOLD)
	eq(wit.ns.Ledger.contracts[id].records["P;ev il"].word, nil, "nothing is kept")
end
-- A pledge that gets smaller after the kill, dated before it.
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(evil.ns.Contracts:AddGold(id, 10 * GOLD)) w:advance(HOUR)
	A.kill(w, hunt)
	A.inject(w, evil, { t = "P", id = id, rev = 2, amount = 1, off = 0, ts = now(w) - 600 })
	for _, x in ipairs({ mira, hunt, wit }) do eq(view(x, id).total, 15 * GOLD, x.name) end
	A.inject(w, evil, { t = "P", id = id, rev = 3, amount = 1, off = 1, ts = now(w) - 600 })
	for _, x in ipairs({ mira, hunt, wit }) do eq(view(x, id).total, 15 * GOLD, "taken back, " .. x.name) end
end
-- The hunter turns on somebody who pledged: "did not know it" after they paid,
-- and "knew it" days after "did not know it".
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(wit.ns.Contracts:AddGold(id, 3 * GOLD)) w:advance(HOUR)
	A.kill(w, evil)
	local at = view(wit, id).kill.rec.at
	assert(wit.ns.Contracts:RecordPaid(id, evil.name, 3 * GOLD, "h")) w:advance(3)
	A.inject(w, evil, { t = "R", id = id, about = wit.name, amount = 3 * GOLD, via = "h" })
	word(w, id, evil, "P", wit.name, at, 0, 0)
	eq(hunt.ns.Reputation:Of(wit.name).paidDeals, 1)
end
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(wit.ns.Contracts:AddGold(id, 3 * GOLD)) w:advance(HOUR)
	A.kill(w, evil)
	local at = view(wit, id).kill.rec.at
	word(w, id, evil, "P", wit.name, at, 0, 0)
	w:advance(3 * DAY)
	word(w, id, evil, "P", wit.name, at, 0, 1)
	eq(hunt.ns.Reputation:Of(wit.name).late, 0)
	eq(wit.ns.Reputation:Of(wit.name).late, 0)
end

-- The same tricks on boards that logged in right before the kill, the hunter's own
-- among them. Old dates in later news are no better for them.
do
	local w, mira, hunt, evil, wit, id = setup()
	silent(mira)
	assert(evil.ns.Contracts:AddGold(id, 10 * GOLD)) w:advance(HOUR)
	hunt, wit = A.relog(w, hunt, hunt.G.DeadmarkDB), A.relog(w, wit, wit.G.DeadmarkDB)
	w:advance(20)
	A.kill(w, hunt)
	local at = view(hunt, id).kill.rec.at
	eq(hunt.ns.Ledger.contracts[id].records["K;hunt er"].early, true)
	w:advance(HOUR)
	A.inject(w, evil, { t = "P", id = id, rev = 2, amount = 1, off = 0, ts = at - 60 })
	for _, x in ipairs({ mira, hunt, wit }) do eq(view(x, id).total, 15 * GOLD, x.name) end
	A.inject(w, wit, { t = "L", id = id, since = at - 60, ends = at + HOUR, off = 0, ts = at - 60 })
	word(w, id, mira, "K", hunt.name, at, 1, 0)
	eq(view(hunt, id).hunter, hunt.name)
end

-- Asked on the channel, or by who is not asked for it, nobody answers.
do
	local w, mira, hunt, evil, wit, id = setup()
	A.kill(w, hunt) w:advance(60) A.kill(w, evil) w:advance(300)
	local sent, real = 0, mira.G.C_ChatInfo.SendAddonMessage
	mira.G.C_ChatInfo.SendAddonMessage = function(prefix, text, ...)
		if text:find("^1T") then sent = sent + 1 end
		return real(prefix, text, ...)
	end
	w:deliver(evil, "Deadmark", "1W;" .. id, "CHANNEL") w:advance(20)
	eq(sent, 0)
	w:deliver(evil, "Deadmark", "1W;" .. id, "WHISPER", mira.name) w:advance(20)
	eq(sent, 2)
end
-- A pledge may come back smaller when the only kill was turned down.
do
	local w, mira, hunt, evil, wit, id = setup()
	assert(evil.ns.Contracts:AddGold(id, 5 * GOLD)) w:advance(5)
	A.kill(w, hunt)
	assert(mira.ns.Contracts:Dispute(id)) w:advance(HOUR)
	A.inject(w, evil, { t = "P", id = id, rev = 3, amount = GOLD, off = 0 })
	for _, x in ipairs({ mira, wit }) do eq(view(x, id).total, 6 * GOLD, x.name) end
end
