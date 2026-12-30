-- Deadmark: tests/test_honest.lua
-- Author: Josh "Kkthnx" Russell
--
-- Honest players who were away at the wrong moment, changed their mind or paid
-- two debts at once.
local A = dofile("tests/scene.lua")
local eq, GOLD, HOUR, DAY = A.h.equal, A.GOLD, A.HOUR, A.DAY

local function view(x, id) return x.ns.Ledger:View(id) end
local function state(x, id) return view(x, id).state end
-- mine, theirs: the gold on both sides of the trade window.
local function trade(w, x, other, mine, theirs)
	x.units.NPC = { name = other.name, guid = other.guid }
	x.fire("TRADE_SHOW")
	x.trade = { mine, theirs }
	x.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	x.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
	x.fire("TRADE_CLOSED")
	w:advance(2)
end

-- Cancelled while a kill was still unknown: the poster can pay for it.
do
	local w, a, id = A.setup(0)
	local mira, hunt, wit = a[1], a[2], a[4]
	w:advance(HOUR)
	mira.online = false
	A.kill(w, hunt) w:advance(5)
	hunt.online = false
	w:advance(HOUR)
	mira = A.relog(w, mira, mira.G.DeadmarkDB)
	w:advance(1)
	-- The news of it is lost on the way.
	mira.ns.Ledger.contracts[id].records["K;" .. mira.ns.Compat.Key(hunt.name)] = nil
	mira.ns.Ledger:Touch(id)
	wit.online = false
	w:advance(900)
	assert(mira.ns.Contracts:Cancel(id)) w:advance(20)
	wit.online = true
	hunt = A.relog(w, hunt, hunt.G.DeadmarkDB)
	w:advance(1300)
	eq(state(mira, id), "cancelled")
	eq(state(hunt, id), "killed")
	local payable = mira.ns.Contracts:Payable(view(mira, id))
	eq(#payable, 1, "it was made before the cancel") eq(payable[1].rec.author, hunt.name)
	eq(#mira.ns.Contracts:Debts(false, hunt.name), 0, "no trade is booked on it by itself")
	assert(mira.ns.Contracts:RecordPaid(id, hunt.name, 5 * GOLD, "h")) w:advance(20)
	assert(hunt.ns.Contracts:RecordReceived(id, mira.name, 5 * GOLD, "h")) w:advance(1300)
	for _, x in ipairs({ mira, hunt, wit }) do eq(state(x, id), "paid", x.name) end
end

-- What the pop-up says of a kill just before and just after a cancel.
for _, case in ipairs({ { 60, "Vex Nightfall, by Hunt Er. You owe 5g." }, { -60, "Vex Nightfall, by Hunt Er, after the bounty was cancelled." } }) do
	local w, a, id = A.setup(0)
	local mira, hunt = a[1], a[2]
	w:advance(1500)
	hunt.online = false
	if case[1] < 0 then
		assert(mira.ns.Contracts:Cancel(id)) w:advance(60)
	end
	local rec = A.killRec(w, id)
	if case[1] > 0 then
		w:advance(60)
		assert(mira.ns.Contracts:Cancel(id)) w:advance(60)
	end
	rec.ts = rec.at
	hunt.online = true
	A.inject(w, hunt, rec) w:advance(5)
	eq((mira.toastSaid:gsub("|[Ww]", "")), case[2])
end

-- The poster doubts one hunter, then another.
do
	local w, a, id = A.setup(0)
	local mira, hunt, evil = a[1], a[2], a[3]
	A.kill(w, hunt)
	assert(mira.ns.Contracts:Dispute(id)) w:advance(20)
	A.kill(w, evil) w:advance(20)
	eq(view(mira, id).hunter, evil.name)
	assert(mira.ns.Contracts:Dispute(id)) w:advance(20)
	eq(view(mira, id).kill, nil)
	assert(mira.ns.Contracts:WithdrawDispute(id, evil.name)) w:advance(20)
	for _, x in ipairs(a) do eq(view(x, id).hunter, evil.name, "the one that was named") end
end

-- After a crash the poster gets back the bounty and what came of it.
do
	local w, a, id = A.setup(0)
	local mira, hunt = a[1], a[2]
	A.kill(w, hunt) w:advance(20)
	mira = A.relog(w, mira, nil)
	w:advance(300)
	assert(mira.ns.Ledger:Lost(id), "the others remind them")
	mira.G.Deadmark_Toggle() mira.ns.UI:Select(id) mira.ns.UI:Refresh()
	for _, f in ipairs(mira.frames) do
		if f:IsShown() and f.GetText and f:GetText() == "Restore" then f:Click() break end
	end
	w:advance(120)
	mira.check()
	assert(view(mira, id).kill, "the kill is there within two minutes")
end

-- One trade for two debts, one of them with two hunters.
do
	local w, a, first = A.setup(0)
	local mira, hunt, evil = a[1], a[2], a[3]
	A.kill(w, hunt) A.kill(w, evil) w:advance(20)
	hunt.players["Player-9-FOE"] = "Foe Man"
	local _, _, second = mira.ns.Contracts:Post("Foe Man", 8 * GOLD, 24, 0)
	w:advance(20)
	hunt.fire("PARTY_KILL", hunt.guid, "Player-9-FOE") w:advance(20)
	trade(w, mira, hunt, 13 * GOLD, 0) trade(w, hunt, mira, 0, 13 * GOLD)
	w:advance(20)
	eq(state(mira, second), "paid")
	assert(state(mira, first) ~= "paid", "that one is asked about")
end

-- A pledge made after a doubted kill, then raised, is not owed for that kill.
do
	local w, a, id = A.setup(0)
	local mira, hunt, wit = a[1], a[2], a[4]
	A.kill(w, hunt) w:advance(60)
	assert(mira.ns.Contracts:Dispute(id)) w:advance(60)
	assert(wit.ns.Contracts:AddGold(id, 2 * GOLD)) w:advance(60)
	assert(wit.ns.Contracts:AddGold(id, GOLD)) w:advance(60)
	assert(mira.ns.Contracts:WithdrawDispute(id)) w:advance(60)
	for _, x in ipairs(a) do eq(view(x, id).total, 5 * GOLD, x.name) end
	eq(wit.ns.Contracts:Role(view(wit, id)).owes, nil)
end

-- One pledged before the kill is owed, also after a raise.
do
	local w, a, id = A.setup(0)
	local hunt, wit = a[2], a[4]
	assert(wit.ns.Contracts:AddGold(id, 2 * GOLD)) w:advance(60)
	assert(wit.ns.Contracts:AddGold(id, GOLD)) w:advance(60)
	A.kill(w, hunt) w:advance(60)
	for _, x in ipairs(a) do eq(view(x, id).total, 8 * GOLD, x.name) end
end

-- Nobody hunts themselves or pays for it.
do
	local w, a = A.setup(0)
	local mira, hunt = a[1], a[2]
	local _, _, id = mira.ns.Contracts:Post(hunt.name, GOLD, 24, 0)
	w:advance(20)
	local ok, why = hunt.ns.Contracts:Claim(id)
	eq(ok, nil) eq(why, "This bounty is on you.")
	eq(hunt.ns.Contracts:AddGold(id, GOLD), nil)
end

-- A cancel heard from others shows as a rumour, and takes nothing away.
do
	local w, a, id = A.setup(0)
	local mira, hunt, wit = a[1], a[2], a[4]
	w:advance(HOUR)
	hunt.online = false
	assert(mira.ns.Contracts:Cancel(id)) w:advance(20)
	mira.online = false
	hunt.online = true
	w:advance(1500)
	eq(state(wit, id), "cancelled")
	eq(state(hunt, id), "open")
	eq(view(hunt, id).saidCancelled, true)
	hunt = A.relog(w, hunt, hunt.G.DeadmarkDB)
	eq(view(hunt, id).saidCancelled, true, "saved")
	mira.online = true
	w:advance(1500)
	eq(state(hunt, id), "cancelled")
end

-- No second way to pay once the hunter has confirmed.
do
	local w, a, id = A.setup(0)
	local mira, hunt = a[1], a[2]
	A.kill(w, hunt) w:advance(20)
	mira.G.Deadmark_Toggle() mira.ns.UI:Select(id) mira.ns.UI:Refresh()
	local function has(text)
		for _, f in ipairs(mira.frames) do
			if f:IsShown() and f.GetText and f:GetText() == text then return true end
		end
		return false
	end
	eq(has("Fill in mail"), true)
	assert(hunt.ns.Contracts:RecordReceived(id, mira.name, 5 * GOLD, "h")) w:advance(20)
	mira.ns.UI:Refresh()
	eq(has("Fill in mail"), false) eq(has("I have paid"), true)
	mira.check()
end

-- Damaged marks in a saved file are dropped.
do
	local w, a, id = A.setup(0)
	local wit = a[4]
	assert(wit.ns.Contracts:AddGold(id, GOLD)) w:advance(20)
	local saved = A.deep(wit.G.DeadmarkDB)
	local n = 0
	local function spoil(t)
		for k, v in pairs(t) do
			if type(v) == "table" then
				if v.t == "C" or v.t == "P" then v.saidOff, v.fresh, n = "x", {}, n + 1 end
				spoil(v)
			end
		end
	end
	spoil(saved)
	assert(n >= 2)
	wit = A.relog(w, wit, saved)
	for _, rec in pairs(wit.ns.Ledger.contracts[id].records) do eq(rec.saidOff, nil) eq(rec.fresh, nil) end
	wit.check()
end
