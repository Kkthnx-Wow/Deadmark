-- Deadmark: tests/test_everyday.lua
-- Author: Josh "Kkthnx" Russell
--
-- What honest players run into: half a name, two debts at once, a second kill,
-- a new guild, another character, a damaged file.
local h = require("harness")
local eq, GOLD, HOUR = h.equal, 10000, 3600
local TARGET, TGUID = "Vex Nightfall", "Player-9-VEX"

local function setup()
	local w = h.world()
	local mira, hunt, wit = w:client("Mira Stormhold"), w:client("Hunt Er"), w:client("Wit Ness")
	for _, x in ipairs({ mira, hunt, wit }) do
		x.load(nil)
		x.players[TGUID] = TARGET
	end
	w:advance(60)
	assert(mira.ns.Contracts:Post(TARGET, 5 * GOLD, 48, 0))
	w:advance(5)
	return w, mira, hunt, wit, (next(mira.ns.Ledger.contracts))
end
local function kill(w, hunter, guid)
	hunter.fire("PARTY_KILL", hunter.guid, guid or TGUID)
	w:advance(5)
end

-- A first name fits nobody where players have surnames, and does elsewhere.
do
	local w, mira = setup()
	eq(mira.ns.Contracts:Post("Zed", GOLD, 24, 0), nil)
	assert(mira.ns.Contracts:Post(" zed  blackwood ", GOLD, 24, 0))
	assert(mira.ns.Ledger:BountiesOn("Zed Blackwood"))
	w:advance(2)
	assert(mira.ns.Contracts:Post("\195\164rger \195\182st", GOLD, 24, 0))
	assert(mira.ns.Ledger:BountiesOn("\195\132rger \195\150st"), "typed without capitals")
	eq(mira.ns.Compat.TypedName("Zo\195\171 \195\159a"), "Zo\195\171 \195\159a", "only first letters, and only those with a capital")
	local solo = w:client("Solo")
	solo.load(nil)
	w:advance(60)
	assert(solo.ns.Contracts:Post("Zed", GOLD, 24, 0))
end

-- A kill under somebody else's claim does not block the next one.
do
	local w, mira, hunt, wit, id = setup()
	assert(wit.ns.Contracts:Claim(id))
	w:advance(5)
	kill(w, hunt)
	eq(mira.ns.Ledger:View(id).state, "claimed")
	local first = hunt.ns.Ledger:Own("K", id).at
	kill(w, hunt)
	eq(hunt.ns.Ledger:Own("K", id).at, first, "while that claim lasts the first one stays")
	w:advance(2.5 * HOUR)
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(5)
	assert(hunt.ns.Contracts:Release(id), "the old kill is no reason to keep the claim")
	w:advance(5)
	assert(hunt.ns.Contracts:Claim(id))
	w:advance(5)
	kill(w, hunt)
	for _, x in ipairs({ mira, hunt, wit }) do
		eq(x.ns.Ledger:View(id).state, "killed")
		eq(x.ns.Ledger:View(id).hunter, hunt.name)
	end
	eq(hunt.ns.Contracts:Release(id), nil)
end

-- Two debts to the same hunter: gold of exactly one amount pays that one.
do
	local w, mira, hunt, _, id = setup()
	kill(w, hunt)
	hunt.players["Player-9-FOE"] = "Foe Man"
	local _, _, second = mira.ns.Contracts:Post("Foe Man", 10 * GOLD, 24, 0)
	w:advance(5)
	kill(w, hunt, "Player-9-FOE")
	for _, p in ipairs({ { mira, hunt, { 10 * GOLD, 0 } }, { hunt, mira, { 0, 10 * GOLD } } }) do
		local x, other = p[1], p[2]
		x.units.NPC = { name = other.name, guid = other.guid }
		x.fire("TRADE_SHOW")
		x.trade = p[3]
		x.fire("TRADE_MONEY_CHANGED")
		x.fire("TRADE_ACCEPT_UPDATE", 1, 1)
		x.fire("UI_INFO_MESSAGE", 1, "Trade complete.")
	end
	w:advance(5)
	for _, x in ipairs({ mira, hunt }) do
		eq(x.ns.Ledger:View(second).state, "paid")
		eq(x.ns.Ledger:View(id).state, "killed")
	end
end

-- After a kill that was turned down a pledge can come back smaller.
do
	local w, mira, hunt, wit, id = setup()
	kill(w, hunt)
	assert(mira.ns.Contracts:Dispute(id))
	w:advance(5)
	assert(wit.ns.Contracts:AddGold(id, 5 * GOLD))
	w:advance(2)
	assert(wit.ns.Contracts:Unpledge(id))
	w:advance(2)
	assert(wit.ns.Contracts:AddGold(id, GOLD))
	w:advance(5)
	eq(mira.ns.Ledger:View(id).total, 6 * GOLD)
end

-- A new guild shows at once.
do
	local w, mira = setup()
	mira.units.player.look = { 4, 1, 2, 60, "New Guild" }
	mira.fire("PLAYER_GUILD_UPDATE", mira.secret)
	mira.fire("PLAYER_GUILD_UPDATE", "party1")
	assert(mira.ns.Faces:Of(mira.name).guild ~= "New Guild")
	mira.fire("PLAYER_GUILD_UPDATE", "player")
	eq(mira.ns.Faces:Of(mira.name).guild, "New Guild")
	mira.check()
end

-- What one character lost is not offered to another.
do
	local w, mira, hunt, _, id = setup()
	local rec = mira.ns.Codec.Decode(mira.ns.Codec.Split(mira.ns.Codec.Encode(mira.ns.Ledger:Contract(id))), 1)
	rec.rev, rec.reward = 2, 9 * GOLD
	mira.ns.Ledger:Found(rec, math.floor(w.now), hunt.name)
	assert(mira.ns.Ledger:Lost(id))
	local me = mira.ns.me
	mira.ns.me = "Other Me"
	eq(mira.ns.Ledger:Lost(id), nil)
	mira.ns.me = me
	assert(mira.ns.Ledger:Lost(id))
end

-- One damaged record does not stop the addon.
do
	local w, mira, hunt, _, id = setup()
	kill(w, hunt)
	local file = mira.G.DeadmarkDB
	for _, rec in pairs(mira.ns.Ledger.contracts[id].records) do
		if rec.t == "K" then rec.about = 5 end
	end
	mira.online = false
	local again = w:client("Mira Stormhold")
	again.load(file)
	w:advance(60)
	eq(again.ns.Ledger:View(id).state, "killed")
	again.check()
end
