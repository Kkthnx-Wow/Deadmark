-- Deadmark: Core/Contracts.lua
-- Author: Josh "Kkthnx" Russell
--
-- What the player can do with a contract. Every action returns true, or nil and
-- the reason in the player's words. Post also returns the new id.
local _, ns = ...
local L, Ledger, Compat, Codec = ns.L, ns.Ledger, ns.Compat, ns.Codec

local ipairs, pairs, strtrim = ipairs, pairs, strtrim
local math_max, math_min, table_sort = math.max, math.min, table.sort

local Contracts = {}
ns.Contracts = Contracts

local MAX_RECORD = 245 -- bytes; the rest of a message is its header

local function isMe(name)
	return name ~= nil and Ledger.Same(name, ns.me)
end
Contracts.IsMe = isMe

local function done(rec, why)
	if rec then
		return true
	end
	return nil, why == "refused" and L["That is not possible with this contract."] or L["The contract is not on your board any more."]
end

-- The last byte of a cut note must not split a letter.
local function cut(text, bytes)
	if #text <= bytes then
		return text
	end
	while bytes > 0 and text:byte(bytes + 1) >= 128 and text:byte(bytes + 1) < 192 do
		bytes = bytes - 1
	end
	return text:sub(1, bytes)
end

-- The part of the player in a contract. killed: with a kill nobody turned down.
-- owes: what they still have to pay once there is a kill. Until the poster has
-- picked one of several hunters, only the poster can pay.
function Contracts:Role(view)
	local role = { poster = isMe(view.poster), hunter = false, payer = nil }
	for _, payer in ipairs(view.payers) do
		if isMe(payer.name) then
			role.payer = payer
			role.owes = not payer.settled and not payer.saysPaid and (role.poster or not view.rivals) and payer.owes or nil
		end
	end
	for _, kill in ipairs(view.kills) do
		if isMe(kill.rec.author) then
			role.kill = kill
			role.killed = not kill.rejected
		end
	end
	role.hunter = view.claim ~= nil and isMe(view.claim.author) or role.kill ~= nil
	role.holdsClaim = view.claim ~= nil and isMe(view.claim.author)
	-- A kill under somebody else's claim, and that claim is over: the next kill may
	-- take its place.
	if role.killed and role.kill.blocked and not role.kill.paid and (role.holdsClaim or not view.claim) then
		role.again = true
		role.killed = not role.holdsClaim
	end
	return role
end

function Contracts:Involved(view)
	local role = self:Role(view)
	return role.payer ~= nil or role.hunter
end

local function tooMuch()
	return L["One player can put up to %d gold on a bounty."]:format(Ledger.MAX_REWARD / 10000)
end

-- Where players have surnames, a first name alone fits nobody.
function Contracts.IsHalf(name)
	return ns.me:find(" ", 1, true) ~= nil and not name:find(" ", 1, true)
end

-- Our open bounty on this player, if there is one.
function Contracts:OwnBountyOn(target)
	for _, id in ipairs(Ledger:BountiesOn(target) or {}) do
		local view = Ledger:View(id)
		if view and view.active and isMe(view.poster) then
			return view
		end
	end
end

function Contracts:Post(target, copper, hours, cond, note, ghash)
	local now = Compat.Now()
	target = Compat.TypedName(target or "")
	-- Spelled as the game does, once we met them.
	local face = ns.Faces:Find(target)
	target = face and face.name or target
	if #target < 2 or #target > 60 or target:find("[%c|;%%]") or Contracts.IsHalf(target) then
		return nil, L["Enter the full name of a player."]
	end
	if isMe(target) then
		return nil, L["You cannot put a bounty on yourself."]
	end
	if copper <= 0 then
		return nil, L["Enter a reward."]
	end
	if copper > Ledger.MAX_REWARD then
		return nil, tooMuch()
	end
	if self:OwnBountyOn(target) then
		return nil, L["You already have a bounty on this player. Add gold to that one."]
	end
	if not Ledger:ClearRoom(ns.me, now) then
		return nil, L["You can have %d open bounties at once."]:format(Ledger.MAX_ACTIVE)
	end
	note = strtrim(((note or ""):gsub("[|%c]", " ")))
	local fields = {
		created = now,
		target = target,
		reward = copper,
		expires = now + hours * 3600,
		cond = cond,
		off = 0,
		ghash = ghash or "",
		note = cut(note, Ledger.NOTE_BYTES),
	}
	local id = Ledger.MakeId(ns.me, now)
	if Ledger:Contract(id) then
		return nil, L["You just posted a bounty. Wait a second and try again."]
	end
	-- Everything has to fit into one message; the note gives way.
	local size = #Codec.Encode({ t = "C", id = id, author = ns.me, rev = 9999, ts = now, created = now, target = target, reward = Ledger.MAX_REWARD, expires = now, cond = cond, off = 0, ghash = fields.ghash, note = fields.note })
	if size > MAX_RECORD then
		fields.note = cut(fields.note, math_max(0, #fields.note - (size - MAX_RECORD)))
	end
	local ok, why = done(Ledger:Write("C", id, fields, now))
	return ok, why, id
end

local function contractFields(contract)
	local fields = {}
	local schema = Codec.SCHEMA.C
	for i = 1, #schema, 2 do
		fields[schema[i]] = contract[schema[i]]
	end
	return fields
end

function Contracts:Cancel(id)
	local now = Compat.Now()
	local view = Ledger:View(id, now)
	if not view or not isMe(view.poster) or not view.active then
		return nil, L["Only an open bounty can be cancelled."]
	elseif not ns.Net:HasCaughtUp() then
		-- Or we would cancel what somebody has killed while we were away.
		return nil, L["Your board is still catching up. Try again in a minute."]
	end
	local fields = contractFields(view.contract)
	fields.off = 1
	return done(Ledger:Write("C", id, fields, now))
end

-- Adds gold: to our own bounty, or as a pledge on somebody else's.
function Contracts:AddGold(id, copper)
	local now = Compat.Now()
	local view = Ledger:View(id, now)
	if not view or not view.active then
		return nil, L["This bounty is not open any more."]
	end
	if copper <= 0 then
		return nil, L["Enter an amount."]
	end
	local role = self:Role(view)
	if isMe(view.target) then
		return nil, L["This bounty is on you."]
	elseif role.holdsClaim then
		return nil, L["You are hunting this one. Give up the claim first."]
	elseif role.killed then
		-- Nobody hunts and pays at once: the pledge would never count.
		return nil, L["You reported a kill for this bounty, so you cannot add gold."]
	end
	local owes = (role.payer and role.payer.owes or 0) + copper
	if owes > Ledger.MAX_REWARD then
		return nil, tooMuch()
	end
	if role.poster then
		local fields = contractFields(view.contract)
		fields.reward = owes
		return done(Ledger:Write("C", id, fields, now))
	end
	return done(Ledger:Write("P", id, { amount = owes, off = 0 }, now))
end

function Contracts:Unpledge(id)
	local now = Compat.Now()
	local view = Ledger:View(id, now)
	local role = view and self:Role(view)
	if not role or role.poster or not role.payer or view.state ~= "open" then
		return nil, L["A pledge can only be taken back while nobody hunts the target."]
	end
	for _, kill in ipairs(view.kills) do
		if not kill.rejected then
			return nil, L["A kill was reported. Your pledge stays until the poster has decided."]
		end
	end
	return done(Ledger:Write("P", id, { amount = role.payer.owes, off = 1 }, now))
end

local function heldADay()
	return L["You have held this claim for a day. Wait an hour, so that others get a chance."]
end

function Contracts:Claim(id)
	local now = Compat.Now()
	local view = Ledger:View(id, now)
	if not view or not view.active then
		return nil, L["This bounty is not open any more."]
	end
	local role = self:Role(view)
	if isMe(view.target) then
		return nil, L["This bounty is on you."]
	elseif role.payer then
		return nil, L["You pay for this bounty, so you cannot hunt it."]
	end
	if view.claim and not role.holdsClaim then
		return nil, L["%s holds the claim."]:format(view.claim.author)
	end
	-- A renewal keeps its place in the line, a new claim starts now.
	local since = role.holdsClaim and view.claim.since or now
	local may, why = Ledger:MayHold(id, ns.me, now, since, now)
	if not may then
		return nil, why == "many" and L["You can hunt %d bounties at once. Give one up first."]:format(Ledger.MAX_HUNTS) or heldADay()
	end
	-- The last renewal stops with the day.
	local ends = math_min(now + Ledger.CLAIM_TIME, Ledger:DayEnds(id, ns.me, since))
	if ends <= now then
		return nil, heldADay()
	end
	return done(Ledger:Write("L", id, { since = since, ends = ends, off = 0 }, now))
end

function Contracts:Release(id)
	local now = Compat.Now()
	local view = Ledger:View(id, now)
	if not view or not self:Role(view).holdsClaim then
		return nil, L["You do not hold this claim."]
	elseif self:Role(view).killed then
		return nil, L["Your kill is recorded. The claim protects it."]
	end
	return done(Ledger:Write("L", id, { since = view.claim.since, ends = now, off = 1 }, now))
end

-- how: RECORDED when the game reported the kill, SAID by the player.
function Contracts:SubmitKill(id, how, at, flags, map, x, y)
	local now = Compat.Now()
	local view = Ledger:View(id, now)
	if not view or not view.huntable then
		return nil, L["This bounty is not open any more."]
	end
	local role = self:Role(view)
	if role.payer then
		return nil, L["You pay for this bounty, so you cannot hunt it."]
	end
	if how == Ledger.SAID and role.killed then
		return nil, L["Your kill is recorded already."]
	elseif view.claim and not role.holdsClaim and how == Ledger.SAID then
		return nil, L["%s holds the claim."]:format(view.claim.author)
	end
	if not Ledger.Meets(view.contract.cond, flags) then
		return nil, L["The kill does not meet the conditions of this bounty."]
	end
	return done(Ledger:Write("K", id, { at = at, how = how, flags = flags, map = map or 0, x = x or 0, y = y or 0 }, now))
end

-- at: the time of the kill, so that a later one needs its own witness.
function Contracts:Witness(id, hunter, how, at)
	return done(Ledger:Write("W", id, { about = hunter, how = how, at = at }, Compat.Now()))
end

-- via: "t" seen in a trade, "m" seen in the mail, "h" by hand.
function Contracts:RecordPaid(id, hunter, copper, via)
	return done(Ledger:Write("S", id, { about = hunter, amount = copper, via = via }, Compat.Now()))
end

function Contracts:RecordReceived(id, payer, copper, via)
	return done(Ledger:Write("R", id, { about = payer, amount = copper, via = via }, Compat.Now()))
end

-- A hunter complains about late payment, a payer about a kill they doubt.
function Contracts:CanDispute(view)
	local role = self:Role(view)
	if not view.kill or view.closed then
		return false
	end
	for _, rec in ipairs(view.disputes) do
		if isMe(rec.author) and (isMe(view.hunter) or Ledger.Same(rec.about, view.hunter)) then
			return false
		end
	end
	if isMe(view.hunter) then
		return view.overdue
	end
	return role.payer ~= nil and not role.payer.saysPaid
end

function Contracts:Dispute(id)
	local view = Ledger:View(id)
	if not view or not self:CanDispute(view) then
		return nil, L["You cannot raise a dispute now. A hunter can raise one two days after the kill."]
	end
	local about = view.hunter
	if isMe(view.hunter) then
		for _, payer in ipairs(view.payers) do
			if not payer.settled then
				about = payer.name
				break
			end
		end
	end
	-- A second kill turned down says that this hunter does not tell the truth.
	local before = Ledger:Own("D", id, about)
	local off = isMe(view.poster) and before and before.at ~= view.kill.rec.at and 2 or 0
	return done(Ledger:Write("D", id, { about = about, off = off, at = view.kill.rec.at }, Compat.Now()))
end

function Contracts:WithdrawDispute(id, about)
	local view = Ledger:View(id)
	for _, rec in ipairs(view and view.disputes or {}) do
		if isMe(rec.author) and (not about or Ledger.Same(rec.about, about)) then
			return done(Ledger:Write("D", id, { about = rec.about, off = 1, at = rec.at }, Compat.Now()))
		end
	end
	return nil, L["You have no dispute here."]
end

-- The kills this player could pay for. Several can say they made it, and the
-- poster picks one by paying; everybody else pays whom the poster picked.
function Contracts:Payable(view)
	local role, out = self:Role(view), {}
	if view.state == "paid" or not role.payer or role.payer.saysPaid then
		return out
	elseif view.state == "cancelled" then
		-- Made before the cancel, but the poster heard of it too late.
		for _, kill in ipairs(role.poster and view.rivals or {}) do
			if kill.rec.at <= view.contract.ts then
				out[#out + 1] = kill
			end
		end
		return out
	elseif not role.poster and view.rivals then
		return out -- the poster has not picked yet, and nobody should pay twice
	end
	out[1] = view.kill
	if role.poster then
		for _, kill in ipairs(view.rivals or {}) do
			out[#out + 1] = kill
		end
	end
	return out
end

function Contracts:PayableTo(view, hunter)
	for _, kill in ipairs(self:Payable(view)) do
		if Ledger.Same(kill.rec.author, hunter) then
			return kill
		end
	end
end

-- What the player still owes to or gets from somebody, oldest first. sure:
-- nobody else is in the running, so gold between the two can only mean this.
function Contracts:Debts(toMe, partner)
	local out = {}
	local function add(view, kill, payer)
		local sure = kill == view.kill and (kill.paid or not view.rivals)
		out[#out + 1] = { id = view.id, amount = payer.owes, at = kill.rec.at, sure = sure, settled = payer.settled }
	end
	for _, view in ipairs(Ledger:Views()) do
		if toMe and #view.kills > 0 and view.state ~= "paid" then
			local role = self:Role(view)
			local mine = role.killed and role.kill == view.kill
			for i, payer in ipairs(view.payers) do
				if Ledger.Same(payer.name, partner) and (mine and not payer.settled or i == 1 and role.killed and not mine and not (view.kill and view.kill.paid)) then
					add(view, role.kill, payer)
				end
			end
		elseif not toMe and #view.kills > 0 and view.state ~= "cancelled" then
			local kill = self:PayableTo(view, partner)
			if kill then
				-- Manual confirmation remains available for a receipt-only
				-- payment. A new trade must go to an outstanding debt.
				local payer = self:Role(view).payer
				if not payer.settled then
					add(view, kill, payer)
				end
			end
		end
	end
	table_sort(out, function(a, b)
		if a.at ~= b.at then
			return a.at < b.at
		end
		return a.id < b.id
	end)
	return out
end

-- Our mail came back. What we wrote about it stays with the others, but for us
-- the reward is open again, and paying anew replaces it.
function Contracts:MarkReturned(id, hunter)
	local entry = Ledger.contracts[id]
	for _, rec in pairs(entry and entry.records or {}) do
		local first = rec.about and rec.about:match("^%S+")
		if rec.t == "S" and rec.via ~= "t" and isMe(rec.author) and (Ledger.Same(rec.about, hunter) or Ledger.Same(first, hunter)) then
			rec.returned = true
			Ledger:Touch(id)
			return true
		end
	end
	return false
end
