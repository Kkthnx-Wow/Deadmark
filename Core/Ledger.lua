-- Deadmark: Core/Ledger.lua
-- Author: Josh "Kkthnx" Russell
--
-- The board: records with one author each. Accept() decides whether a record is
-- taken in; View() works out what all of them mean together. When one arrived
-- only counts where its date could be a lie (rank, seen, late).
-- The server stamps the sender on a message, not the author of a passed-on
-- record. So only what an author sent us (direct) counts. Hearsay is kept to
-- show the contract and to pass it on, and its author is asked.
local _, ns = ...
local Codec, Compat, Bus = ns.Codec, ns.Compat, ns.Bus

-- The records; docs/design.md says what each one means.
Codec.SCHEMA = {
	C = { "created", "n", "target", "s", "reward", "n", "expires", "n", "cond", "n", "off", "n", "ghash", "s", "note", "s" },
	P = { "amount", "n", "off", "n" },
	L = { "since", "n", "ends", "n", "off", "n" },
	K = { "at", "n", "how", "n", "flags", "n", "map", "n", "x", "m", "y", "m" },
	W = { "about", "s", "how", "n", "at", "n" },
	S = { "about", "s", "amount", "n", "via", "s" },
	R = { "about", "s", "amount", "n", "via", "s" },
	D = { "about", "s", "off", "n", "at", "n" },
}

local Ledger = {}
ns.Ledger = Ledger

local MINUTE, HOUR, DAY = 60, 3600, 86400
Ledger.CLAIM_TIME = 2 * HOUR
Ledger.GRACE = 48 * HOUR
Ledger.MAX_REPORT_DELAY = 10 * MINUTE
Ledger.MAX_CLAIM = 24 * HOUR -- renewals included
Ledger.MAX_LIFE = 3 * DAY
Ledger.MAX_HUNTS = 3
Ledger.SAID, Ledger.RECORDED, Ledger.WITNESSED = 1, 2, 3 -- how sure a kill is
Ledger.MAX_REWARD = 50 * 10000 -- of one player in one contract, in copper: about an hour of farming at 60
Ledger.MAX_ACTIVE = 5 -- open contracts of one player
Ledger.NOTE_BYTES = 60
Ledger.COND_SOLO, Ledger.COND_WORLD = 1, 2

local CLOCK_DRIFT = 5 * MINUTE
local SLOW_CLOCK = 2 * MINUTE -- how much too early a kill may be dated
local TOO_OLD = 45 * DAY
local KEEP = TOO_OLD + DAY -- after that nobody can bring a contract back
local MAX_KILL_AGE = 7 * DAY -- a kill we hear of later than this does not count
local MAX_CONTRACTS, MAX_UNFINISHED, MAX_HEARSAY, MAX_PER_AUTHOR = 2000, 600, 400, 60
local MAX_LOST, MAX_LOST_FROM_ONE, MAX_LOST_IN_ONE = 50, 20, 8
local MAX_FROM_ONE = 150 -- contracts by hearsay that one player brought
local CATCH_UP = 5 * MINUTE -- after a kill heard at login, how long older records may still come
local CLAIM_DELAY = 5 -- seconds a claim may be under way
local MAX_JUMP = 50 -- a number this far ahead of ours is made up
local MAX_PER_STRANGER = 3 -- records of one type by somebody with no part in it
local MAX_PER_TYPE = { C = 1, P = 20, L = 20, K = 10, W = 20, S = 40, R = 40, D = 30 }

Ledger.contracts = {} -- id = { records = { [key] = record } }
Ledger.ignored = {} -- names, as Compat.Key writes them, whose records we refuse
Ledger.lost = {} -- id = own records others still have, no = the player turned them down
Ledger.version = 0

-- Drops what is damaged, so that one bad entry never stops the addon.
function Ledger:Load(saved)
	for id, entry in pairs(saved) do
		local records = type(entry) == "table" and entry.records
		local contract = type(records) == "table" and records.C
		if not Codec.Fits(contract) or contract.t ~= "C" or contract.id ~= id then
			saved[id] = nil
		else
			for key, rec in pairs(records) do
				-- Not every kind has one, but the key is made from it.
				if type(rec) == "table" and type(rec.about) ~= "string" then
					rec.about = nil
				end
				if not Codec.Fits(rec) or rec.id ~= id or key ~= Ledger.RecordKey(rec) then
					records[key] = nil
				else
					rec.from = type(rec.from) == "string" and rec.from or nil
					rec.held = type(rec.held) == "number" and rec.held or nil
					rec.owed = type(rec.owed) == "number" and rec.owed or nil
					rec.owedAt = type(rec.owedAt) == "number" and rec.owedAt or nil
					rec.capped = type(rec.capped) == "number" and rec.capped or nil
					rec.born = type(rec.born) == "number" and rec.born or nil
					rec.tardy = type(rec.tardy) == "number" and rec.tardy or nil
					rec.saidOff = rec.saidOff == true or nil
					rec.fresh = rec.fresh == true or nil
					rec.word = type(rec.word) == "table" and rec.word or nil
					for who, at in pairs(rec.word or {}) do
						if type(who) ~= "string" or type(at) ~= "number" then
							rec.word[who] = nil
						end
					end
				end
				if records[key] and (rec.t == "L" or rec.t == "K") then
					rec.rank = type(rec.rank) == "number" and rec.rank or rec.at or rec.since
					rec.seen = type(rec.seen) == "number" and rec.seen or rec.ts
					rec.first = type(rec.first) == "number" and rec.first or nil
					rec.place = type(rec.place) == "number" and rec.place or nil
					rec.free = rec.place and rec.free == true
				end
			end
		end
	end
	self.contracts = saved
	self.views = {}
	self.version = self.version + 1
end

-- The other saved lists: records others say we lost, and names to ignore.
function Ledger:LoadLists(lost, ignored)
	for id, list in pairs(lost) do
		if type(list) == "table" then
			for key, rec in pairs(list) do
				if not Codec.Fits(rec) or rec.id ~= id then
					list[key] = nil
				elseif type(rec.from) ~= "string" then
					rec.from = nil
				end
			end
		end
		if type(list) ~= "table" or not next(list) then
			lost[id] = nil
		end
	end
	for key, name in pairs(ignored) do
		if type(key) ~= "string" or type(name) ~= "string" then
			ignored[key] = nil
		end
	end
	self.lost, self.ignored = lost, ignored
end

function Ledger.MakeId(author, created)
	return Codec.ToBase36(Codec.Checksum(Compat.Key(author) .. ";" .. created))
end

-- One author has one record of each type in a contract. Those about somebody
-- else (witness, payment) have one for each person.
local function recordKey(rec)
	if rec.t == "C" then
		return "C"
	end
	return rec.t .. ";" .. Compat.Key(rec.author) .. (rec.about and (";" .. Compat.Key(rec.about)) or "")
end
Ledger.RecordKey = recordKey

local function same(a, b)
	return Compat.Key(a) == Compat.Key(b)
end
Ledger.Same = same

function Ledger:Contract(id)
	local entry = self.contracts[id]
	return entry and entry.records.C
end

-- Checks on a record by itself

local function goodName(name)
	return #name >= 2 and #name <= 60 and name == Compat.CleanName(name) and not name:find("[%c|;%%]")
end

local check = {}

function check.C(rec, now)
	return goodName(rec.target)
		and not same(rec.target, rec.author)
		and rec.id == Ledger.MakeId(rec.author, rec.created)
		and rec.reward > 0
		and rec.reward <= Ledger.MAX_REWARD
		and rec.created <= rec.ts
		and rec.created <= now + MINUTE
		and rec.created > now - TOO_OLD
		and rec.expires > rec.created
		and rec.expires <= rec.created + Ledger.MAX_LIFE
		and rec.cond <= 3
		and rec.off <= 1
		and #rec.ghash <= 7
		and #rec.note <= Ledger.NOTE_BYTES
		and not rec.note:find("[|%c]")
end

function check.P(rec)
	return rec.amount > 0 and rec.amount <= Ledger.MAX_REWARD and rec.off <= 1
end

function check.L(rec)
	return rec.since <= rec.ts and rec.ends <= rec.ts + Ledger.CLAIM_TIME and (rec.off == 1 or rec.ts - rec.since <= Ledger.MAX_CLAIM)
		and rec.off <= 1
		and (rec.rev > 1 or rec.since == rec.ts)
end

function check.K(rec)
	return rec.at <= rec.ts and rec.ts - rec.at <= Ledger.MAX_REPORT_DELAY and (rec.how == 1 or rec.how == 2) and rec.flags <= 3 and rec.map <= 100000
end

function check.W(rec)
	return goodName(rec.about) and not same(rec.about, rec.author) and (rec.how == 1 or rec.how == 2)
end

function check.S(rec)
	return goodName(rec.about) and not same(rec.about, rec.author) and rec.amount > 0 and rec.amount <= Ledger.MAX_REWARD and (rec.via == "t" or rec.via == "m" or rec.via == "h")
end
check.R = check.S

function check.D(rec)
	return goodName(rec.about) and not same(rec.about, rec.author) and rec.off <= 2
end

-- What an author may not take back.
local function keepsPromises(old, new)
	if new.ts < old.ts then
		return false
	end
	if new.t == "C" then
		return same(old.target, new.target)
			and old.created == new.created
			and old.expires == new.expires
			and old.cond == new.cond
			-- After a crash the poster may not know the last raise. It stays owed.
			and (new.reward >= old.reward or new.off == 1)
			and new.off >= old.off
			and (old.ghash == "" or old.ghash == new.ghash)
	elseif new.t == "S" or new.t == "R" or new.t == "P" then
		return new.amount >= old.amount
	elseif new.t == "K" then
		-- The same kill with other circumstances is a new report: one that missed the
		-- conditions could wait unseen and take an early place later.
		return new.at > old.at or new.at == old.at and new.flags == old.flags
	elseif new.t == "L" then
		return new.since >= old.since
	end
	return true
end

-- A kill heard right after login: what was written before it may not be here yet.
local function justLoggedIn(kill, now)
	return kill.early and now - kill.seen < CATCH_UP
end

-- How many contracts by hearsay we would still take from this player.
function Ledger:HearsayRoom(sender)
	local hearsay, brought = 0, 0
	for _, entry in pairs(self.contracts) do
		local contract = entry.records.C
		if not contract.direct then
			hearsay = hearsay + 1
			if contract.from and same(contract.from, sender) then
				brought = brought + 1
			end
		end
	end
	return math.min(MAX_HEARSAY - hearsay, MAX_FROM_ONE - brought)
end

-- Makes room for one more contract, or says that there is none. A full board drops
-- the oldest of whoever has most; only the limit for each player binds our own.
function Ledger:ClearRoom(author, now, direct, sender)
	local me, from = Compat.Key(author), Compat.Key(sender or "")
	local total, unfinished, hearsay, active = 0, 0, 0, 0
	local wrote, brought = {}, {} -- contracts by author, and by who told us
	for id, entry in pairs(self.contracts) do
		total = total + 1
		local contract, view = entry.records.C, self:View(id, now)
		local who, teller = Compat.Key(contract.author), Compat.Key(contract.from or "")
		unfinished = unfinished + (view.active and 1 or 0)
		-- Anybody can put a name on hearsay, so it takes no room from the author.
		if view.active and who == me and (contract.direct or not direct) then
			active = active + 1
		end
		if contract.direct then
			wrote[who] = (wrote[who] or 0) + 1
		else
			hearsay = hearsay + 1
			brought[teller] = (brought[teller] or 0) + 1
		end
	end
	if active >= Ledger.MAX_ACTIVE then
		return false
	elseif me == Compat.Key(ns.me) then
		return true
	end

	-- Gives up the oldest contract that is direct or hearsay, closed or open, and
	-- never one the player is in. counts: only from whoever has the most, and more
	-- than least. only: of this author.
	local function giveUp(isDirect, closed, counts, least, only)
		local best, bestN, oldest, bestKills
		for id, entry in pairs(self.contracts) do
			local contract, view = entry.records.C, self:View(id, now)
			if (contract.direct or false) == isDirect and view.closed == closed then
				local who = Compat.Key(isDirect and contract.author or contract.from or "")
				-- Those with a kill go last: they are somebody's reputation.
				local n, killed = counts and counts[who] or 0, #view.kills > 0 and 1 or 0
				if (not counts or n > least) and (not only or who == only)
					and (not best or n > bestN or n == bestN and (killed < bestKills or killed == bestKills and contract.created < oldest)) and not ns.Contracts:Involved(view) then
					best, bestN, oldest, bestKills = id, n, contract.created, killed
				end
			end
		end
		if best then
			self.contracts[best] = nil
			self:Touch(best)
		end
		return best ~= nil
	end
	local function hearsayClosed()
		return giveUp(false, true)
	end

	if not direct then
		if hearsay < MAX_HEARSAY and (brought[from] or 0) < MAX_FROM_ONE then
			return true
		end
		return hearsayClosed() or (brought[from] or 0) < MAX_FROM_ONE and giveUp(false, false, brought, (brought[from] or 0) + 1)
	end
	if (wrote[me] or 0) >= MAX_PER_AUTHOR and not giveUp(true, true, nil, nil, me) then
		return false
	end
	if total < MAX_CONTRACTS and unfinished < MAX_UNFINISHED then
		return true
	end
	return hearsayClosed() or giveUp(false, false) or total >= MAX_CONTRACTS and giveUp(true, true, wrote, wrote[me] or 0)
end

-- One record of this type more? The more somebody has in a contract, and the
-- less they have to do with it, the sooner theirs give way. Hearsay goes first.
local function clearRecordRoom(entry, new, direct, sender)
	local records, counts, n = entry.records, {}, 0
	for _, rec in pairs(records) do
		if rec.t == new.t then
			-- What others said in a name takes nothing from its owner.
			local key = Compat.Key(rec.author)
			counts[key], n = (counts[key] or 0) + ((rec.direct or not direct) and 1 or 0), n + 1
		end
	end
	-- Payers and hunters get more room, but not for more witness reports.
	local function weight(name)
		local key = Compat.Key(name)
		if same(name, ns.me) or same(name, records.C.author) then
			return 0
		end
		local kill, pledge = records["K;" .. key], records["P;" .. key]
		local part = new.t ~= "W" and (kill and kill.direct or pledge and pledge.direct)
		return (part and 0 or 100) + (counts[key] or 0)
	end
	local mine = weight(new.author)
	if mine >= 100 + MAX_PER_STRANGER then
		return false
	elseif n < MAX_PER_TYPE[new.t] then
		return true
	elseif not direct then
		-- Whoever brought the most hearsay gives way.
		local brought, from = {}, Compat.Key(sender or "")
		for key, rec in pairs(records) do
			if rec.t == new.t and not rec.direct then
				local who = Compat.Key(rec.from or "")
				brought[who] = brought[who] or { n = 0, key = key }
				brought[who].n = brought[who].n + 1
			end
		end
		local victim, most = nil, (brought[from] and brought[from].n or 0) + 1
		for _, theirs in pairs(brought) do
			if theirs.n > most then
				victim, most = theirs.key, theirs.n
			end
		end
		if victim then
			records[victim] = nil
		end
		return victim ~= nil
	end
	local victim, most = nil, mine > 0 and mine + 1 or 0
	for key, rec in pairs(records) do
		if rec.t == new.t then
			local w = rec.direct and weight(rec.author) or 1000
			if w > most then
				victim, most = key, w
			end
		end
	end
	if victim then
		records[victim] = nil
	end
	return victim ~= nil
end

-- When a hunter began to hold this contract without a break worth the name.
local function heldSince(old, since)
	if old and old.direct and since < math.max(old.ends, old.held or 0) + HOUR then
		return old.first or old.since
	end
	return since
end

-- When the day that somebody may hold this contract is over.
function Ledger:DayEnds(id, name, since)
	local entry = self.contracts[id]
	return heldSince(entry and entry.records["L;" .. Compat.Key(name)], since) + Ledger.MAX_CLAIM
end

-- May this player hold the contract at this time? Nobody hunts more than a few
-- at once, or keeps one longer than a day by claiming it again and again.
-- at: the date on the claim. now: when it got here, which nobody can choose.
function Ledger:MayHold(id, name, at, since, now)
	local key = "L;" .. Compat.Key(name)
	local entry = self.contracts[id]
	local old = entry and entry.records[key]
	if at - heldSince(old, since) > Ledger.MAX_CLAIM then
		return false, "long"
	end
	if old and old.direct and old.off == 0 and old.ends > now then
		return true
	end
	local n = 0
	for other, one in pairs(self.contracts) do
		local claim = one.records[key]
		if other ~= id and claim and claim.direct and claim.off == 0 and claim.ends > now and self:View(other, now).active then
			n = n + 1
		end
	end
	return n < Ledger.MAX_HUNTS, "many"
end

-- Everybody dates their own records, so a date only counts when nothing known
-- before speaks against it.
local function rankOf(entry, rec, old, now)
	if old and old.direct and old.rank and (rec.t == "L" and old.since == rec.since or rec.t == "K" and old.at == rec.at) then
		return old.rank
	end
	local rank, alone = rec.t == "K" and rec.at or rec.since, true
	for _, other in pairs(entry.records) do
		if (other.t == "K" or other.t == "L") and other.direct and not same(other.author, rec.author) then
			alone = false
			if other.t ~= rec.t then
				-- A claim we first hear of after somebody's kill does not cover it.
				if rec.t == "L" and other.at >= rec.since and other.seen < now and not justLoggedIn(other, now) and other.seen - other.at <= Ledger.MAX_REPORT_DELAY then
					rank = now
				end
			elseif rec.t == "K" and other.at >= rec.at then
				rank = math.max(rank, now, other.rank + 1)
			elseif rec.t == "L" and other.off == 0 and other.ends > now and rec.since < now - CLAIM_DELAY then
				rank = now
			end
		end
	end
	-- A renewal we never saw begin: its start is believed when nobody else has a
	-- part in it, so that a newcomer sees the same hunter as the others.
	if rec.t == "L" and rec.rev > 1 and not alone then
		rank = math.max(rank, rec.ts)
	end
	return rank
end

-- Takes in a record. direct: the author sent it to us, or is us. Returns
-- "new", "confirmed" (the author's word for what we knew from hearsay),
-- "same", "hearsay" (ask the author), "refused", or "unknown" when its
-- contract is missing. sender: who brought it, when that is not the author.
function Ledger:Accept(rec, direct, now, sender)
	if rec.rev < 1 or rec.rev > 9999 or rec.ts > now + CLOCK_DRIFT or not goodName(rec.author) then
		return "refused"
	end
	if self.ignored[Compat.Key(rec.author)] or not check[rec.t](rec, now) then
		return "refused"
	end
	local entry = self.contracts[rec.id]
	if entry and rec.t == "C" and direct and not entry.records.C.direct and not same(entry.records.C.author, rec.author) then
		-- Somebody made up a name that gives the same id. The real one wins.
		entry = nil
	end
	if not entry then
		if rec.t ~= "C" then
			return "unknown"
		elseif not self:ClearRoom(rec.author, now, direct, sender) then
			return "refused"
		end
	elseif rec.t == "C" and not same(entry.records.C.author, rec.author) then
		return "refused"
	end

	local key = recordKey(rec)
	local old = entry and entry.records[key]
	local confirmed, shrunk = false, nil
	if old then
		if old.direct and not direct then
			-- Hearsay never replaces what the author told us.
			if rec.t == "C" and rec.off == 1 and old.off == 0 and rec.rev > old.rev and not old.saidOff then
				old.saidOff = true
				self:Touch(rec.id)
			end
			return rec.rev > old.rev and "hearsay" or "same"
		elseif direct and not old.direct then
			confirmed = Codec.Encode(rec) == Codec.Encode(old)
		else
			if rec.rev < old.rev then
				return "same"
			elseif rec.rev == old.rev then
				-- Two texts under one number: everybody keeps the same one.
				if Codec.Encode(rec) <= Codec.Encode(old) then
					return "same"
				end
			end
			-- Until it is owed a pledge may shrink: we may have missed that it was taken back.
			-- One that owes keeps its debt, but its text is taken in, or boards stay apart.
			if rec.t == "P" and rec.ts >= old.ts and rec.amount < old.amount then
				local view, judged = self:View(rec.id, now), false
				for _, kill in ipairs(view.kills) do
					-- Of a kill made while we were away we cannot say what came first, as
					-- long as we are still catching up.
					judged = judged or not kill.rejected and (rec.ts > kill.rec.at or not (kill.stale or kill.rec.early) or now - kill.rec.seen >= CATCH_UP)
				end
				for _, payer in ipairs(judged and view.payers or {}) do
					if same(payer.name, rec.author) then
						shrunk = math.max(payer.owes, old.amount)
					end
				end
			elseif not keepsPromises(old, rec) then
				return "refused"
			end
		end
	end
	if rec.t == "L" and rec.off == 0 and direct and not self:MayHold(rec.id, rec.author, rec.ts, rec.since, now) then
		return "refused"
	elseif entry and not old and not clearRecordRoom(entry, rec, direct, sender) then
		return "refused"
	end

	if rec.t == "C" and old and old.direct then
		local owed = math.max(old.owed or 0, old.reward)
		rec.owed = owed > rec.reward and owed or nil
	end
	if rec.t == "P" and direct then
		-- What it owed before it got smaller stays until it is taken back or raised.
		rec.owed = shrunk or old and old.direct and old.owed and old.owed > rec.amount and next(self:View(rec.id, now).kills) and old.owed or nil
		rec.owedAt = rec.owed and (shrunk and now or old.owedAt) or nil
	end
	-- Who has paid all they owed can add no debt, or a closed deal would open again.
	-- Its date proves nothing, except while older records arrive after a login.
	if old and old.direct and direct and (rec.t == "C" or rec.t == "P") then
		rec.capped = old.capped
		local view = self:View(rec.id, now)
		for _, payer in ipairs(view.payers) do
			if payer.settled and same(payer.name, rec.author) and (rec.ts > payer.settledAt or view.state == "paid" and ns.Net:HasCaughtUp()) then
				rec.capped = payer.owes
			end
		end
	end
	rec.direct = direct or nil
	rec.from = not direct and sender or nil
	if rec.t == "L" or rec.t == "K" then
		rec.rank = rankOf(entry, rec, old, now)
		local known = old and old.direct and old.at == rec.at
		rec.seen = known and old.seen or now
		-- Until when it was really held, whatever a release says.
		rec.held = rec.t == "L" and old and old.direct and math.max(math.min(old.ends, now), old.held or 0) or nil
		rec.first = rec.t == "L" and heldSince(old, rec.since) or nil
		if rec.t == "K" then
			-- Right after login older pledges may still be on their way.
			rec.early = known and old.early or not known and not ns.Net:HasCaughtUp() or nil
			if known then
				rec.place, rec.free = old.place, old.free
			end
		end
	elseif entry and rec.off == 1 and (rec.t == "C" or rec.t == "P") then
		-- A way out that shows up after the kill, with an older date on it. One
		-- that we had heard of before is not late.
		if old and old.off == 1 then
			rec.late = old.late
		else
			rec.late = rec.ts < now - 30 and self:View(rec.id, now).kill ~= nil or nil
		end
	end
	if entry and rec.t == "P" then
		-- One on a closed deal would open it again. One first heard of after the kill was
		-- not what the hunter killed for, whatever its date says.
		local view, owed = self:View(rec.id, now), false
		for _, payer in ipairs(view.payers) do
			owed = owed or same(payer.name, rec.author)
		end
		-- What others told in the author's name can only help the real one.
		if old and (old.off == 0 or rec.off == 1 or owed) and (old.direct or not old.void and not old.tardy) then
			rec.void, rec.tardy, rec.word = old.void, old.tardy, old.word
			-- Seen from its start, so its age is known also after a raise.
			rec.fresh = old.direct and old.fresh or rec.rev == 1 or nil
			-- The author can send it again with a later date, so the first one counts.
			rec.born = old.direct and (old.born or old.ts) or math.min(rec.ts, now)
		else
			local kill = view.kill
			rec.born = math.min(rec.ts, now)
			rec.fresh = rec.rev == 1 or old and old.direct or nil
			rec.void = view.state == "paid" or nil
			rec.tardy = kill and not kill.stale and not (justLoggedIn(kill.rec, now) and rec.ts <= kill.rec.at) and kill.rec.at or nil
		end
	end
	if not entry then
		entry = { records = {} }
		self.contracts[rec.id] = entry
	end
	entry.records[key] = rec
	self:Touch(rec.id)
	if direct or rec.t == "C" then
		Bus:Emit("RECORD", rec, old and old.direct and old or nil)
	end
	return confirmed and "confirmed" or "new"
end

-- One number for the records of a contract, the same for everybody who has the
-- same ones. Kept until they change: a busy network asks for it all the time.
local hashes = setmetatable({}, { __mode = "k" })

function Ledger:Hash(id)
	local entry = self.contracts[id]
	local sum = hashes[entry]
	if not sum then
		sum = 0
		for _, rec in pairs(entry.records) do
			sum = (sum + Codec.Checksum(Codec.Encode(rec))) % Codec.FOUR_DIGITS
		end
		hashes[entry] = sum
	end
	return sum
end

function Ledger:Touch(id)
	self.views[id] = nil
	local entry = self.contracts[id]
	if entry then
		hashes[entry] = nil
	end
	self.version = self.version + 1
	Bus:EmitSoon("BOARD_CHANGED")
end

-- The state of a contract

-- Do these circumstances meet the conditions of a contract?
function Ledger.Meets(cond, flags)
	local alone = cond % 2 == 0 or flags % 2 == 1
	local world = cond < 2 or flags >= 2
	return alone and world
end

local function bestKill(a, b)
	if a.rejected ~= b.rejected then
		return b.rejected
	end
	if a.blocked ~= b.blocked then
		return b.blocked
	end
	if a.place and b.place and a.place ~= b.place then
		return a.place < b.place
	end
	if a.claimed ~= b.claimed then
		return a.claimed
	end
	if a.stale ~= b.stale then
		return b.stale
	end
	if a.rec.rank ~= b.rec.rank then
		return a.rec.rank < b.rec.rank
	end
	return Compat.Key(a.rec.author) < Compat.Key(b.rec.author)
end

local function covers(claim, at)
	return claim.rank <= at and claim.ends > at
end

local function before(a, b)
	if a.rank ~= b.rank then
		return a.rank < b.rank
	end
	return Compat.Key(a.author) < Compat.Key(b.author)
end

local function build(entry, now)
	local records = entry.records
	local contract = records.C
	local poster = Compat.Key(contract.author)
	local view = {
		id = contract.id,
		contract = contract,
		target = contract.target,
		poster = contract.author,
		payers = { { name = contract.author, owes = contract.capped or contract.owed or contract.reward } },
		total = contract.capped or contract.owed or contract.reward,
		kills = {},
		disputes = {},
		hearsay = not contract.direct,
	}
	local changesAt = math.huge
	local function until_(t)
		if t > now and t < changesAt then
			changesAt = t
		end
	end
	local function direct(key)
		local rec = records[key]
		return rec and rec.direct and rec or nil
	end

	-- Kills that fit the contract. The poster decides which one gets the gold:
	-- paying picks a hunter, a dispute turns a kill down. Both stay on record.
	local kills, pledges, claims = {}, {}, {}
	-- Who pays has to hear of a kill, however long they were away.
	local me = Compat.Key(ns.me)
	local payer = me == poster or direct("P;" .. me) ~= nil
	for _, rec in pairs(records) do
		local author = Compat.Key(rec.author)
		if not rec.direct then
			if rec.t == "K" then
				view.rumour = rec.author
			end
		elseif author == poster or same(rec.author, contract.target) then
			-- Has no part of these kinds in the contract.
		elseif rec.t == "K" then
			local sent, no = direct("S;" .. poster .. ";" .. author), direct("D;" .. poster .. ";" .. author)
			-- Gold sent settles the question, unless it came back and the poster
			-- doubts the kill after that.
			local paid = sent ~= nil and (direct("R;" .. author .. ";" .. poster) ~= nil
				or not (no and no.off ~= 1 and no.ts > sent.ts and (no.off == 2 or no.at == rec.at)))
			local age = rec.seen - rec.at
			local fits = rec.at >= contract.created - SLOW_CLOCK and rec.at <= contract.expires + MINUTE and Ledger.Meets(contract.cond, rec.flags)
			if paid or fits and (payer or age <= MAX_KILL_AGE) then
				-- One doubt turns down one kill, off = 2 all of this hunter.
				local all = no ~= nil and no.off == 2
				kills[author] = {
					rec = rec,
					witnesses = 0, -- who saw the hunter do it
					onlookers = 0, -- who only saw the target die
					stale = age > Ledger.MAX_REPORT_DELAY, -- nobody here saw it reported
					blocked = false,
					claimed = false,
					paid = paid,
					fits = fits,
					paidAt = paid and sent.ts or nil,
					rejected = not paid and no ~= nil and no.off ~= 1 and (all or no.at == rec.at),
				}
			end
		elseif rec.t == "P" then
			pledges[author] = rec
		elseif rec.t == "L" and rec.off == 0 and rec.since >= contract.created then
			claims[author] = rec
		end
	end

	-- A pledge can be taken back until somebody made the kill. Nobody pays and
	-- hunts at once; what they did first counts.
	for author, rec in pairs(pledges) do
		local own, owes = kills[author], rec.off == 0
		if owes then
			owes = not rec.void and not (own and not own.rejected and rec.ts > own.rec.ts and own.rec.seen <= rec.ts + MINUTE)
		else
			for other, kill in pairs(kills) do
				if other ~= author and not kill.rejected and kill.fits and not kill.stale and (rec.late or kill.rec.at <= rec.ts) then
					owes = true
				end
			end
		end
		if owes then
			-- What it owed before only counts while a kill from then does.
			local before = false
			for _, kill in pairs(kills) do
				before = before or not kill.rejected and kill.rec.at <= (rec.owedAt or 0)
			end
			local due = rec.capped or before and rec.owed or rec.amount
			view.payers[#view.payers + 1] = { name = rec.author, owes = due }
			view.total = view.total + due
			kills[author], claims[author] = nil, nil
		end
	end
	table.sort(view.payers, function(a, b)
		local first, second = Compat.Key(a.name), Compat.Key(b.name)
		if (first == poster) ~= (second == poster) then
			return first == poster
		end
		return first < second
	end)

	for _, claim in pairs(claims) do
		if claim.ends > now then
			until_(claim.ends)
			if not view.claim or before(claim, view.claim) then
				view.claim = claim
			end
		end
	end

	for author, kill in pairs(kills) do
		local at, own = kill.rec.at, claims[author]
		-- A date ahead of its arrival does not wait for a claim to end.
		local when = math.min(at, kill.rec.seen)
		if own and not covers(own, when) then
			own = nil
		end
		kill.claimed = own ~= nil
		for other, claim in pairs(claims) do
			if other ~= author and covers(claim, when) and not (own and before(own, claim)) then
				kill.blocked = true
			end
		end
		for _, rec in pairs(records) do
			if rec.t == "W" and rec.direct and rec.at == at and same(rec.about, kill.rec.author) and not same(rec.author, contract.target) then
				local witness, payer = Compat.Key(rec.author), false
				for _, p in ipairs(view.payers) do
					payer = payer or Compat.Key(p.name) == witness
				end
				if not payer then
					local field = rec.how == 2 and "witnesses" or "onlookers"
					kill[field] = kill[field] + 1
				end
			end
		end
		kill.grade = kill.witnesses > 0 and Ledger.WITNESSED or kill.rec.how
		view.kills[#view.kills + 1] = kill
	end
	-- The poster decides between hunters anyway, so the order of the kills on their
	-- board counts here too, and boards that heard them at other times agree.
	local ordered = me ~= poster
	for _, kill in ipairs(view.kills) do
		if me ~= poster and kill.rec.free then
			kill.blocked = false
		elseif me ~= poster and kill.rec.free == false and (kill.stale or kill.rec.early) and Compat.Key(kill.rec.author) ~= me then
			-- We were away when it was made, so we cannot say which came first. The
			-- claim has to cover the kill by its own date. The hunter was there.
			for other, claim in pairs(claims) do
				if Compat.Key(kill.rec.author) ~= other and claim.since <= kill.rec.at and claim.ends > kill.rec.at then
					kill.blocked = true
				end
			end
		end
		ordered = ordered and (kill.rejected or kill.rec.place ~= nil)
	end
	for _, kill in ipairs(view.kills) do
		kill.place = ordered and not kill.rejected and kill.rec.place or nil
	end
	table.sort(view.kills, bestKill)
	view.kill = view.kills[1]
	-- The first that was reported in time, wherever the poster puts it. It undoes a
	-- cancel, and it makes them late.
	local timely
	for _, kill in ipairs(view.kills) do
		if not kill.rejected and not kill.blocked and not kill.stale and (not timely or kill.rec.at < timely.rec.at) then
			timely = kill
		end
	end
	for _, kill in ipairs(view.kills) do
		if kill.paid and not (view.kill.paid and view.kill.paidAt <= kill.paidAt) then
			view.kill = kill
		end
	end
	-- Against somebody's claim a kill only counts when the poster pays for it.
	if view.kill and not view.kill.paid and (view.kill.rejected or view.kill.blocked) then
		view.kill = nil
	elseif contract.off == 1 and view.kill and not view.kill.paid and timely then
		view.kill = timely
	end
	for _, kill in ipairs(view.kills) do
		if kill ~= view.kill and not kill.rejected and not (view.kill and view.kill.paid) then
			view.rivals = view.rivals or {}
			table.insert(view.rivals, kill)
		end
	end

	-- A cancel only counts from the poster in person, and when nobody had killed
	-- the target yet. A kill nobody heard of in time does not undo it.
	local cancelled = contract.off == 1 and contract.direct == true
	view.saidCancelled = contract.off == 1 and not cancelled or contract.off == 0 and contract.saidOff == true
	if view.kill and cancelled and view.kill.stale and not view.kill.paid then
		-- The poster still has to see it: boards that heard it in time say they owe.
		view.rivals = view.rivals or {}
		table.insert(view.rivals, 1, view.kill)
		view.kill = nil
	elseif view.kill and cancelled and (contract.late or view.kill.rec.at <= contract.ts or timely and timely.rec.at <= contract.ts) then
		cancelled = false
	end

	-- Did the hunter not know of this pledge when they made the kill? On other
	-- boards their own word counts for more than when it arrived there.
	local function missed(pledge, pledger)
		local at, hunter = view.kill.rec.at, Compat.Key(view.kill.rec.author)
		local word = pledge.word or {}
		if hunter ~= me then
			if word[hunter] == at then
				return false
			elseif word[hunter] == -at and not direct("S;" .. pledger .. ";" .. hunter) then
				return true
			end
		end
		return pledge.tardy ~= nil and pledge.tardy >= at
	end
	-- Who pledged after the kill owes nothing, and has no say in it. The date only tells
	-- for a pledge we know from its first version.
	if view.kill then
		for i = #view.payers, 1, -1 do
			local payer = view.payers[i]
			local pledge = pledges[Compat.Key(payer.name)]
			-- The poster may pay for a kill that misses the terms, but only for
			-- themselves. Who has paid as well stays on record.
			local got = direct("R;" .. Compat.Key(view.kill.rec.author) .. ";" .. Compat.Key(payer.name))
			local excused = not view.kill.fits and not (got and got.amount >= payer.owes)
			if pledge and (excused or missed(pledge, Compat.Key(payer.name)) or (pledge.rev == 1 or pledge.fresh) and (pledge.born or pledge.ts) > view.kill.rec.at) then
				table.remove(view.payers, i)
				view.total = view.total - payer.owes
			end
		end
	end

	local hunterKey
	if view.kill then
		view.hunter = view.kill.rec.author
		hunterKey = Compat.Key(view.hunter)
		local settled = true
		view.paid = 0
		for _, payer in ipairs(view.payers) do
			local key = Compat.Key(payer.name)
			local sent = direct("S;" .. key .. ";" .. hunterKey)
			local got = direct("R;" .. hunterKey .. ";" .. key)
			-- returned: our own mail came back, so we still owe it.
			payer.saysPaid = sent ~= nil and not sent.returned and sent.amount >= payer.owes
			payer.settled = got ~= nil and got.amount >= payer.owes
			payer.confirmed = payer.saysPaid and payer.settled
			payer.settledAt = payer.settled and got.ts or nil
			if payer.settled then
				view.paid = view.paid + payer.owes
			else
				settled = false
			end
		end
		-- Late is a judgement, so only for what was reported while we listened.
		local due = not view.kill.paid and timely or view.kill
		view.dueAt = (due.stale and due.rec.seen or due.rec.at) + Ledger.GRACE
		view.overdue = not settled and now >= view.dueAt and not due.stale and not view.hearsay
		until_(view.dueAt)
		-- The hunter's word alone closes it late, so that the poster can turn down a
		-- made-up kill. With another hunter in the running only the poster closes it.
		view.settled = settled and (view.kill.paid or now >= view.dueAt and not view.rivals)
	end

	-- Complaints of people who have a part in it, about somebody who has.
	local disputed = false
	for _, rec in pairs(records) do
		if rec.t == "D" and rec.direct and rec.off ~= 1 then
			local author, about = Compat.Key(rec.author), Compat.Key(rec.about)
			local byPayer, aboutPayer = false, false
			for _, payer in ipairs(view.payers) do
				local key = Compat.Key(payer.name)
				byPayer = byPayer or key == author and not (about == hunterKey and payer.confirmed)
				aboutPayer = aboutPayer or key == about and not payer.settled
			end
			local kill = kills[about]
			if byPayer and kill and (kill.rec.at == rec.at or kill.rejected and author == poster) then
				view.disputes[#view.disputes + 1] = rec
				disputed = disputed or about == hunterKey
			elseif aboutPayer and author == hunterKey and rec.ts >= view.dueAt and not view.kill.stale then
				view.disputes[#view.disputes + 1] = rec
				disputed = true
			end
		end
	end
	table.sort(view.disputes, function(a, b)
		if a.ts ~= b.ts then
			return a.ts < b.ts
		end
		return recordKey(a) < recordKey(b)
	end)

	if cancelled then
		view.state = "cancelled"
	elseif view.kill then
		view.state = view.settled and "paid" or disputed and "disputed" or "killed"
	elseif now >= contract.expires then
		view.state = "expired"
	else
		view.state = view.claim and "claimed" or "open"
	end
	until_(contract.expires)
	view.active = view.state == "open" or view.state == "claimed"
	view.closed = view.state == "paid" or view.state == "cancelled" or view.state == "expired"
	-- Until gold has changed hands somebody may only say that they made the kill,
	-- so another one is recorded too, and the poster decides.
	view.huntable = view.active or (view.state == "killed" or view.state == "disputed") and now < contract.expires and not view.kill.paid
	view.changesAt = changesAt
	return view
end

local wordAt = {} -- id;name = when the poster or the hunter last told us, this session

-- What somebody with a part in the contract says about when things reached them, where
-- boards judge the same records differently (docs/design.md, Trust).
-- K, from the poster: place = the order of the kills, sure = no claim is in the way.
-- P, from the hunter: sure = they knew this pledge before their kill. "No" is final.
-- at: the date of the kill.
function Ledger:Word(sender, id, t, about, at, place, sure)
	local entry = self.contracts[id]
	local contract = entry and entry.records.C
	if not contract or not contract.direct then
		return
	end
	local from, byPoster = Compat.Key(sender), same(sender, contract.author)
	if t == "K" and byPoster then
		local kill = entry.records["K;" .. Compat.Key(about)]
		if kill and kill.direct and kill.at == at then
			wordAt[id .. ";" .. from] = GetTime()
			if kill.place ~= place or kill.free ~= sure then
				kill.place, kill.free = place, sure
				self:Touch(id)
			end
		end
	elseif t == "P" and not same(sender, about) then
		local pledge, own = entry.records["P;" .. Compat.Key(about)], entry.records["K;" .. from]
		if pledge and pledge.direct and own and own.direct and own.at == at and (not sure or (pledge.born or pledge.ts) <= at) then
			wordAt[id .. ";" .. from] = GetTime()
			pledge.word = pledge.word or {}
			if pledge.word[from] ~= -at and pledge.word[from] ~= (sure and at or -at) then
				pledge.word[from] = sure and at or -at
				self:Touch(id)
			end
		end
	end
end

-- What our word is good for in this contract, for Word on the other boards.
-- asked: also what is only of use to a board that judged a pledge otherwise.
function Ledger:MyWord(id, asked)
	local view, out, claims = self:View(id), {}, false
	if not view or view.hearsay or #view.kills == 0 then
		return out
	end
	local records, poster, live = self.contracts[id].records, same(view.poster, ns.me), 0
	for _, rec in pairs(records) do
		claims = claims or rec.t == "L" and rec.direct
	end
	for _, kill in ipairs(view.kills) do
		live = live + (kill.rejected and 0 or 1)
	end
	for i, kill in ipairs(view.kills) do
		local at, mine = kill.rec.at, same(kill.rec.author, ns.me)
		if poster and not kill.rejected and (live > 1 or claims) then
			out[#out + 1] = { t = "K", about = kill.rec.author, at = at, place = i, sure = not kill.blocked }
		end
		for _, rec in pairs(mine and records or {}) do
			if rec.t == "P" and rec.direct and not rec.void then
				local missed = rec.tardy ~= nil and rec.tardy >= at or rec.fresh and (rec.born or rec.ts) > at or false
				if missed or asked and (rec.born or rec.ts) <= at then
					out[#out + 1] = { t = "P", about = rec.author, at = at, place = 0, sure = not missed }
				end
			end
		end
	end
	table.sort(out, function(a, b)
		if a.t ~= b.t then
			return a.t < b.t
		elseif a.place ~= b.place then
			return a.place < b.place
		elseif a.at ~= b.at then
			return a.at < b.at
		end
		return Compat.Key(a.about) < Compat.Key(b.about)
	end)
	return out
end

-- Whose word would settle something here: { [name] = true }. What was said may
-- have changed while we were away, so it is asked for again.
local NOBODY = {}
function Ledger:WordWanted(id)
	local view = self:View(id)
	if not view or view.hearsay or view.closed or #view.kills == 0 then
		return NOBODY
	end
	local out, payer = {}, same(view.poster, ns.me)
	local function old(name)
		local at = wordAt[id .. ";" .. Compat.Key(name)]
		return not at or GetTime() - at > HOUR
	end
	local live, blocked = 0, false
	for _, kill in ipairs(view.kills) do
		if not kill.rejected then
			live, blocked = live + 1, blocked or kill.blocked or kill.rec.free ~= nil
			for _, rec in pairs(self.contracts[id].records) do
				if rec.t == "P" and rec.direct and (rec.tardy or payer or same(rec.author, ns.me)) and old(kill.rec.author) then
					out[kill.rec.author] = true
				end
			end
		end
	end
	for _, rec in pairs(live == 1 and self.contracts[id].records or {}) do
		blocked = blocked or rec.t == "L" and rec.direct
	end
	if (live > 1 or blocked) and old(view.poster) then
		out[view.poster] = true
	end
	out[ns.me] = nil
	return out
end

-- Do not change what comes back: it is kept until the contract changes.
function Ledger:View(id, now)
	local entry = self.contracts[id]
	if not entry then
		return nil
	end
	now = now or Compat.Now()
	local view = self.views[id]
	if not view or now >= view.changesAt then
		view = build(entry, now)
		self.views[id] = view
	end
	return view
end

function Ledger:Views(now)
	now = now or Compat.Now()
	local out = {}
	for id in pairs(self.contracts) do
		out[#out + 1] = self:View(id, now)
	end
	return out
end

-- Our own record of a type about somebody, or nil.
function Ledger:Own(t, id, about)
	local entry = self.contracts[id]
	return entry and entry.records[recordKey({ t = t, author = ns.me, about = about })]
end

-- Puts a record of ours on the board. fields: what the type needs.
function Ledger:Write(t, id, fields, now)
	local rec = { t = t, id = id, author = ns.me, rev = 1, ts = now }
	for k, v in pairs(fields) do
		rec[k] = v
	end
	local entry = self.contracts[id]
	local old = entry and entry.records[recordKey(rec)]
	if old and same(old.author, rec.author) then
		rec.rev = old.rev + 1
	end
	-- After a crash others may know a later one of ours. Not blindly, because
	-- anybody could have made up the number.
	local lost = self:LostRecord(rec)
	if lost and lost.rev >= rec.rev and lost.rev < rec.rev + MAX_JUMP then
		rec.rev = lost.rev + 1
	end
	local result = self:Accept(rec, true, now)
	if result == "new" then
		Bus:Emit("PUBLISH", rec)
		return rec
	end
	return nil, result
end

-- Own records that others have and we do not: the game saves only at logout, so
-- a crash loses them. Others could make them up, so the player decides.
function Ledger:LostRecord(rec)
	local list = self.lost[rec.id]
	return type(list) == "table" and list[recordKey(rec)] or nil
end

local foundFrom = {} -- name = contracts they reminded us of since login

local function sameContent(a, b)
	local copy = {}
	for k, v in pairs(b) do
		copy[k] = v
	end
	copy.rev, copy.ts = a.rev, a.ts
	return Codec.Encode(a) == Codec.Encode(copy)
end

function Ledger:Found(rec, now, sender)
	local entry, key = self.contracts[rec.id], recordKey(rec)
	local mine = entry and entry.records[key]
	if mine and mine.rev >= rec.rev or rec.ts > now + CLOCK_DRIFT or not check[rec.t](rec, now) then
		return
	end
	if mine and sameContent(rec, mine) or rec.rev > (mine and mine.rev or 0) + MAX_JUMP then
		return
	end
	rec.from = sender
	local list = self.lost[rec.id]
	local known = list and list[key]
	if known and (known.rev >= rec.rev or known.no and sameContent(rec, known)) then
		rec.no = known.no
		if known.rev < rec.rev then
			list[key] = rec
		end
		return -- the player said no to this one
	end
	if not self:Lost(rec.id) then
		if rec.t ~= "C" and not entry then
			return
		end
		local n, from = 0, Compat.Key(sender or "")
		for id in pairs(self.lost) do
			n = n + (self:Lost(id) and 1 or 0)
		end
		if n >= MAX_LOST or (foundFrom[from] or 0) >= MAX_LOST_FROM_ONE then
			return
		end
		foundFrom[from] = (foundFrom[from] or 0) + 1
		list = self.lost[rec.id] or {}
		self.lost[rec.id] = list
	end
	local n, refused = 0, nil
	for other, r in pairs(list) do
		n, refused = n + 1, r.no and other or refused
	end
	if not known and n >= MAX_LOST_IN_ONE and refused then
		list[refused] = nil
		n = n - 1
	end
	if known or n < MAX_LOST_IN_ONE then
		list[key] = rec
		Bus:EmitSoon("BOARD_CHANGED")
	end
end

-- What there is to restore in a contract, or nil. What the player turned down
-- stays in the list, so that the next record of ours gets a higher number.
function Ledger:Lost(id)
	local list = self.lost[id]
	if type(list) ~= "table" then
		return nil
	end
	for key, rec in pairs(list) do
		local mine = self.contracts[id] and self.contracts[id].records[key]
		if mine and mine.rev >= rec.rev then
			list[key] = nil
		end
	end
	local out
	for key, rec in pairs(list) do
		-- The list is shared by all characters of a faction.
		if not rec.no and same(rec.author, ns.me) then
			out = out or {}
			out[key] = rec
		end
	end
	return out
end

function Ledger:Restore(id, now)
	local list = self:Lost(id) or {}
	local first = list.C
	for key in pairs(list) do
		self.lost[id][key] = nil
	end
	local function take(rec)
		rec.rev = rec.rev + 1
		if self:Accept(rec, true, now) == "new" then
			if rec.t == "K" then
				-- We did not hear of our own kill late, we lost it.
				rec.seen, rec.rank = rec.ts, rec.at
				self:Touch(rec.id)
			elseif rec.t == "P" then
				rec.void, rec.tardy = nil, nil
				self:Touch(rec.id)
			end
			Bus:Emit("PUBLISH", rec)
		end
	end
	if first then
		take(first)
	end
	for key, rec in pairs(list) do
		if key ~= "C" then
			take(rec)
		end
	end
end

function Ledger:Discard(id)
	for _, rec in pairs(self:Lost(id) or {}) do
		rec.no = true
	end
	Bus:EmitSoon("BOARD_CHANGED")
end

-- Forgets what an ignored player wrote, and refuses more of it.
function Ledger:SetIgnored(name, ignored)
	local key = Compat.Key(name)
	self.ignored[key] = ignored and name or nil
	if ignored then
		for id, entry in pairs(self.contracts) do
			local contract = entry.records.C
			if same(contract.author, name) or contract.from and same(contract.from, name) then
				self.contracts[id] = nil
			else
				for recKey, rec in pairs(entry.records) do
					if same(rec.author, name) then
						entry.records[recKey] = nil
					end
				end
			end
			self:Touch(id)
		end
	end
end

-- Contracts older than KEEP leave the board; what they say about people stays.
function Ledger:Prune(now)
	for id, entry in pairs(self.contracts) do
		local contract = entry.records.C
		if contract.created + KEEP < now then
			Bus:Emit("FORGET", self:View(id, now))
			self.contracts[id] = nil
			self:Touch(id)
		end
	end
	for id, list in pairs(self.lost) do
		local _, rec = next(list)
		if (rec and rec.ts or 0) + KEEP < now then
			self.lost[id] = nil
		end
	end
end

-- What is worth passing on: everything open, and what closed lately.
function Ledger:IsShared(id, now)
	local contract = self.contracts[id].records.C
	local view = self:View(id, now)
	if contract.reward > Ledger.MAX_REWARD or contract.expires - contract.created > Ledger.MAX_LIFE then
		return false -- from an older version, others would refuse it
	end
	-- Most bounties end without a kill. Passing those on for long would fill the
	-- line, and new boards with it. Who paid is worth more.
	return not view.closed or contract.expires + (view.state == "paid" and 7 or 1) * DAY > now
end

-- Who is wanted right now. names: open bounties; hunts: also those with a kill
-- that is not paid; hashes: by the stand-in for their GUID. Kept until something
-- changes, because every mouseover asks.
local wanted, wantedVersion, wantedUntil

local function addId(map, key, id)
	local list = map[key]
	if not list then
		list = {}
		map[key] = list
	end
	list[#list + 1] = id
end

function Ledger:Wanted()
	local now = Compat.Now()
	if wanted and wantedVersion == self.version and now < wantedUntil then
		return wanted
	end
	wanted, wantedVersion, wantedUntil = { names = {}, hunts = {}, hashes = {} }, self.version, now + 30
	for id in pairs(self.contracts) do
		local view = self:View(id, now)
		if view.active then
			addId(wanted.names, Compat.Key(view.target), id)
		end
		if view.huntable then
			addId(wanted.hunts, Compat.Key(view.target), id)
			if view.contract.ghash ~= "" then
				addId(wanted.hashes, view.contract.ghash, id)
			end
		end
	end
	return wanted
end

-- What the bounties with these ids come to.
function Ledger:RewardOf(ids)
	local total = 0
	for _, id in ipairs(ids) do
		local view = self:View(id)
		total = total + (view and view.total or 0)
	end
	return total
end

-- Ids of the open bounties on this player, or nil. The name decides. Anybody can copy
-- the stand-in, so it only helps when the game hides the name.
function Ledger:BountiesOn(name)
	return self:Wanted().names[Compat.Key(name)]
end

-- The same for a kill.
function Ledger:HuntsOn(name, guid)
	local list = self:Wanted()
	if name then
		return list.hunts[Compat.Key(name)]
	end
	return guid and list.hashes[Compat.GuidHash(guid)] or nil
end
