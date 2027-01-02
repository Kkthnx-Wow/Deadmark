-- Deadmark: tests/test_contracts.lua
-- Author: Josh "Kkthnx" Russell
--
-- What a player may and may not do with a contract.
local h = require("harness")
local eq, GOLD = h.equal, 10000

local w = h.world()
local a = w:client("Mira Stormhold", { guild = "G" })
local ns = a.load(nil)
local C, L = ns.Contracts, ns.Ledger
w:advance(60)

local function only() return (next(L.contracts)) end

eq(C:Post("", GOLD, 24, 0), nil)
eq(C:Post("mira stormhold", GOLD, 24, 0), nil, "not on yourself")
eq(C:Post("Vex Nightfall", 0, 24, 0), nil)
eq(C:Post("  Vex   Nightfall ", 5 * GOLD, 24, 0, ("é"):rep(50)), true)
local id = only()
eq(L:View(id).target, "Vex Nightfall")
eq(#L:Contract(id).note, 60, "cut between letters")
eq(C:Post("VEX nightfall", GOLD, 24, 0), nil, "one bounty for each target")
eq(C:Claim(id), nil, "the poster cannot hunt")
eq(C:AddGold(id, 3 * GOLD), true)
eq(L:View(id).total, 8 * GOLD)
eq(C:Cancel(id), true)
eq(L:View(id).state, "cancelled")
eq(C:AddGold(id, GOLD), nil)

-- Claims: renew, hold for a day at most, give up.
w:advance(5)
local now = math.floor(w.now)
local foreign = { t = "C", author = "Bram Oakfist", rev = 1, ts = now, created = now, target = "Vex Nightfall", reward = GOLD, expires = now + 3 * 86400, cond = 0, off = 0, ghash = "", note = "" }
foreign.id = L.MakeId(foreign.author, now)
L:Accept(foreign, true, now)
eq(C:Claim(foreign.id), true)
eq(C:AddGold(foreign.id, GOLD), nil, "not while hunting")
for _ = 1, 23 do w:advance(3600) eq(C:Claim(foreign.id), true) end
eq(L:View(foreign.id).claim.since, now)
eq(L:View(foreign.id).claim.ends, now + 86400, "the last renewal stops with the day")
w:advance(3599)
eq(L:View(foreign.id).state, "claimed")
w:advance(2)
eq((C:Claim(foreign.id)), nil, "a day is the end")
eq(L:View(foreign.id).state, "open")

-- A pledge can be taken back while it is open.
eq(C:AddGold(foreign.id, 2 * GOLD), true)
eq(L:View(foreign.id).total, 3 * GOLD)
eq(C:Unpledge(foreign.id), true)
eq(L:View(foreign.id).total, GOLD)
a.check()

-- A note keeps its zeros and loses only the blanks around it.
do
	local x = h.world():client("Bram Oakfist")
	x.load(nil)
	local _, _, id = x.ns.Contracts:Post("Vex Nightfall", GOLD, 48, 0, " bonus before 20:00 ")
	eq(x.ns.Ledger:Contract(id).note, "bonus before 20:00")
end

-- Gold on its way reads differently from gold that is owed, also when late.
do
	local x = h.world():client("Bram Oakfist")
	local state = x.load(nil).UI.State
	local owing, sent = { settled = false }, { settled = false, saysPaid = true }
	h.equal(state({ state = "killed", payers = { sent, owing } }), "Not paid yet")
	h.equal(state({ state = "killed", payers = { sent, owing }, overdue = true }), "Payment is late")
	h.equal(state({ state = "killed", payers = { sent }, overdue = true }), "Gold sent")
end
