-- Deadmark: Core/Compat.lua
-- Author: Josh "Kkthnx" Russell
--
-- The only file that knows how this client differs from others.
local _, ns = ...

local Compat = {}
ns.Compat = Compat

local function isSecret(v)
	return issecretvalue ~= nil and issecretvalue(v)
end
Compat.IsSecret = isSecret

function Compat.Now()
	return GetServerTime()
end

-- One spelling for each name: no spaces around it, single ones inside.
function Compat.CleanName(text)
	text = strtrim(text):gsub("%s+", " ")
	return text
end

-- A name the player typed, with capitals as the game writes them: Key leaves
-- accented letters alone, so a small one would match nobody. Everybody reads it, too.
function Compat.TypedName(text)
	text = (" " .. Compat.CleanName(text)):gsub(" \195([\160-\182\184-\190])", function(letter)
		return " \195" .. string.char(letter:byte() - 32)
	end):gsub(" %l", string.upper)
	return text:sub(2)
end

-- For comparing. Capitals of accented letters stay as they are; names from the
-- game always come in the same spelling, only typed ones could differ.
function Compat.Key(name)
	return name:lower()
end

-- Full name of a unit ("First Surname" on Forever), or nil when it is unknown
-- or hidden.
function Compat.UnitName(unit)
	-- Not GetUnitName: it joins the two parts before we could look at them.
	local name, surname = UnitName(unit)
	if isSecret(name) or isSecret(surname) or name == nil or name == "" or name == UNKNOWNOBJECT then
		return nil
	end
	if surname and surname ~= "" then
		return name .. " " .. surname
	end
	return name
end

-- Class and race travel as numbers; these turn them into names and file words.
function Compat.ClassInfo(id)
	return id ~= nil and id > 0 and C_CreatureInfo.GetClassInfo(id) or nil
end

function Compat.RaceInfo(id)
	return id ~= nil and id > 0 and C_CreatureInfo.GetRaceInfo(id) or nil
end

-- { name, class, race, sex, level, guild } of a player, or nil when the game
-- hides any of it. Level 0: too high above us to tell.
function Compat.UnitLook(unit)
	local name = Compat.UnitName(unit)
	if not name then
		return nil
	end
	local _, _, class = UnitClass(unit)
	local _, _, race = UnitRace(unit)
	local sex, level, guild = UnitSex(unit), UnitLevel(unit), GetGuildInfo(unit)
	if isSecret(class) or isSecret(race) or isSecret(sex) or isSecret(level) or isSecret(guild) then
		return nil
	end
	if not (class and race and sex and level) then
		return nil
	end
	return { name = name, class = class, race = race, sex = sex, level = math.max(0, level), guild = guild or "" }
end

-- For events that come for every kind of unit.
function Compat.IsPlate(unit)
	return not isSecret(unit) and type(unit) == "string" and unit:find("^nameplate%d+$") ~= nil
end

function Compat.UnitGUID(unit)
	local guid = UnitGUID(unit)
	if isSecret(guid) or guid == nil then
		return nil
	end
	return guid
end

function Compat.IsPlayerGUID(guid)
	return not isSecret(guid) and type(guid) == "string" and guid:sub(1, 7) == "Player-"
end

-- The player behind a GUID: that player, or the owner of a pet that is still on
-- screen. Nil for everything else, and when the game hides it.
function Compat.PlayerBehind(guid)
	if isSecret(guid) or type(guid) ~= "string" then
		return nil
	end
	if not Compat.IsPlayerGUID(guid) then
		local unit = UnitTokenFromGUID(guid)
		if isSecret(unit) or unit == nil then
			return nil
		end
		guid = UnitOwnerGUID(unit)
		if not Compat.IsPlayerGUID(guid) then
			return nil
		end
	end
	return guid
end

function Compat.IsEnemyPlayer(unit)
	local player = UnitIsPlayer(unit)
	if isSecret(player) or not player then
		return false
	end
	local mine, theirs = UnitFactionGroup("player"), UnitFactionGroup(unit)
	if isSecret(theirs) or theirs == nil then
		return false
	end
	return mine ~= theirs
end

-- The full name from what GetPlayerInfoByGUID tells. When that is the first name only,
-- a unit on screen knows the rest, and then the second value may be the surname.
function Compat.FullName(guid, name, extra)
	if name:find(" ", 1, true) then
		return name
	end
	local unit = UnitTokenFromGUID(guid)
	if not isSecret(unit) and unit and Compat.UnitGUID(unit) == guid then
		local full = Compat.UnitName(unit)
		if full and full:find(" ", 1, true) and Compat.Key(full:match("^%S+")) == Compat.Key(name) then
			return full
		end
	end
	return extra and extra ~= "" and name .. " " .. extra or name
end

-- Name and look of the player behind a GUID, or nil when the game hides or does
-- not know them. It never tells the guild, and the level only sometimes.
function Compat.GuidPlayer(guid)
	if isSecret(guid) or guid == nil then
		return nil
	end
	local _, classFile, _, raceFile, sex, name, extra, level = GetPlayerInfoByGUID(guid)
	if isSecret(classFile) or isSecret(raceFile) or isSecret(sex) or isSecret(name) or isSecret(extra) or name == nil or name == "" then
		return nil
	end
	name = Compat.FullName(guid, name, extra)
	if isSecret(level) or type(level) ~= "number" or level < 0 then
		level = 0
	end
	local look = { sex = sex == 3 and 3 or 2, level = level, guild = "" }
	for id = 1, 20 do
		local info = Compat.ClassInfo(id)
		if info and info.classFile == classFile then
			look.class = id
		end
	end
	for id = 1, 100 do
		local info = Compat.RaceInfo(id)
		if info and info.clientFileString == raceFile then
			look.race = id
			break
		end
	end
	return name, look.class and look.race and look or nil
end

function Compat.IsEnemyRace(race)
	local info = C_CreatureInfo.GetFactionInfo(race)
	return info ~= nil and info.groupTag ~= UnitFactionGroup("player")
end

function Compat.InOpenWorld()
	return not IsInInstance()
end

-- mapID, x, y of the player, or nil where the game gives no position.
function Compat.Position()
	local map = C_Map.GetBestMapForUnit("player")
	local pos = map and C_Map.GetPlayerMapPosition(map, "player")
	if not pos then
		return nil
	end
	local x, y = pos:GetXY()
	return map, x, y
end

function Compat.MapName(map)
	local info = map and map > 0 and C_Map.GetMapInfo(map)
	return info and info.name
end

-- Enough to recognise a player on sight. The GUID itself never leaves this computer:
-- it holds the server the player is on, which the game hides on purpose.
function Compat.GuidHash(guid)
	return ns.Codec.ToBase36(ns.Codec.Checksum(guid))
end
