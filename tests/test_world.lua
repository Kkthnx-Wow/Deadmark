-- Deadmark: tests/test_world.lua
-- Author: Josh "Kkthnx" Russell
--
-- Whole bounties from posting to payment, by trade and by mail.
local h = require("harness")
local eq, GOLD = h.equal, 10000
local TARGET, TGUID = "Vex Nightfall", "Player-9-VEX"

local function setup(cond, ghash)
	local w = h.world()
	local a, b, c = w:client("Mira Stormhold"), w:client("Hunt Er"), w:client("Wit Ness")
	for _, x in ipairs({ a, b, c }) do
		x.load(nil)
		x.players[TGUID] = TARGET
		x.players[b.guid] = b.name
	end
	w:advance(60)
	a.money, b.money = 100 * GOLD, 0
	assert(a.ns.Contracts:Post(TARGET, 5 * GOLD, 48, cond or 0, "", ghash))
	w:advance(3)
	return w, a, b, c, (next(b.ns.Ledger.contracts))
end

-- Kill, witness, trade: the whole deal without a typed word.
do
	local w, a, b, c, id = setup()
	b.ns.Contracts:Claim(id)
	w:advance(2)
	b.fire("PARTY_KILL", b.guid, TGUID)
	c.fire("PARTY_KILL", b.guid, TGUID)
	w:advance(15)
	local view = a.ns.Ledger:View(id)
	eq(view.state, "killed")
	eq(view.kill.grade, 3)
	eq(view.kill.rec.map, 1436)
	a.units.NPC, b.units.NPC = { name = b.name }, { name = a.name }
	a.fire("TRADE_SHOW") b.fire("TRADE_SHOW")
	local toastsBefore = b.toasts or 0
	a.trade[1], b.trade[2] = 5 * GOLD, 5 * GOLD
	a.fire("TRADE_ACCEPT_UPDATE", 1, 1) b.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	a.trade[1], b.trade[2] = 0, 0
	a.fire("TRADE_CLOSED") b.fire("TRADE_CLOSED")
	a.fire("UI_INFO_MESSAGE", 1, "Trade complete.") b.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
	w:advance(5)
	eq(b.toasts, toastsBefore + 1) -- "Payment received", and not "Check your mail" as well
	w:advance(15)
	for _, x in ipairs({ a, b, c }) do
		eq(x.ns.Ledger:View(id).state, "paid", x.name)
		eq(x.ns.Reputation:Of(a.name).paidDeals, 1)
		eq(#x.prints, 1)
		x.check()
	end
end

-- A cancelled trade pays nothing.
do
	local w, a, b, _, id = setup()
	b.fire("PARTY_KILL", b.guid, TGUID)
	w:advance(3)
	a.units.NPC = { name = b.name }
	a.fire("TRADE_SHOW")
	a.trade[1] = 5 * GOLD
	a.fire("TRADE_ACCEPT_UPDATE", 1, 0)
	a.fire("TRADE_CLOSED")
	w:advance(5)
	a.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
	w:advance(5)
	eq(b.ns.Ledger:View(id).payers[1].saysPaid, false)
end

-- Mail: counted when sent, and when the gold has really arrived.
do
	local w, a, b, _, id = setup()
	b.fire("PARTY_KILL", b.guid, TGUID)
	w:advance(3)
	a.mailMoney = 5 * GOLD
	a.G.SendMail(b.name, "Deadmark " .. id, "")
	a.fire("MAIL_SEND_SUCCESS")
	w:advance(3)
	eq(b.ns.Ledger:View(id).payers[1].saysPaid, true)
	b.mails[1] = { sender = a.name, subject = "Deadmark " .. id, money = 5 * GOLD }
	b.G.TakeInboxMoney(1)
	b.fire("PLAYER_MONEY")
	b.money = 7 * GOLD
	b.fire("PLAYER_MONEY")
	eq(b.ns.Ledger:View(id).state, "killed", "other gold came in meanwhile")
	b.money = 12 * GOLD
	b.fire("PLAYER_MONEY")
	eq(b.ns.Ledger:View(id).state, "paid")
	a.check() b.check()
end

-- The letter is filled in with a code that both sides work out alike. Gold
-- that names another kill is left to the player.
do
	local w, a, b, _, id = setup()
	b.fire("PARTY_KILL", b.guid, TGUID)
	w:advance(3)
	local G, Payment = a.G, a.ns.Payment
	local code = Payment.Code(a.ns.Ledger:View(id))
	eq(code, b.ns.Payment.Code(b.ns.Ledger:View(id)))
	assert(code:find("^" .. id:upper() .. "%-%w%w%w%w$"), code)
	eq(Payment:PrepareMail(id), nil, "no mailbox")
	a.mailOpen = true
	assert(Payment:PrepareMail(id))
	local subject, letter = G.SendMailSubjectEditBox:GetText(), G.SendMailBodyEditBox:GetText()
	eq(subject, "Deadmark " .. code .. " " .. a.ns.Ledger:View(id).target)
	assert(#subject <= 64 and #letter <= 500, #letter)
	assert(letter:find(code, 1, true) and letter:find("5g", 1, true) and letter:find(b.name, 1, true), letter)
	G.SendMailBodyEditBox:SetText("Well done!")
	assert(Payment:PrepareMail(id))
	eq(G.SendMailBodyEditBox:GetText(), "Well done!")
	G.SendMail(b.name, subject, letter)
	a.fire("MAIL_SEND_SUCCESS")
	w:advance(3)
	eq(b.ns.Ledger:View(id).payers[1].saysPaid, true)

	local function take(text)
		b.mails[1] = { sender = a.name, subject = text, money = 5 * GOLD }
		b.fire("PLAYER_MONEY")
		b.G.TakeInboxMoney(1)
		b.money = (b.money or 0) + 5 * GOLD
		b.fire("PLAYER_MONEY")
	end
	local toasts = b.toasts
	take("Deadmark " .. id .. "-????")
	eq(b.ns.Ledger:View(id).state, "killed", "a broken code is no code of ours")
	take("Deadmark " .. id .. "-0000 Somebody")
	eq(b.ns.Ledger:View(id).state, "killed", "another kill")
	eq(b.toasts, toasts + 1)
	take(subject)
	eq(b.ns.Ledger:View(id).state, "paid")
	a.check() b.check()
end

-- Conditions: in a group a solo bounty does not count.
do
	local _, _, b, _, id = setup(1)
	b.group = "P"
	b.fire("PARTY_KILL", b.guid, TGUID)
	eq(b.ns.Ledger:View(id).state, "open")
	b.group = nil
	b.fire("PARTY_KILL", b.guid, TGUID)
	eq(b.ns.Ledger:View(id).state, "killed")
end

-- Secret values, creatures and strangers lead to nothing and to no error.
do
	local _, _, b, _, id = setup()
	b.fire("PARTY_KILL", b.secret, b.secret)
	b.fire("PARTY_KILL", b.guid, b.secret)
	b.fire("UNIT_DIED", b.secret)
	b.fire("UNIT_DIED", "Creature-0-1-2-3")
	b.fire("PARTY_KILL", b.guid, "Player-9-NOBODY")
	eq(b.ns.Ledger:View(id).state, "open")
	b.units.target = { name = b.secret, guid = b.secret, faction = "Alliance", player = true }
	b.fire("PLAYER_TARGET_CHANGED")
	b.check()
end

-- The stand-in for the GUID is enough when the name stays hidden.
do
	local w = h.world()
	local x = w:client("Tmp Tmp")
	local hash = x.load(nil).Compat.GuidHash(TGUID)
	local _, _, b, _, id = setup(0, hash)
	b.players[TGUID] = nil
	b.fire("PARTY_KILL", b.guid, TGUID)
	eq(b.ns.Ledger:View(id).state, "killed")
end

-- A sighting reaches the others, is not repeated, and fades.
do
	local w, a, b = setup()
	b.units.target = { name = TARGET, guid = TGUID, faction = "Alliance", player = true }
	b.fire("PLAYER_TARGET_CHANGED")
	w:advance(3)
	local seen = a.ns.Sightings:Of(TARGET)
	eq(seen.by, "Hunt Er")
	eq(seen.x, 0.526)
	local sent = w.sent
	for _ = 1, 20 do b.fire("PLAYER_TARGET_CHANGED") end
	w:advance(3)
	eq(w.sent, sent)
	w:advance(1000)
	eq(a.ns.Sightings:Of(TARGET), nil)
	b.instance = true
	sent = w.sent
	b.fire("PLAYER_TARGET_CHANGED")
	w:advance(3)
	eq(w.sent, sent, "never from an instance")
end

-- A reload between the kill and the payment loses nothing.
do
	local w, _, b, _, id = setup()
	b.fire("PARTY_KILL", b.guid, TGUID)
	local saved = b.G.DeadmarkDB
	b.online = false
	local again = w:client("Hunt Er")
	again.load(saved)
	eq(again.ns.Ledger:View(id).state, "killed")
	eq(#again.ns.Contracts:Debts(true, "mira stormhold"), 1)
	again.check()
end

-- The two factions of one account have boards of their own.
do
	local w, a = setup()
	local saved = a.G.DeadmarkDB
	local other = w:client("Oth Er", { faction = "Alliance" })
	other.load(saved)
	eq(next(other.ns.Ledger.contracts), nil)
	local same = w:client("Sa Me")
	same.load(saved)
	assert(next(same.ns.Ledger.contracts))
	other.check()
end

-- The second yes may end the trade without an event of its own. The gold still
-- counts, and gold for an item is still asked about.
for _, sale in ipairs({ false, true }) do
	local w = h.world()
	local a, b = w:client("Mira Stormhold"), w:client("Hunt Er")
	for _, x in ipairs({ a, b }) do
		x.load(nil)
		x.players["Player-9-VEX"] = "Vex Nightfall"
	end
	w:advance(60)
	a.ns.Contracts:Post("Vex Nightfall", 5 * GOLD, 48, 0)
	w:advance(5)
	b.fire("PARTY_KILL", b.guid, "Player-9-VEX")
	w:advance(5)
	local id = next(a.ns.Ledger.contracts)
	a.units.NPC, b.units.NPC = { name = b.name, player = true }, { name = a.name, player = true }
	a.fire("TRADE_SHOW") b.fire("TRADE_SHOW")
	a.trade[1], b.trade[2] = 5 * GOLD, 5 * GOLD
	a.trade.gets, b.trade.gives = sale and "Axe" or nil, sale and "Axe" or nil
	a.trade.slot, b.trade.slot = 7, 7 -- an enchant
	a.fire("TRADE_ACCEPT_UPDATE", 1, 0) b.fire("TRADE_ACCEPT_UPDATE", 0, 1)
	a.trade[1], b.trade[2] = 0, 0
	a.fire("TRADE_ACCEPT_UPDATE", 0, 0) b.fire("TRADE_ACCEPT_UPDATE", 0, 0)
	a.fire("UI_INFO_MESSAGE", 1, "Trade complete.") b.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
	w:advance(5)
	h.equal(b.ns.Ledger:View(id).state, sale and "killed" or "paid")
	a.check() b.check()
end

-- Gold shown, accepted once, then taken out again: nobody was paid.
do
	local w, a, b, _, id = setup()
	b.fire("PARTY_KILL", b.guid, TGUID)
	w:advance(3)
	a.units.NPC, b.units.NPC = { name = b.name }, { name = a.name }
	a.fire("TRADE_SHOW") b.fire("TRADE_SHOW")
	a.trade[1], b.trade[2] = 5 * GOLD, 5 * GOLD
	a.fire("TRADE_ACCEPT_UPDATE", 1, 0) b.fire("TRADE_ACCEPT_UPDATE", 0, 1)
	a.trade[1], b.trade[2] = 0, 0
	a.fire("TRADE_ACCEPT_UPDATE", 0, 0) b.fire("TRADE_ACCEPT_UPDATE", 0, 0)
	a.fire("TRADE_ACCEPT_UPDATE", 1, 1) b.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	a.fire("UI_INFO_MESSAGE", 1, "Trade complete.") b.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
	w:advance(5)
	eq(b.ns.Ledger:View(id).state, "killed")
	eq(b.ns.Ledger:View(id).payers[1].saysPaid, false)
end
