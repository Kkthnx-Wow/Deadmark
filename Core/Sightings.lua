-- Deadmark: Core/Sightings.lua
-- Author: Josh "Kkthnx" Russell
--
-- Where wanted players were last seen. Only players with an open bounty, only
-- in the open world, and forgotten after a quarter of an hour.
local _, ns = ...
local Codec, Ledger, Compat, Bus = ns.Codec, ns.Ledger, ns.Compat, ns.Bus

local next, math_abs, math_min = next, math.abs, math.min
local math_random, math_floor, table_concat = math.random, math.floor, table.concat

local Sightings = {}
ns.Sightings = Sightings

local LIFETIME, PAUSE, MAX_WAIT = 900, 60, 3
local NEAR = 0.05 -- of the map's width
local seen, looked, transferredAt = {}, {}, nil
local told = {} -- what others said last, name = { map, x, y, at }

function Sightings:Of(name)
	local s = seen[Compat.Key(name)]
	if s and Compat.Now() - s.at < LIFETIME then
		return s
	end
end

local function store(name, map, x, y, at, by, relayed)
	local key = Compat.Key(name)
	local old = seen[key]
	-- A server timestamp represents a whole second. Our own sighting
	-- wins ties, then a report from the observer, then a relay.
	local better = old and (by == ns.me and old.by ~= ns.me or old.relayed and not relayed)
	if old and (old.at > at or old.at == at and not better or old.by == ns.me and by ~= ns.me and at - old.at < PAUSE) then
		return false -- our own eyes count for a while
	end
	seen[key] = { name = name, map = map, x = x, y = y, at = at, by = by, relayed = relayed }
	Bus:Emit("SIGHTING", name, seen[key], old)
	Bus:EmitSoon("SEEN_CHANGED")
	return true
end

-- Only the same place counts: a false report must not keep the true one from
-- being sent.
local function saidBesideUs(key, map, x, y)
	local t = told[key]
	return t ~= nil and Compat.Now() - t.at < PAUSE and t.map == map and math_abs(t.x - x) < NEAR and math_abs(t.y - y) < NEAR
end

function Sightings:Look(unit)
	if next(Ledger:Wanted().names) == nil or not Compat.InOpenWorld() or not Compat.IsEnemyPlayer(unit) then
		return
	end
	local name = Compat.UnitName(unit)
	local ids = name and Ledger:BountiesOn(name)
	if not ids then
		return
	end
	local now, key = Compat.Now(), Compat.Key(name)
	if looked[key] and now - looked[key] < PAUSE then
		return
	end
	local map, x, y = Compat.Position()
	if not map then
		return
	end
	looked[key] = now
	store(name, map, x, y, now, ns.me)
	-- In a fight many see the same player at once. Each waits a random moment,
	-- and the first keeps the others quiet.
	local sightings = seen
	Bus:After(math_random() * MAX_WAIT, function()
		if sightings ~= seen or not Ledger:BountiesOn(name) then
			return
		end
		if ns.settings:Get("shareSightings") and not saidBesideUs(key, map, x, y) then
			ns.Net:SendSighting(table_concat({
				Codec.Escape(name), Codec.ToBase36(map), Codec.ToBase36(math_floor(x * 1000 + 0.5)), Codec.ToBase36(math_floor(y * 1000 + 0.5)), Codec.ToBase36(now),
			}, ";"))
		end
	end)
end

-- parts: header, hop, name, map, x, y, time. Returns true when it was news.
function Sightings:Receive(sender, parts)
	if #parts ~= 7 then
		return false
	end
	local name = Codec.Unescape(parts[3])
	local map, x, y, at = Codec.FromBase36(parts[4]), Codec.FromBase36(parts[5]), Codec.FromBase36(parts[6]), Codec.FromBase36(parts[7])
	if not (map and x and y and at) or x > 1000 or y > 1000 or map > 100000 then
		return false
	end
	local now = Compat.Now()
	if at > now + 60 or at <= now - LIFETIME or transferredAt and at <= transferredAt or not Ledger:BountiesOn(name) then
		return false
	end
	told[Compat.Key(name)] = { map = map, x = x / 1000, y = y / 1000, at = math_min(at, now) }
	return store(name, map, x / 1000, y / 1000, math_min(at, now), sender, parts[2] ~= "0")
end

function Sightings:Start()
	Bus:OnEvent("SHARD_TRANSFER", function()
		-- Discard old map observations and their cooldowns, never the board.
		seen, looked, told, transferredAt = {}, {}, {}, Compat.Now()
		Bus:EmitSoon("SEEN_CHANGED")
	end)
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
end
