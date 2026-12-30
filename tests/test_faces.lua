-- Deadmark: tests/test_faces.lua
-- Author: Josh "Kkthnx" Russell
--
-- What players look like: seen, told, and lied about.
local h = require("harness")
local eq, GOLD = h.equal, 10000
local TARGET, TGUID = "Vex Nightfall", "Player-9-VEX"
local ELF = { 3, 4, 3, 58, "Moonwatch" } -- hunter, night elf, female

local function setup(names)
	local w, out = h.world(), {}
	for i, name in ipairs(names or { "Mira Stormhold", "Hunt Er", "Li Ar" }) do
		out[i] = w:client(name)
		out[i].load(nil)
	end
	w:advance(60)
	return w, unpack(out)
end
local function see(x, look, token)
	x.units[token or "target"] = { name = TARGET, guid = TGUID, faction = "Alliance", player = true, look = look }
	x.fire("PLAYER_TARGET_CHANGED")
end
local function tell(w, from, fields)
	w:deliver(from, "Deadmark", "1F;0;" .. fields, "CHANNEL")
	w:advance(1)
end
local function pack(x, over)
	local face = { name = TARGET, class = 3, race = 4, sex = 3, level = 58, guild = "", at = x.ns.Compat.Now() }
	for k, v in pairs(over or {}) do face[k] = v end
	return x.ns.Faces.Pack(face)
end

-- The poster has met the target: everybody learns how they look, and somebody
-- who comes later too. Hunters show their own face.
do
	local w, a, b = setup()
	see(a, ELF)
	a.units.target = nil
	eq(a.ns.Faces:Of(TARGET), nil, "nobody wants them yet")
	eq(a.ns.Faces:Recent()[1].name, TARGET)
	assert(a.ns.Contracts:Post(TARGET, GOLD, 48, 0))
	w:advance(5)
	local face = b.ns.Faces:Of(TARGET)
	eq(face.class, 3) eq(face.race, 4) eq(face.sex, 3) eq(face.level, 58) eq(face.guild, "Moonwatch")
	eq(face.by, a.name)
	b.units.player.look = { 1, 2, 2, 60, "" }
	b.ns.Faces:Myself()
	b.ns.Contracts:Claim((next(b.ns.Ledger.contracts)))
	w:advance(5)
	eq(a.ns.Faces:Of("Hunt Er").class, 1)
	local late = w:client("La Te")
	late.load(nil)
	w:advance(300)
	eq(late.ns.Faces:Of(TARGET).race, 4)
	eq(late.ns.Faces:Of("Hunt Er").race, 2)
	for _, x in ipairs({ a, b, late }) do x.check() end
	-- And it survives a reload.
	local again = w:client("Mira Stormhold")
	again.load(a.G.DeadmarkDB)
	eq(again.ns.Faces:Of(TARGET).level, 58)
end

-- What we saw ourselves stands. Others can only add what time changes.
do
	local w, a, b, evil = setup()
	see(b, ELF)
	a.ns.Contracts:Post(TARGET, GOLD, 48, 0)
	w:advance(40)
	see(b, ELF)
	w:advance(5)
	tell(w, evil, pack(evil, { class = 8, level = 60 }))
	eq(b.ns.Faces:Of(TARGET).class, 3, "a lie about the class")
	tell(w, evil, pack(evil, { level = 12 }))
	eq(b.ns.Faces:Of(TARGET).level, 58, "nobody loses levels")
	tell(w, evil, pack(evil, { level = 60 }))
	eq(b.ns.Faces:Of(TARGET).level, 60)
	-- A face told by others gives way to our own eyes.
	tell(w, evil, pack(evil, { class = 8, level = 60 }))
	eq(a.ns.Faces:Of(TARGET).class, 8)
	see(a, ELF)
	eq(a.ns.Faces:Of(TARGET).class, 3)
	-- Far above us the game says -1; the level we knew stays.
	w:advance(40)
	see(a, { 3, 4, 3, -1, "Moonwatch" })
	eq(a.ns.Faces:Of(TARGET).level, 58)
	a.check() b.check()
end

-- Rubbish, names nobody asked about, and a flood.
do
	local w, a, _, evil = setup()
	a.ns.Contracts:Post(TARGET, GOLD, 48, 0)
	w:advance(5)
	local now = math.floor(w.now)
	for _, bad in ipairs({
		pack(evil, { class = 99 }), pack(evil, { race = 0 }), pack(evil, { sex = 1 }), pack(evil, { level = 101 }),
		pack(evil, { guild = ("x"):rep(49) }), pack(evil, { guild = "|cffff0000Red" }), pack(evil, { guild = "a\nb" }),
		pack(evil, { at = now + 900 }), "", "a", ";;;;;;", pack(evil) .. ";1", "x;y;z;1;2;3;4",
	}) do
		tell(w, evil, bad)
	end
	eq(a.ns.Faces:Of(TARGET), nil)
	for i = 1, 60 do
		tell(w, evil, pack(evil, { name = "No Body" .. string.char(96 + i % 26 + 1) }))
	end
	local n = 0
	for _ in pairs(a.G.DeadmarkDB.boards.Horde.faces) do n = n + 1 end
	assert(n <= 2, "only names on the board are kept")
	a.check()
end

-- A board that has the bounty but not the face asks, and gets one answer.
do
	local w, a, b, c = setup()
	a.ns.Contracts:Post(TARGET, GOLD, 48, 0)
	w:advance(5)
	for _, x in ipairs({ a, b }) do
		x.ns.settings:Set("shareSightings", false)
		see(x, ELF)
	end
	w:advance(400)
	eq(c.ns.Faces:Of(TARGET), nil, "who does not share does not answer")
	a.ns.settings:Set("shareSightings", true)
	b.ns.settings:Set("shareSightings", true)
	eq(c.ns.Faces:Of(TARGET), nil)
	local answers = 0
	local ear = c.G.CreateFrame("Frame")
	ear:RegisterEvent("CHAT_MSG_ADDON")
	ear:SetScript("OnEvent", function(_, _, _, text)
		if text:sub(1, 2) == "1F" and text:find("Vex", 1, true) then answers = answers + 1 end
	end)
	w:advance(2200)
	eq(c.ns.Faces:Of(TARGET).class, 3)
	assert(answers <= 2, "all answered at once: " .. answers)
	for _, x in ipairs({ a, b, c }) do x.check() end
end

-- The face got lost in the catch-up and in the first answer: the second question
-- brings it. Only one player knows it, or another answer would hide the loss.
do
	local w, a = setup({ "Mira Stormhold" })
	a.ns.Contracts:Post(TARGET, GOLD, 48, 0)
	w:advance(5)
	a.ns.settings:Set("shareSightings", false)
	see(a, ELF)
	a.ns.settings:Set("shareSightings", true)
	local deliver, lost = w.deliver, 0
	w.deliver = function(self, from, prefix, text, ...)
		if text:find("^1F;%d;" .. TARGET) and lost < 2 then lost = lost + 1 return end
		return deliver(self, from, prefix, text, ...)
	end
	local again = w:client("La Te")
	again.load(nil)
	w:advance(600)
	eq(lost, 2)
	assert(again.ns.Faces:Of(TARGET))
end

-- Our own face stays, however long nobody wants anything from us.
do
	local w, a = setup()
	a.units.player.look = { 1, 2, 2, 60, "" }
	a.ns.Faces:Myself()
	w:advance(2000)
	assert(a.ns.Faces:Of(a.name))
end

-- Hidden values lead to nothing, and looking again and again sends nothing.
do
	local w, a, b = setup()
	a.ns.Contracts:Post(TARGET, GOLD, 48, 0)
	w:advance(5)
	b.units.target = { name = TARGET, guid = TGUID, faction = "Alliance", player = true, hidden = true }
	b.fire("PLAYER_TARGET_CHANGED")
	eq(b.ns.Faces:Of(TARGET), nil)
	w:advance(700)
	see(b, ELF)
	w:advance(5)
	eq(a.ns.Faces:Of(TARGET).class, 3)
	local sent = w.sent
	for _ = 1, 30 do see(b, ELF) end
	w:advance(3)
	eq(w.sent, sent)
	b.instance = true
	w:advance(60)
	see(b, { 8, 4, 3, 60 })
	eq(b.ns.Faces:Of(TARGET).class, 3, "never inside an instance")
	eq(b.ns.Faces:UnitOf(TARGET), "target")
	eq(b.ns.Faces:UnitOf("Some Body"), nil)
	a.check() b.check()
end

-- A bounty on somebody who killed us shows everybody the look we remember,
-- also when it was posted before we knew it.
for _, before in ipairs({ true, false }) do
	local w, a, b = setup()
	local look = { class = 5, race = 8, sex = 3, level = 51, guild = "" }
	if before then a.ns.Grudges:Add(TARGET, look, 1434, 0.3, 0.4) end
	assert(a.ns.Contracts:Post(TARGET, GOLD, 48, 0))
	w:advance(5)
	if not before then
		a.ns.Grudges:Add(TARGET, look, 1434, 0.3, 0.4)
		a.online = false
		w:client(a.name).load(a.G.DeadmarkDB)
	end
	w:advance(400)
	eq(b.ns.Faces:Of(TARGET) and b.ns.Faces:Of(TARGET).class, 5)
end

-- Who does not share what they saw does not send it to newcomers either.
do
	local w, a, b = setup({ "Mira Stormhold", "Hunt Er" })
	a.ns.Contracts:Post(TARGET, GOLD, 48, 0)
	w:advance(5)
	b.ns.settings:Set("shareSightings", false)
	see(b, ELF)
	a.online = false
	local late = w:client("La Te")
	late.load(nil)
	w:advance(600)
	assert(next(late.ns.Ledger.contracts), "the bounty itself came")
	eq(late.ns.Faces:Of(TARGET), nil)
end

-- Nor to everybody by posting a bounty.
do
	local w, a, b = setup({ "Mira Stormhold", "Hunt Er" })
	a.ns.settings:Set("shareSightings", false)
	see(a, ELF)
	a.ns.Contracts:Post(TARGET, GOLD, 48, 0)
	w:advance(60)
	assert(next(b.ns.Ledger.contracts))
	eq(b.ns.Faces:Of(TARGET), nil)
end
