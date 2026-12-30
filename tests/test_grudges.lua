-- Deadmark: tests/test_grudges.lua
-- Author: Josh "Kkthnx" Russell
--
-- Who killed the player, marks at nameplates, pins on the map, and the pages
-- that show them.
local h = require("harness")
local eq, GOLD = h.equal, 10000
local TARGET, TGUID = "Vex Nightfall", "Player-9-VEX"

local function setup(names)
	local w, out = h.world(), {}
	for i, name in ipairs(names or { "Mira Stormhold" }) do
		out[i] = w:client(name)
		out[i].players[TGUID] = TARGET
		out[i].load(nil)
	end
	w:advance(60)
	return w, unpack(out)
end
local function die(w, x, recap)
	x.recap = recap
	x.fire("PLAYER_DEAD")
	w:advance(2)
end
local function count(x) return #x.ns.Grudges:All() end

-- The recap names the killer. A creature with the last word does not hide them.
do
	local w, a = setup()
	die(w, a, { { sourceGUID = "Creature-0-1", sourceName = "Boar" }, { sourceGUID = TGUID } })
	eq(count(a), 1)
	local grudge = a.ns.Grudges:Of(TARGET)
	eq(grudge.name, TARGET) eq(grudge.times, 1) eq(grudge.map, 1436) eq(grudge.look.class, 4) eq(grudge.look.race, 1)
	eq(a.toasts, 1)
	die(w, a, { { sourceGUID = TGUID } })
	eq(a.ns.Grudges:Of(TARGET).times, 2) eq(count(a), 1)
	eq(#a.prints, 1, "only the line of the install")
	-- It survives a reload, and a damaged file does no harm.
	local saved = a.G.DeadmarkDB
	saved.boards.Horde.grudges.bad = { name = 5 }
	saved.boards.Horde.grudges[TARGET:lower()].look = { class = "x" }
	local again = w:client("Mira Stormhold")
	again.load(saved)
	eq(count(again), 1) eq(again.ns.Grudges:Of(TARGET).look, nil)
	again.ns.UI:Open() again.ns.UI:ShowPage(3) again.check()
	a.check()
end

-- Nothing is written down when the game hides the killer, for a creature, for
-- one's own side, for oneself or in an instance.
do
	local w, a = setup()
	a.players["Player-1-OWN"] = "Own Side"
	die(w, a, { { sourceGUID = a.secret } })
	die(w, a, { { sourceGUID = "Creature-0-1" } })
	die(w, a, { { sourceGUID = a.guid } })
	die(w, a, {})
	die(w, a, nil)
	a.players[TGUID] = a.secret
	die(w, a, { { sourceGUID = TGUID } })
	a.players[TGUID] = nil
	die(w, a, { { sourceGUID = TGUID } })
	a.players[TGUID], a.instance = TARGET, true
	die(w, a, { { sourceGUID = TGUID } })
	a.instance = false
	a.G.UnitFactionGroup = function() return "Alliance" end
	die(w, a, { { sourceGUID = TGUID } })
	eq(count(a), 0) eq(a.toasts, nil)
	a.check()
end

-- The word of PARTY_KILL counts before the recap, but only for our own death.
do
	local w, a = setup()
	a.fire("PARTY_KILL", TGUID, "Player-1-Somebody")
	die(w, a, {})
	eq(count(a), 0)
	a.fire("PARTY_KILL", a.secret, a.secret)
	a.fire("PARTY_KILL", TGUID, a.guid)
	die(w, a, {})
	eq(count(a), 1)
	a.check()
end

-- A pet kills for its owner, as long as the game still shows the pet.
do
	local w, a = setup()
	local PET = "Pet-0-SCORPID"
	local bite = { { sourceGUID = PET, sourceName = "Scorpid" } }
	die(w, a, bite)
	a.units.nameplate3 = { name = "Scorpid", guid = PET }
	die(w, a, bite)
	a.units.nameplate3.owner = a.secret
	die(w, a, bite)
	a.units.nameplate3.owner = a.guid
	die(w, a, bite)
	a.hideTokens = true
	die(w, a, bite)
	eq(count(a), 0)
	a.hideTokens, a.units.nameplate3.owner = nil, TGUID
	die(w, a, bite)
	eq(count(a), 1) eq(a.ns.Grudges:Of(TARGET).times, 1)
	a.fire("PARTY_KILL", PET, a.guid)
	die(w, a, {})
	eq(a.ns.Grudges:Of(TARGET).times, 2)
	-- The player's own pet takes revenge, somebody else's does not.
	a.fire("PARTY_KILL", PET, TGUID)
	eq(a.ns.Grudges:Of(TARGET).evened or 0, 0)
	a.units.pet = { name = "Cat", guid = "Pet-0-CAT", owner = a.guid }
	a.fire("PARTY_KILL", "Pet-0-CAT", TGUID)
	eq(a.ns.Grudges:Of(TARGET).evened, 1)
	a.check()
end

-- A stranger's bounty on the killer shows the look the player knows. That look
-- is never handed on: it would tell others who killed them.
do
	local w, a, b = setup({ "Mira Stormhold", "Hunt Er" })
	die(w, a, { { sourceGUID = TGUID } })
	assert(b.ns.Contracts:Post(TARGET, GOLD, 24, 0))
	w:advance(5)
	eq(a.ns.Faces:Of(TARGET), nil) eq(a.ns.Faces:Show(TARGET).class, 4)
	w:advance(400)
	eq(b.ns.Faces:Show(TARGET), nil, "the look went out")
	a.ns.UI:Open() a.check()
	b.ns.UI:Open() b.check()
end

-- The place is that of the death, not of the graveyard. An old recap does not
-- count again, and the level is taken when the game tells it.
do
	local w, a = setup()
	a.level = 42
	a.recap = { { sourceGUID = TGUID, timestamp = 100 } }
	a.fire("PLAYER_DEAD")
	a.map = 1415
	w:advance(2)
	local grudge = a.ns.Grudges:Of(TARGET)
	eq(grudge.map, 1436) eq(grudge.look.level, 42)
	die(w, a, a.recap)
	eq(grudge.times, 1, "the same recap twice")
	die(w, a, { { sourceGUID = TGUID, timestamp = 200 } })
	eq(a.ns.Grudges:Of(TARGET).times, 2)
	die(w, a, { { sourceGUID = TGUID, timestamp = a.secret } })
	eq(a.ns.Grudges:Of(TARGET).times, 3)
	a.level = a.secret
	die(w, a, { { sourceGUID = TGUID, timestamp = 300 } })
	eq(a.ns.Grudges:Of(TARGET).times, 4) eq(a.ns.Grudges:Of(TARGET).look.level, 0)
	a.check()
end

-- Posting alone earns no medal, however often.
do
	local w, a = setup()
	for i = 1, 12 do
		assert(a.ns.Contracts:Post("Foe Number" .. string.char(64 + i), GOLD, 24, 0))
		for id in pairs(a.ns.Ledger.contracts) do a.ns.Contracts:Cancel(id) end
		w:advance(5)
	end
	eq(a.ns.Reputation:Of(a.name).posted, 12)
	a.ns.UI:Open() a.ns.UI:ShowPage(5) a.check()
	local rows = a.ns.UI.pages[5].box.drawnRows
	eq(#rows, 1) eq(rows[1].medal:IsShown(), false)
end

-- Never sent, and never more than fifty.
do
	local w, a, b = setup({ "Mira Stormhold", "Hunt Er" })
	local before = a.ns.Net.stats.sent
	for i = 1, 60 do
		a.ns.Grudges:Add("Foe " .. string.char(64 + i % 26 + 1) .. i, nil, 1436, 0.5, 0.5)
		w.now = w.now + 1
	end
	eq(count(a), 50) eq(a.ns.Grudges:Of("Foe B1"), nil)
	w:advance(5)
	eq(count(b), 0)
	assert(a.ns.Net.stats.sent - before < 5, "a grudge went out")
end

-- The toast leads to the form; the page lists, opens and forgets.
do
	local w, a = setup()
	a.alertsOff = true
	die(w, a, { { sourceGUID = TGUID } })
	local toast
	for _, f in ipairs(a.frames) do if f.template == "DeadmarkToastTemplate" and f:IsShown() then toast = f end end
	assert(toast, "a toast of our own while the game's are off")
	toast:Click() a.check()
	eq(a.ns.UI.Detail.form ~= nil, true)
	a.ns.UI:ShowPage(3)
	local rows = a.ns.UI.pages[3].box.drawnRows
	eq(#rows, 1)
	rows[1]:Click() a.check()
	eq(a.ns.UI.Detail.grudge, TARGET)
	a.ns.Grudges:Forget(TARGET)
	w:advance(3) a.ns.UI:Refresh() a.check()
	eq(#a.ns.UI.pages[3].box.drawnRows, 0)
	a.ns.settings:Set("grudges", false)
	local before = a.toasts
	die(w, a, { { sourceGUID = TGUID } })
	eq(count(a), 1) eq(a.toasts, before)
end

-- A mark for the wanted only; it goes when the bounty or the plate goes.
do
	local w, a = setup({ "Mira Stormhold" })
	a.units.nameplate1 = { name = TARGET, guid = TGUID, faction = "Alliance", player = true }
	a.units.nameplate2 = { name = "Some Body", guid = "Player-9-X", faction = "Alliance", player = true }
	a.units.nameplate3 = { name = a.secret, guid = a.secret, faction = a.secret, player = a.secret }
	local function marked(i)
		local plate = a.plates["nameplate" .. i]
		for _, f in ipairs(a.frames) do if plate and f.parent == plate and f:IsShown() then return rawget(f, "text"):GetText() end end
		return false
	end
	for _, f in ipairs(a.frames) do f.SetParent = nil rawset(f, "SetParent", function(self, p) self.parent = p end) end
	local create = a.G.CreateFrame
	a.G.CreateFrame = function(...) local f = create(...) rawset(f, "SetParent", function(self, p) self.parent = p end) return f end
	for i = 1, 3 do a.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
	eq(marked(1), false)
	assert(a.ns.Contracts:Post(TARGET, 5 * GOLD, 24, 0))
	w:advance(2)
	assert(marked(1):find("5g")) eq(marked(2), false) eq(marked(3), false)
	a.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
	eq(marked(1), false)
	a.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	assert(marked(1))
	-- An old enemy without a bounty has one too, at once.
	a.ns.Grudges:Add("Some Body", nil, 1436, 0.5, 0.5)
	eq(marked(2), "Killed you: 1")
	a.ns.Grudges:Forget("Some Body")
	eq(marked(2), false, "gone at once")
	a.ns.Grudges:Add("Some Body", nil, 1436, 0.5, 0.5)
	a.ns.settings:Set("plates", false)
	eq(marked(1), false) eq(marked(2), false)
	a.ns.settings:Set("plates", true)
	assert(marked(1))
	-- It runs out while nothing else happens.
	w:advance(24 * 3600 + 60)
	eq(marked(1), false, "the mark outlived the bounty")
	a.check()
end

-- Where the mark stands: over the game's own plates, beside those of oUF and
-- others, and wherever the player puts it.
do
	local w, a = setup()
	local function where(i)
		local plate = a.plates["nameplate" .. i]
		for _, f in ipairs(a.frames) do
			local p = f:IsShown() and f.points and f.points[1]
			if p and p[2] == plate and rawget(f, "text") then
				eq(#f.points, 1, "one anchor")
				eq(#f.text.points, 1, "one anchor of the text")
				return p[1] .. " " .. p[3] .. " " .. (p[4] == 0 and "" or "x") .. " " .. p[5], p[4], f
			end
		end
	end
	for i = 1, 4 do a.units["nameplate" .. i] = { name = "Foe " .. i, guid = "Player-9-" .. i, faction = "Alliance", player = true } a.ns.Grudges:Add("Foe " .. i, nil, 1436, 0.5, 0.5) end
	for i = 1, 4 do a.G.C_NamePlate.GetNamePlateForUnit("nameplate" .. i) end
	a.plates.nameplate2.unitFrame = {}
	a.plates.nameplate3.TPFrame = {}
	for i = 1, 4 do a.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
	-- oUF hears of the fourth after this addon and makes its frame then.
	eq((where(4)), "BOTTOM TOP x 12")
	a.plates.nameplate4.unitFrame = {}
	w:advance(1)
	eq((where(1)), "BOTTOM TOP x 12")
	for i = 2, 4 do
		local at, x = where(i)
		eq(at, "LEFT RIGHT x 0") eq(x, 34, "past what the other addon draws there")
	end
	local side, gap = a.options.Deadmark_plateSide, a.options.Deadmark_plateGap
	eq(side.slider.low, 1) eq(side.slider.high, 5) eq(side.slider.format(3), "Right")
	gap.set(30)
	eq((where(1)), "BOTTOM TOP x 30", "moved at once")
	for n, at in ipairs({ "", "BOTTOM TOP x 30", "LEFT RIGHT x 0", "TOP BOTTOM x -30", "RIGHT LEFT x 0" }) do
		if n > 1 then
			side.set(n)
			for i = 1, 4 do eq((where(i)), at) end
		end
	end
	-- Beside the bar, where an oUF plate has one.
	local bar = a.G.CreateFrame("StatusBar", nil, a.plates.nameplate4)
	rawset(bar, "IsObjectType", function() return true end)
	a.plates.nameplate4.unitFrame = { Health = bar }
	gap.set(20)
	for _, f in ipairs(a.frames) do
		if f.parent == a.plates.nameplate4 and rawget(f, "text") and f:IsShown() then eq(f.points[1][2], bar) end
	end
	a.plates.nameplate4.unitFrame = {}
	gap.set(30)
	eq(side.on(), true)
	local _, x, mark = where(1)
	eq(x, -30) eq(mark.text.points[1][1], "RIGHT", "the text on the outer side")
	-- A number no version knows is as good as none.
	a.ns.settings:Set("plateSide", 99)
	eq((where(1)), "BOTTOM TOP x 30") eq((where(2)), "LEFT RIGHT x 0")
	-- The name comes after the plate.
	a.units.nameplate1.name = "Unknown"
	a.G.UNKNOWNOBJECT = "Unknown"
	a.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
	a.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	eq(where(1), nil)
	a.units.nameplate1.name = "Foe 1"
	a.fire("UNIT_NAME_UPDATE", a.secret)
	a.fire("UNIT_NAME_UPDATE", "party1")
	eq(where(1), nil)
	a.fire("UNIT_NAME_UPDATE", "nameplate1")
	assert(where(1))
	-- Gone before the second look.
	a.fire("NAME_PLATE_UNIT_REMOVED", "nameplate2")
	a.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
	a.fire("NAME_PLATE_UNIT_REMOVED", "nameplate2")
	w:advance(1)
	eq(where(2), nil)
	a.check()
end

-- Pins: on the map of the sighting, on the map above it, not on a stranger's.
do
	local w, a = setup()
	assert(a.ns.Contracts:Post(TARGET, 5 * GOLD, 24, 0))
	a.units.target = { name = TARGET, guid = TGUID, faction = "Alliance", player = true }
	a.fire("PLAYER_TARGET_CHANGED")
	w:advance(1)
	eq(a.toasts, 1, "wanted player near")
	local map = a.G.WorldMapFrame
	local function pin()
		for _, f in ipairs(a.frames) do if rawget(f, "art") and f.parent == map.canvas and f:IsShown() then return f end end
	end
	eq(pin(), nil)
	a.mapShown = 1436
	map:Show() a.check()
	assert(pin(), "a pin on the map")
	-- 0.526 of 1000 at half size.
	eq(math.floor(pin().points[1][4] + 0.5), 1052) eq(math.floor(pin().points[1][5] + 0.5), -104)
	pin():Click() a.check()
	eq(a.ns.UI.Detail.id, next(a.ns.Ledger.contracts))
	a.mapShown = 1415 map:OnMapChanged()
	eq(math.floor(pin().points[1][4] + 0.5), math.floor(1000 * 2 * (0.2 + 0.526 * 0.2) + 0.5))
	a.mapShown = 7 map:OnMapChanged()
	eq(pin(), nil)
	a.mapShown = 1436 map:OnMapChanged()
	a.units.target = nil
	w:advance(960)
	eq(pin(), nil, "the pin outlived the sighting")
	a.units.target = { name = TARGET, guid = TGUID, faction = "Alliance", player = true }
	a.fire("PLAYER_TARGET_CHANGED")
	w:advance(1)
	assert(pin(), "seen again")
	a.ns.settings:Set("mapPins", false)
	eq(pin(), nil)
	a.check()
end

-- Revenge: only our own kill, only of somebody on the list, only outdoors.
do
	local w, a = setup()
	a.fire("PARTY_KILL", a.guid, TGUID)
	eq(count(a), 0, "a stranger gets no entry")
	die(w, a, { { sourceGUID = TGUID } })
	local before, grudge = a.toasts, a.ns.Grudges:Of(TARGET)
	a.fire("PARTY_KILL", "Player-1-Somebody", TGUID)
	a.fire("PARTY_KILL", a.secret, TGUID)
	a.fire("PARTY_KILL", a.guid, a.secret)
	a.fire("PARTY_KILL", a.guid, "Creature-0-1")
	a.instance = true
	a.fire("PARTY_KILL", a.guid, TGUID)
	a.instance = false
	eq(grudge.evened, nil) eq(a.toasts, before)
	a.fire("PARTY_KILL", a.guid, TGUID)
	eq(grudge.evened, 1) eq(a.toasts, before + 1) eq(grudge.times, 1)
	a.ns.UI:Open() a.ns.UI:ShowGrudge(TARGET)
	eq(a.ns.UI.page, 3)
	eq(a.ns.UI.pages[3].box.drawnRows[1].rightSmall:GetText(), "You killed them: 1")
	a.check()
	local saved = a.G.DeadmarkDB
	saved.boards.Horde.grudges[TARGET:lower()].evened = "x"
	local again = w:client("Mira Stormhold")
	again.load(saved)
	eq(count(again), 0, "a damaged entry")
end

-- A bounty goes into the chat box as one plain line that is never cut.
do
	local w, a = setup()
	local note = string.rep("x", 60)
	assert(a.ns.Contracts:Post(TARGET, 5 * GOLD + 250, 24, 0, note))
	local id = next(a.ns.Ledger.contracts)
	a.ns.UI:Open(id)
	local function share()
		for _, f in ipairs(a.frames) do if f:GetText() == "Share in chat" and f:IsShown() then f:Click() return a.chatBox end end
	end
	eq(share(), "WANTED: [Deadmark: Vex Nightfall #" .. id .. "]. Reward 5g 2s 50c, posted by Mira Stormhold.")
	a.units.target = { name = TARGET, guid = TGUID, faction = "Alliance", player = true, look = { 3, 4, 3, 58, "" } }
	a.fire("PLAYER_TARGET_CHANGED")
	w:advance(2)
	local text = share()
	assert(text:find("58 NightElf Hunter", 1, true) and text:find("Seen in Westfall 53, 9", 1, true), text)
	assert(#text <= 255 and not text:find("|", 1, true))
	eq(#a.prints, 1)
	local L = a.ns.Ledger
	local r = { t = "C", author = "Innocent Bob", rev = 1, ts = w.now, created = w.now, target = "Some Victim", reward = 50 * GOLD, expires = w.now + 7200, cond = 0, note = "", ghash = "", off = 0 }
	r.id = L.MakeId(r.author, r.created)
	assert(L:Accept(r, false, w.now, "Evil Relay"))
	assert(L:View(r.id).hearsay)
	a.ns.UI:Select(r.id)
	a.chatBox = nil
	eq(share(), nil, "nobody vouches for hearsay")
	a.ns.UI:Select(id)
	assert(share())
	a.ns.Contracts:Cancel(id)
	a.ns.UI:Refresh()
	a.chatBox = nil
	eq(share(), nil, "nothing to share about a cancelled one")
	a.check()
end
