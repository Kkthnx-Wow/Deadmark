-- Deadmark: Core/Grudges.lua
-- Author: Josh "Kkthnx" Russell
--
-- Who killed the player in the open world, so that a bounty is easy to post.
-- Kept on this computer. Only what they look like is shared, and only with a
-- bounty of one's own (Faces:Adopt).
local _, ns = ...
local Compat, Bus = ns.Compat, ns.Bus

local Grudges = {}
ns.Grudges = Grudges

local MAX, FRESH = 50, 5
local list = {} -- saved: key = { name, times, at, map, x, y, look, evened }
local blow -- { guid, at }: the last word of the game on who killed the player

local function goodNumber(n)
	return n == nil or type(n) == "number"
end

local function goodLook(look)
	return type(look) == "table" and type(look.class) == "number" and type(look.race) == "number" and type(look.sex) == "number"
		and type(look.level) == "number" and type(look.guild) == "string"
end

function Grudges:Load(saved)
	for key, grudge in pairs(saved) do
		if type(key) ~= "string" or type(grudge) ~= "table" or type(grudge.name) ~= "string" or type(grudge.times) ~= "number" or type(grudge.at) ~= "number"
			or not (goodNumber(grudge.evened) and goodNumber(grudge.map) and goodNumber(grudge.x) and goodNumber(grudge.y)) then
			saved[key] = nil
		elseif not goodLook(grudge.look) then
			grudge.look = nil
		end
	end
	list = saved
end

function Grudges:Of(name)
	return list[Compat.Key(name)]
end

function Grudges:Any()
	return next(list) ~= nil
end

-- The latest first.
function Grudges:All()
	local out = {}
	for _, grudge in pairs(list) do
		out[#out + 1] = grudge
	end
	table.sort(out, function(a, b)
		if a.at ~= b.at then
			return a.at > b.at
		end
		return a.name < b.name
	end)
	return out
end

function Grudges:Add(name, look, map, x, y)
	local key = Compat.Key(name)
	local grudge = list[key] or { times = 0 }
	list[key] = grudge
	grudge.name, grudge.at, grudge.times = name, Compat.Now(), grudge.times + 1
	grudge.map, grudge.x, grudge.y = map, x, y
	grudge.look = look or grudge.look
	local all = self:All()
	for i = MAX + 1, #all do
		list[Compat.Key(all[i].name)] = nil
	end
	Bus:Emit("GRUDGE", grudge)
	Bus:EmitSoon("SEEN_CHANGED")
end

-- The player got them back.
function Grudges:Even(name)
	local grudge = self:Of(name)
	if grudge then
		grudge.evened = (grudge.evened or 0) + 1
		Bus:Emit("REVENGE", grudge)
		Bus:EmitSoon("SEEN_CHANGED")
	end
end

function Grudges:Forget(name)
	list[Compat.Key(name)] = nil
	Bus:EmitSoon("SEEN_CHANGED")
	Bus:Emit("GRUDGE_GONE")
end

-- The other player behind a GUID, for a pet its owner.
local function otherBehind(guid)
	local player = Compat.PlayerBehind(guid)
	return player ~= Compat.UnitGUID("player") and player or nil
end

-- The death recap lists the last hits, the deadly one first. A creature can have
-- the last word, so the first player in it counts, by hand or by pet.
local lastRecap -- time of its deadly hit, to know an old recap again
local function recapTime(hits)
	local at = hits[1] and hits[1].timestamp
	return not Compat.IsSecret(at) and at or nil
end

local function fromRecap()
	-- A fall leaves no recap; the one of the death before must not count twice.
	if not C_DeathRecap.HasRecapEvents() then
		return
	end
	local hits = C_DeathRecap.GetRecapEvents() or {}
	local at = recapTime(hits)
	if at ~= nil then
		if at == lastRecap then
			return
		end
		lastRecap = at
	end
	for _, hit in ipairs(hits) do
		local player = otherBehind(hit.sourceGUID)
		if player then
			return player
		end
	end
end

function Grudges:OnDeath(map, x, y)
	-- Read in any case, so that the next death knows this recap as an old one.
	local recap = fromRecap()
	local guid = blow and GetTime() - blow.at < FRESH and blow.guid or recap
	blow = nil
	local name, look = Compat.GuidPlayer(guid)
	if not name or not look or not Compat.IsEnemyRace(look.race) then
		return
	end
	local seen = ns.Faces:Find(name)
	if seen then
		look = { class = seen.class, race = seen.race, sex = seen.sex, level = seen.level, guild = seen.guild }
	end
	self:Add(name, look, map, x, y)
end

function Grudges:Start()
	-- What is there at login is from a death we counted before the reload.
	lastRecap = C_DeathRecap.HasRecapEvents() and recapTime(C_DeathRecap.GetRecapEvents() or {}) or nil
	Bus:OnEvent("PARTY_KILL", function(attacker, target)
		if Compat.IsSecret(attacker) or Compat.IsSecret(target) then
			return
		end
		local me = Compat.UnitGUID("player")
		if target == me then
			local player = otherBehind(attacker)
			blow = player and { guid = player, at = GetTime() } or blow
		elseif attacker ~= nil and (attacker == Compat.UnitGUID("pet") or me and Compat.PlayerBehind(attacker) == me) and next(list) ~= nil and Compat.InOpenWorld() then
			local name = Compat.IsPlayerGUID(target) and Compat.GuidPlayer(target)
			if name then
				self:Even(name)
			end
		end
	end)
	Bus:OnEvent("PLAYER_DEAD", function()
		if not Compat.InOpenWorld() then
			return
		end
		-- The place now: a second later the player can stand at a graveyard. The
		-- recap is complete only then.
		local map, x, y = Compat.Position()
		Bus:After(1, function()
			self:OnDeath(map, x, y)
		end)
	end)
end
