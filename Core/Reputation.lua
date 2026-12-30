-- Deadmark: Core/Reputation.lua
-- Author: Josh "Kkthnx" Russell
--
-- Track records, worked out from the contracts on this player's own board.
-- Nobody can send a score: only contracts that anybody can check.
local _, ns = ...
local Ledger, Compat, Bus = ns.Ledger, ns.Compat, ns.Bus

local Reputation = {}
ns.Reputation = Reputation

Reputation.past = {} -- totals of contracts that left the board
local cache, cachedVersion, cachedUntil

local DAY = 86400

local function blank(name)
	return {
		name = name,
		posted = 0, dues = 0, paidDeals = 0, paidCopper = 0, late = 0, unconfirmed = 0, disputed = 0, payTime = 0,
		kills = 0, witnessed = 0, paidKills = 0, earned = 0, contested = 0, rejected = 0, rejectedSeen = 0,
	}
end

local function get(map, name)
	local key = Compat.Key(name)
	local rep = map[key]
	if not rep then
		rep = blank(name)
		map[key] = rep
	end
	return rep
end

-- Adds one contract to the totals of everybody in it.
local function count(map, view, details)
	-- Anybody can put a name on hearsay, so it says nothing about anybody.
	if view.hearsay then
		return
	end
	local poster = get(map, view.poster)
	poster.posted = poster.posted + 1
	for _, dispute in ipairs(view.disputes) do
		local about, aboutHunter, seen = get(map, dispute.about), false, false
		for _, kill in ipairs(view.kills) do
			if Ledger.Same(dispute.about, kill.rec.author) then
				aboutHunter, seen = true, kill.grade == Ledger.WITNESSED
			end
		end
		if aboutHunter then
			about.contested = about.contested + 1
			local doubter = get(map, dispute.author)
			doubter.rejected = doubter.rejected + 1
			doubter.rejectedSeen = doubter.rejectedSeen + (seen and 1 or 0)
		else
			about.disputed = about.disputed + 1
		end
	end
	if view.state == "cancelled" and view.kill and view.kill.grade == Ledger.WITNESSED and view.kill.rec.at - view.contract.ts <= 60 then
		-- Cancelled in the minute before a kill that others saw: maybe chance.
		poster.rejected, poster.rejectedSeen = poster.rejected + 1, poster.rejectedSeen + 1
	end
	if not view.kill or view.state == "cancelled" then
		return
	end
	local hunter = get(map, view.hunter)
	hunter.kills = hunter.kills + 1
	if view.kill.grade == Ledger.WITNESSED then
		hunter.witnessed = hunter.witnessed + 1
	end
	-- Who pledged waits for the poster, the first payer, to pick a hunter.
	for i, payer in ipairs(view.payers) do
		local rep = get(map, payer.name)
		rep.dues = rep.dues + 1
		if payer.confirmed then
			rep.paidDeals = rep.paidDeals + 1
			rep.paidCopper = rep.paidCopper + payer.owes
			rep.payTime = rep.payTime + math.max(0, payer.settledAt - view.kill.rec.at)
			hunter.paidKills = hunter.paidKills + 1
			hunter.earned = hunter.earned + payer.owes
		elseif view.overdue and not payer.settled and (i == 1 or not view.rivals) then
			-- One of the two is wrong; nobody can tell who.
			if payer.saysPaid then
				rep.unconfirmed = rep.unconfirmed + 1
			else
				rep.late = rep.late + 1
			end
		end
	end
	if details then
		local list = details[Compat.Key(view.hunter)] or {}
		details[Compat.Key(view.hunter)] = list
		list[#list + 1] = view
	end
end

-- Patterns of made-up deals. A hint for the reader, never a verdict.
local function flagTrades(kills, reps)
	for key, list in pairs(kills) do
		table.sort(list, function(a, b)
			return a.kill.rec.at < b.kill.rec.at
		end)
		local byTarget, byPoster = {}, {}
		for _, view in ipairs(list) do
			local target, poster = Compat.Key(view.target), Compat.Key(view.poster)
			local times = byTarget[target] or {}
			byTarget[target] = times
			times[#times + 1] = view.kill.rec.at
			local n = #times
			if n >= 3 and times[n] - times[n - 2] <= DAY then
				reps[key].sameTarget = true
			end
			byPoster[poster] = (byPoster[poster] or 0) + 1
		end
		for poster, n in pairs(byPoster) do
			if #list >= 4 and n / #list >= 0.8 then
				reps[key].samePartner = true
				if reps[poster] then
					reps[poster].samePartner = true
				end
			end
		end
	end
end

function Reputation:Load(saved)
	for key, rep in pairs(saved) do
		local good = type(key) == "string" and type(rep) == "table" and type(rep.name) == "string"
		for field in pairs(good and blank("") or {}) do
			good = good and (field == "name" or type(rep[field]) == "number")
		end
		if not good then
			saved[key] = nil
		end
	end
	self.past = saved
end

function Reputation:All()
	local now = Compat.Now()
	if cache and cachedVersion == Ledger.version and now < cachedUntil then
		return cache
	end
	local reps, kills = {}, {}
	for key, past in pairs(self.past) do
		local rep = blank(past.name)
		for field, value in pairs(past) do
			rep[field] = value
		end
		reps[key] = rep
	end
	for _, view in ipairs(Ledger:Views(now)) do
		count(reps, view, kills)
	end
	flagTrades(kills, reps)
	cache, cachedVersion, cachedUntil = reps, Ledger.version, now + 60
	return reps
end

function Reputation:Of(name)
	return self:All()[Compat.Key(name)] or blank(name)
end

-- Share of kills a payer paid for, or nil when there was none to pay yet.
function Reputation.PayRate(rep)
	local judged = rep.paidDeals + rep.late
	if judged == 0 then
		return nil
	end
	return rep.paidDeals / judged
end

Bus:On("FORGET", function(view)
	count(Reputation.past, view)
end)

-- When the list gets long, names that never had a kill or a payment go first,
-- then those with the fewest.
function Reputation:Trim(limit)
	local n = 0
	for _ in pairs(self.past) do
		n = n + 1
	end
	for key, rep in pairs(self.past) do
		if n > limit and rep.kills == 0 and rep.dues == 0 then
			self.past[key] = nil
			n = n - 1
		end
	end
	if n <= limit then
		return
	end
	local keys, weight = {}, {}
	for key, rep in pairs(self.past) do
		keys[#keys + 1], weight[key] = key, rep.kills + rep.dues
	end
	table.sort(keys, function(a, b)
		if weight[a] ~= weight[b] then
			return weight[a] < weight[b]
		end
		return a < b
	end)
	for i = 1, n - limit do
		self.past[keys[i]] = nil
	end
end
