-- Deadmark: Core/Proof.lua
-- Author: Josh "Kkthnx" Russell
--
-- Notices kills of wanted players. The combat log is closed to addons, but the
-- game still says who killed whom (PARTY_KILL) and who died (UNIT_DIED).
local _, ns = ...
local L, Ledger, Contracts, Compat, Bus = ns.L, ns.Ledger, ns.Contracts, ns.Compat, ns.Bus

local GetPlayerInfoByGUID, IsInGroup = GetPlayerInfoByGUID, IsInGroup
local ipairs, pairs, unpack = ipairs, pairs, unpack
local math_abs, math_random = math.abs, math.random

local Proof = {}
ns.Proof = Proof

local WINDOW = 30 -- seconds a death and a kill report may lie apart
local deaths = {} -- contract id = { at, killer }

local function nameOf(guid)
	local _, _, _, _, _, name, extra = GetPlayerInfoByGUID(guid)
	if Compat.IsSecret(name) or Compat.IsSecret(extra) or name == nil or name == "" then
		return nil
	end
	return Compat.FullName(guid, name, extra)
end

local function flags()
	return (IsInGroup() and 0 or Ledger.COND_SOLO) + (Compat.InOpenWorld() and Ledger.COND_WORLD or 0)
end

local function submit(ids)
	local at, have = Compat.Now(), flags()
	local map, x, y = Compat.Position()
	for _, id in ipairs({ unpack(ids) }) do
		local view = Ledger:View(id)
		local role = Contracts:Role(view)
		-- One kill of ours is enough, unless it does not count.
		if view.huntable and not role.payer and (not role.kill or role.kill.rejected or role.again) then
			if not Ledger.Meets(view.contract.cond, have) then
				Bus:Emit("NEWS", "misses", view)
			elseif Contracts:SubmitKill(id, Ledger.RECORDED, at, have, map, x, y) then
				local now = Ledger:View(id)
				local first = now.kill and Contracts.IsMe(now.hunter)
				local kind = first and "myKill" or view.claim and not role.holdsClaim and "taken" or now.hunter and "second"
				-- None when the poster turned down all kills of ours.
				if kind then
					Bus:Emit("NEWS", kind, now)
				end
			end
		end
	end
end

-- Another hunter reported a kill that we saw as well.
local function testify(rec)
	if Contracts.IsMe(rec.author) then
		return
	end
	local death = deaths[rec.id]
	if not death or math_abs(death.at - rec.at) > WINDOW then
		return
	end
	Bus:After(1 + math_random() * 4, function()
		-- PARTY_KILL and UNIT_DIED can arrive in either order. Read the
		-- best evidence now and never downgrade a witness to an onlooker.
		if deaths[rec.id] ~= death then
			return
		end
		local killer, how = death.killer, 1
		if killer then
			if Contracts.IsHalf(killer) or not killer:find(" ", 1, true) and rec.author:find(" ", 1, true) then
				if not Ledger.Same(killer, rec.author:match("^%S+")) then
					return
				end
			elseif Ledger.Same(killer, rec.author) then
				how = 2
			else
				return
			end
		end
		local prior = Ledger:Own("W", rec.id, rec.author)
		if prior and prior.at == rec.at and prior.how >= how then
			return
		end
		local now = Ledger:View(rec.id)
		for _, kill in ipairs(now and now.kills or {}) do
			if Ledger.Same(kill.rec.author, rec.author) and kill.rec.at == rec.at and kill.witnesses + kill.onlookers < 6 then
				Contracts:Witness(rec.id, rec.author, how, rec.at)
			end
		end
	end)
end

local function remember(ids, killer)
	for _, id in ipairs({ unpack(ids) }) do
		local death = deaths[id]
		if death and Compat.Now() - death.at < WINDOW then
			if not death.killer or killer and Contracts.IsHalf(death.killer) and not Contracts.IsHalf(killer) then
				death.killer = killer
			end
		else
			death = { at = Compat.Now(), killer = killer }
			deaths[id] = death
		end
		-- The hunter's report may have been faster than our own event.
		for _, kill in ipairs(Ledger:View(id).kills) do
			testify(kill.rec)
		end
	end
end

-- The open bounties on the player behind a GUID. Kills of players without one,
-- and of creatures, end here.
local function wantedBy(guid)
	if not Compat.IsPlayerGUID(guid) then
		return nil
	end
	local name = nameOf(guid)
	-- A first name matches no bounty, but the mark of the GUID on it still can.
	if name and not Contracts.IsHalf(name) then
		return Ledger:HuntsOn(name)
	end
	local ids = Ledger:HuntsOn(nil, guid)
	if not ids or not name then
		return ids
	end
	-- The poster wrote that mark, so what we know of the name has to fit.
	local fitting = {}
	for _, id in ipairs(ids) do
		if Ledger.Same(Ledger:View(id).target:match("^%S+"), name) then
			fitting[#fitting + 1] = id
		end
	end
	return fitting[1] and fitting or nil
end

function Proof:OnKill(attacker, target)
	local ids = wantedBy(target)
	if not ids or Compat.IsSecret(attacker) or attacker == nil then
		return
	end
	-- By hand, by pet, or by a totem or another helper still on screen.
	local player = Compat.PlayerBehind(attacker)
	if attacker == Compat.UnitGUID("pet") or player and player == Compat.UnitGUID("player") then
		submit(ids)
	else
		remember(ids, player and nameOf(player) or nil)
	end
end

function Proof:OnDeath(guid)
	local ids = wantedBy(guid)
	if ids then
		remember(ids)
	end
end

-- By hand, when the game said nothing: a damage over time effect, a fall.
function Proof:SubmitByHand(id)
	local map, x, y = Compat.Position()
	return Contracts:SubmitKill(id, Ledger.SAID, Compat.Now(), flags(), map, x, y)
end

function Proof:Start()
	Bus:OnEvent("PARTY_KILL", function(attacker, target)
		self:OnKill(attacker, target)
	end)
	Bus:OnEvent("UNIT_DIED", function(guid)
		self:OnDeath(guid)
	end)
	Bus:On("RECORD", function(rec)
		if rec.t == "K" then
			testify(rec)
		end
	end)
	Bus:Every(300, function()
		for key, death in pairs(deaths) do
			if Compat.Now() - death.at > 120 then
				deaths[key] = nil
			end
		end
	end)
end

function Proof.GradeText(grade)
	return grade == Ledger.WITNESSED and L["Witnessed"] or grade == Ledger.RECORDED and L["Recorded"] or L["Hunter's word"]
end
