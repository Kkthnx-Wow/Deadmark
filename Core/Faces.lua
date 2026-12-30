-- Deadmark: Core/Faces.lua
-- Author: Josh "Kkthnx" Russell
--
-- What a player looks like: class, race, sex, level, guild. Learnt by looking at
-- them, or told by others. It is only shown; no rule asks for it, so a lie about
-- somebody's looks gains nothing and lasts until we see them ourselves.
local _, ns = ...
local Codec, Ledger, Compat, Bus = ns.Codec, ns.Ledger, ns.Compat, ns.Bus

local Faces = {}
ns.Faces = Faces

-- How much a description is worth: told by others, by the player themselves, or
-- seen with our own eyes.
local TOLD, SELF, SEEN = 1, 2, 3
local FUTURE, PAUSE, MAX_FACES, MAX_RECENT, MAX_LEVEL, GUILD_BYTES, ASK_AGAIN, ANSWER_PAUSE = 60, 600, 600, 30, 100, 48, 1800, 120

local NEAR = { "target", "mouseover", "player", "party1", "party2", "party3", "party4" }

local faces = {} -- saved: key = { name, class, race, sex, level, guild, at, rank, by }
local shared, looked, asked = {}, {}, {}
local recent = {} -- enemies met since login, the newest first

function Faces:Load(saved)
	for key, face in pairs(saved) do
		if type(face) ~= "table" or type(face.at) ~= "number" or face.at > Compat.Now() + 86400 then
			saved[key] = nil
		end
	end
	faces = saved
end

function Faces:Of(name)
	return faces[Compat.Key(name)]
end

-- Also somebody we only met on the way, for a bounty that is not posted yet.
function Faces:Find(name)
	local face = self:Of(name)
	if face then
		return face
	end
	for _, other in ipairs(recent) do
		if Ledger.Same(other.name, name) then
			return other
		end
	end
end

-- For the player's own eyes only: also the look of somebody who killed them.
function Faces:Show(name)
	local face = self:Find(name)
	if face then
		return face
	end
	local grudge = ns.Grudges:Of(name)
	return grudge and grudge.look
end

-- Names on the board: those who are wanted and those who have a part in it.
local known, knownVersion
local function onBoard(name)
	if knownVersion ~= Ledger.version then
		known, knownVersion = {}, Ledger.version
		for _, entry in pairs(Ledger.contracts) do
			known[Compat.Key(entry.records.C.target)] = true
			for _, rec in pairs(entry.records) do
				known[Compat.Key(rec.author)] = true
			end
		end
	end
	return known[Compat.Key(name)] == true
end

-- Checks the kind of each value too: it can come from a damaged file.
local function number(n, max)
	return type(n) == "number" and n >= 0 and n <= max and n == math.floor(n)
end

local function valid(face)
	return number(face.class, 255) and number(face.race, 255) and number(face.level, MAX_LEVEL) and type(face.guild) == "string" and Compat.ClassInfo(face.class) ~= nil and Compat.RaceInfo(face.race) ~= nil and (face.sex == 2 or face.sex == 3)
		and #face.guild <= GUILD_BYTES and not face.guild:find("[%c|]")
end

local function samePerson(a, b)
	return a.class == b.class and a.race == b.race and a.sex == b.sex
end

-- True when it told us something new.
local function store(face)
	local key = Compat.Key(face.name)
	local old = faces[key]
	if old then
		if face.at <= old.at and face.rank <= old.rank then
			return false
		elseif face.rank < old.rank then
			-- Others cannot change a face we know better, only what changes with time.
			if not samePerson(face, old) or face.at <= old.at or face.level < old.level then
				return false
			end
			face.rank, face.by = old.rank, old.by
		end
		-- The game hides the level of somebody far above us.
		if face.level == 0 and samePerson(face, old) then
			face.level = old.level
		end
	end
	faces[key] = face
	local news = not old or not samePerson(face, old) or face.level ~= old.level or face.guild ~= old.guild
	if news then
		Bus:EmitSoon("SEEN_CHANGED")
	end
	return news
end

-- Sharing

local NAMES = 10 -- in one question

function Faces.Pack(face)
	return table.concat({
		Codec.Escape(face.name), Codec.ToBase36(face.class), Codec.ToBase36(face.race), Codec.ToBase36(face.sex),
		Codec.ToBase36(face.level), Codec.Escape(face.guild), Codec.ToBase36(face.at),
	}, ";")
end

-- Tells everybody near, but not the same face again and again.
function Faces:Share(name, pause)
	local face = self:Of(name)
	local key, now = Compat.Key(name), Compat.Now()
	if not face or not Faces.MayShare(face) or shared[key] and now - shared[key] < (pause or PAUSE) then
		return
	end
	shared[key] = now
	ns.Net:SendFace(self.Pack(face))
end

-- Asks everybody near for the faces of wanted players that we do not have. A
-- message can get lost, so once more after three minutes, then rarely.
function Faces:AskMissing()
	local now, line, count = GetTime(), "", 0
	for key, ids in pairs(Ledger:Wanted().names) do
		local before = asked[key]
		if not faces[key] and not (before and now - before.at < (before.times == 1 and 170 or ASK_AGAIN)) then
			local view = Ledger:View(ids[1])
			local more = line .. ";" .. Codec.Escape(view.target)
			if #more > 240 or count == NAMES then
				break
			end
			count = count + 1
			asked[key], line = { at = now, times = before and before.times + 1 or 1 }, more
		end
	end
	if line ~= "" then
		ns.Net:AskFaces(line)
	end
end

-- Somebody else asks for names we miss too. The answer goes to everybody.
function Faces:Heard(names)
	for i = 1, math.min(#names, NAMES) do
		local key = Compat.Key(Codec.Unescape(names[i]))
		if not faces[key] and Ledger:Wanted().names[key] then
			asked[key] = { at = GetTime(), times = asked[key] and asked[key].times + 1 or 1 }
		end
	end
end

-- What we saw ourselves is ours to share or not.
function Faces.MayShare(face)
	return face.rank ~= SEEN or Ledger.Same(face.name, ns.me) or ns.settings:Get("shareSightings")
end

-- Somebody asks. All who know wait a little; the first answer silences the rest.
function Faces:Answer(names)
	for i = 1, math.min(#names, NAMES) do
		local name = Codec.Unescape(names[i])
		local face = self:Of(name)
		if face and self.MayShare(face) then
			Bus:After(1 + math.random() * 8, function()
				self:Share(name, ANSWER_PAUSE)
			end)
		end
	end
end

-- parts: header, hop, then the fields as in Pack. Returns true when it was news.
function Faces:Receive(sender, parts)
	if #parts ~= 9 then
		return false
	end
	local now = Compat.Now()
	local face = {
		name = Codec.Unescape(parts[3]),
		class = Codec.FromBase36(parts[4]),
		race = Codec.FromBase36(parts[5]),
		sex = Codec.FromBase36(parts[6]),
		level = Codec.FromBase36(parts[7]),
		guild = Codec.Unescape(parts[8]),
		at = Codec.FromBase36(parts[9]),
		by = sender,
	}
	if not (face.class and face.race and face.level and face.at) or face.at > now + FUTURE or not onBoard(face.name) or not valid(face) then
		return false
	end
	face.at = math.min(face.at, now)
	face.rank = Ledger.Same(face.name, sender) and SELF or TOLD
	local ours = self:Of(face.name)
	if ours and samePerson(face, ours) then
		-- Everybody near has just heard it, so we need not say it too.
		shared[Compat.Key(face.name)] = now
	end
	return store(face)
end

-- Looking

local function remember(face)
	for i, other in ipairs(recent) do
		if Ledger.Same(other.name, face.name) then
			table.remove(recent, i)
			break
		end
	end
	table.insert(recent, 1, face)
	recent[MAX_RECENT + 1] = nil
end

-- Enemies met since login, the newest first.
function Faces:Recent()
	return recent
end

local function read(unit)
	local face = Compat.UnitLook(unit)
	if not face then
		return nil
	end
	face.at, face.rank, face.by = Compat.Now(), SEEN, ns.me
	return valid(face) and face or nil
end

function Faces:Look(unit)
	if not Compat.InOpenWorld() or not Compat.IsEnemyPlayer(unit) then
		return
	end
	local name = Compat.UnitName(unit)
	if not name then
		return
	end
	local key, now = Compat.Key(name), GetTime()
	if looked[key] and now - looked[key] < 30 then
		return
	end
	looked[key] = now
	local face = read(unit)
	if not face then
		return
	end
	remember(face)
	if onBoard(name) then
		store(face)
		if ns.settings:Get("shareSightings") and Ledger:BountiesOn(name) then
			-- In a fight many see the same player at once; the first to speak
			-- keeps the others quiet.
			Bus:After(math.random() * 3, function()
				self:Share(name)
			end)
		end
	end
end

-- For a bounty of our own: the target may be somebody we met before anybody
-- wanted them, or who killed us some other day.
function Faces:Adopt(name)
	local face = self:Find(name)
	local grudge = not face and ns.Grudges:Of(name)
	if grudge and grudge.look then
		local look = grudge.look
		face = { name = grudge.name, class = look.class, race = look.race, sex = look.sex, level = look.level, guild = look.guild, at = grudge.at, rank = SEEN, by = ns.me }
	end
	if face and valid(face) then
		store(face)
	end
end

function Faces:Myself()
	local face = read("player")
	if face then
		store(face)
	end
end

-- The unit that shows this player right now, for a picture of the real one.
function Faces:UnitOf(name)
	for _, unit in ipairs(NEAR) do
		local other = Compat.UnitName(unit)
		if other and Ledger.Same(other, name) then
			return unit
		end
	end
end

-- Forgets players who left the board, the oldest first when there are too many.
local function trim()
	local list = {}
	for key, face in pairs(faces) do
		if type(face) ~= "table" or type(face.name) ~= "string" or type(face.at) ~= "number" or type(face.rank) ~= "number" or not valid(face)
			or not onBoard(face.name) and not Ledger.Same(face.name, ns.me) then
			faces[key] = nil
		else
			list[#list + 1] = key
		end
	end
	if #list > MAX_FACES then
		table.sort(list, function(a, b)
			return faces[a].at > faces[b].at
		end)
		for i = MAX_FACES + 1, #list do
			faces[list[i]] = nil
		end
	end
end

function Faces:Start()
	trim()
	self:Myself()
	for _, entry in pairs(Ledger.contracts) do
		local contract = entry.records.C
		if Ledger.Same(contract.author, ns.me) and not self:Of(contract.target) then
			self:Adopt(contract.target)
		end
	end
	local function watch(event, unit)
		Bus:OnEvent(event, function(token)
			self:Look(unit or token)
		end)
	end
	watch("UPDATE_MOUSEOVER_UNIT", "mouseover")
	watch("PLAYER_TARGET_CHANGED", "target")
	watch("NAME_PLATE_UNIT_ADDED")
	-- A nameplate can come before the name on it.
	Bus:OnEvent("UNIT_NAME_UPDATE", function(unit)
		if Compat.IsPlate(unit) then
			self:Look(unit)
		end
	end)
	Bus:OnEvent("PLAYER_GUILD_UPDATE", function(unit)
		if not Compat.IsSecret(unit) and unit == "player" then
			self:Myself()
		end
	end)
	Bus:OnEvent("PLAYER_LEVEL_UP", function()
		-- The new level is there a moment later.
		Bus:After(2, function()
			self:Myself()
		end)
	end)
	-- Our own records carry names; these are the faces to them.
	Bus:On("PUBLISH", function(rec)
		if rec.t == "C" then
			self:Adopt(rec.target)
			self:Share(rec.target)
		end
		self:Share(ns.me)
	end)
	Bus:After(50 + math.random() * 20, function()
		self:AskMissing()
	end)
	Bus:Every(180, function()
		self:AskMissing()
	end)
	Bus:Every(900, function()
		local now = GetTime()
		for key, at in pairs(looked) do
			if now - at > 60 then
				looked[key] = nil
			end
		end
		trim()
	end)
end
