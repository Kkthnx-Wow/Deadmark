-- Deadmark: Core/Net.lua
-- Author: Josh "Kkthnx" Russell
--
-- Keeps the boards of all players alike. What travels: single records when
-- something happens, a digest now and then to find what is missing, sightings,
-- what players look like, and what those with a part in a contract say about the
-- order of things. See docs/design.md for the trust rules.
local _, ns = ...
local Codec, Ledger, Compat, Bus = ns.Codec, ns.Ledger, ns.Compat, ns.Bus

local GetTime, GetChannelName = GetTime, GetChannelName
local IsInGuild, IsInGroup, IsInRaid = IsInGuild, IsInGroup, IsInRaid
local C_ChatInfo, LE_PARTY_CATEGORY_HOME = C_ChatInfo, LE_PARTY_CATEGORY_HOME
local ERR_CHAT_PLAYER_NOT_FOUND_S, ChatFrameUtil = ERR_CHAT_PLAYER_NOT_FOUND_S, ChatFrameUtil
local _G = _G
local ipairs, pairs, next, type, tonumber, wipe = ipairs, pairs, next, type, tonumber, wipe
local math, table, math_min, math_max = math, table, math.min, math.max

local Net = {}
ns.Net = Net

local PREFIX, CHANNEL, VERSION = "Deadmark", "DeadmarkNet", "1"
local MAX_HOPS, BUCKETS = 3, 30
-- The server drops messages without a word, and the next digest can be a quarter
-- of an hour away. What is judged by when it arrives goes out again before that.
local AGAIN = { 30, 180 }
local ORDER = { C = 1, P = 2, L = 3, K = 4, W = 5, S = 6, R = 7, D = 8 }

Net.bridges = {} -- saved: people reached outside our channel, name = last heard
Net.stats = { attempts = 0, sent = 0, throttled = 0, failed = 0, locked = 0, received = 0, refused = 0 }

local heard = {} -- name = { at, tokens, last, and what within() counts }
local whispered = {} -- name = when we last whispered, to hide the game's error
local gone = {} -- name = when the game said they are offline; they can be back without a word
local asked, answered, relays = {}, {}, {}
local relayed = {} -- record = when we last passed it on
local ONLINE = 900 -- heard from in the last quarter of an hour
local TRANSFER_PAUSE = 180 -- between two greetings because of a new layer
local questions, tries, triesCount = {}, {}, 0
local onChannel = {}

-- Sending

local function groupRoute()
	if IsInRaid(LE_PARTY_CATEGORY_HOME) then
		return "RAID"
	elseif IsInGroup(LE_PARTY_CATEGORY_HOME) then
		return "PARTY"
	end
end

local joining = true -- the channel is not there yet, right after login

local function send(message, route, target)
	if C_ChatInfo.InChatMessagingLockdown() then
		return ns.Wire.LOCKED
	end
	if route == "CHANNEL" then
		local number = GetChannelName(CHANNEL)
		if not number or number == 0 then
			return joining and ns.Wire.WAIT or nil
		end
		target = number
	elseif route == "GUILD" then
		if not IsInGuild() then
			return nil
		end
	elseif route == "GROUP" then
		route = groupRoute()
		if not route then
			return nil
		end
	elseif route == "WHISPER" then
		if Ledger.ignored[Compat.Key(target)] then
			return nil
		end
		-- Before the game answers: its line about somebody offline comes for a refused one too.
		whispered[Compat.Key(target)] = GetTime()
	end
	local stats = Net.stats
	stats.attempts = stats.attempts + 1
	local result = C_ChatInfo.SendAddonMessage(PREFIX, message, route, target)
	if result == 0 then
		stats.sent = stats.sent + 1
	elseif result == 3 or result == 8 then
		stats.throttled = stats.throttled + 1
	elseif result == ns.Wire.LOCKED then
		stats.locked = stats.locked + 1
	else
		stats.failed = stats.failed + 1
		stats.lastError = result
		if route == "WHISPER" and result == 12 then
			gone[Compat.Key(target)] = GetTime()
		end
	end
	return result
end

local wire = ns.Wire.New(send)

function Net:QueueStats()
	return wire.size, wire.dropped, GetChannelName(CHANNEL) or 0
end

local function everywhere(priority, message, key, except)
	for _, route in ipairs({ "CHANNEL", "GUILD", "GROUP" }) do
		if route ~= except then
			wire:Push(priority, message, route, nil, key)
		end
	end
end

-- What a player who catches up still gets from us, in small portions: all at once it
-- would overflow the queue. Records go before lists, so a board fills at once.
local MAX_WIRE, MAX_OWED = 24, 600
local owed, owedTo, feeding = {}, {}, false

local onlineSince, servedOut

local function feed()
	feeding = false
	local waiting = {}
	while #wire.queues[3] < MAX_WIRE and owedTo[1] do
		local key = table.remove(owedTo, 1)
		local debt = owed[key]
		local online = onlineSince(debt.name, ONLINE)
		if online and debt.records[1] and servedOut(key) then
			-- Had their share for now; the rest follows later.
			waiting[#waiting + 1] = key
		elseif online and (debt.records[1] or debt.lists[1]) then
			local job = table.remove(debt.records, 1) or table.remove(debt.lists, 1)
			local resume = job()
			if resume then
				table.insert(debt.records, 1, resume)
			end
			owedTo[#owedTo + 1] = key
		else
			owed[key] = nil
		end
	end
	for _, key in ipairs(waiting) do
		owedTo[#owedTo + 1] = key
	end
	if owedTo[1] then
		feeding = true
		Bus:After(2, feed)
	end
end

-- mark: of something that need not wait here twice.
local function owe(name, kind, job, mark)
	local key = Compat.Key(name)
	local debt = owed[key]
	if not debt then
		debt = { name = name, records = {}, lists = {}, marks = {} }
		owed[key] = debt
		owedTo[#owedTo + 1] = key
	end
	if #debt[kind] < MAX_OWED and not (mark and debt.marks[mark]) then
		if mark then
			debt.marks[mark] = true
		end
		table.insert(debt[kind], job)
	end
	if not feeding then
		feeding = true
		Bus:After(0, feed)
	end
end

function onlineSince(name, seconds)
	local peer = heard[Compat.Key(name)]
	return peer ~= nil and not gone[Compat.Key(name)] and GetTime() - peer.at < seconds
end

local function revKey(rec)
	return rec.id .. ";" .. Ledger.RecordKey(rec) .. ";" .. rec.rev
end

local function packRecord(op, rec, hop)
	local message = VERSION .. op .. ";" .. hop .. ";" .. Codec.Encode(rec)
	return #message <= 255 and message or nil
end

-- Keep one way back to a participant after the group breaks up. Only a
-- previous conversation outside our channel qualifies for the longer window.
local CONTACT_AGE = 86400
local function contact(view, rec)
	if rec.t == "S" or rec.t == "R" or rec.t == "D" then
		return rec.about
	elseif rec.t == "C" then
		return view.claim and view.claim.author
	elseif not view.hearsay and (rec.t == "K" or rec.t == "L" or rec.t == "P") then
		return view.poster
	end
end

local function canRetry(name)
	if not name or Ledger.Same(name, ns.me) then
		return false
	end
	local key, last = Compat.Key(name), Net.bridges[name]
	return not Ledger.ignored[key] and not onChannel[key] and not gone[key]
		and (onlineSince(name, ONLINE) or last and Compat.Now() - last < CONTACT_AGE)
end

-- A record of ours: to everybody near, and straight to those in the contract.
function Net:Publish(rec)
	local message = packRecord("R", rec, 0)
	if not message then
		return
	end
	local recordKey = Ledger.RecordKey(rec)
	local key = rec.id .. recordKey
	everywhere(1, message, key)
	local judged = rec.t == "K" or rec.t == "L" or rec.t == "P" or rec.t == "C" and rec.off == 1
	local view = Ledger:View(rec.id)
	local target = contact(view, rec)
	local retry = canRetry(target)
	for _, wait in ipairs((judged or retry) and AGAIN or {}) do
		Bus:After(wait, function()
			local entry = Ledger.contracts[rec.id]
			if entry and entry.records[recordKey] == rec then
				if judged then
					everywhere(2, message, key)
				end
				if retry and canRetry(target) and contact(Ledger:View(rec.id), rec) == target then
					wire:Push(2, message, "WHISPER", target, key)
				end
			end
		end)
	end
	local names = {}
	names[view.poster] = true
	for _, payer in ipairs(view.payers) do
		names[payer.name] = true
	end
	for _, kill in ipairs(view.kills) do
		names[kill.rec.author] = true
	end
	if view.claim then
		names[view.claim.author] = true
	end
	-- Other realms never hear our channel; a few people there pass it on.
	local far = 0
	for name in pairs(self.bridges) do
		if far < 3 and onlineSince(name, ONLINE) and not onChannel[Compat.Key(name)] then
			names[name] = true
			far = far + 1
		end
	end
	if retry then
		names[target] = true
	end
	for name in pairs(names) do
		if not Ledger.Same(name, ns.me) and (onlineSince(name, ONLINE) or retry and name == target) then
			wire:Push(1, message, "WHISPER", name, key)
		end
	end
end

function Net:SendSighting(fields)
	local message = VERSION .. "S;0;" .. fields
	if #message <= 255 then
		-- One that still waits is out of date; the new one takes its place.
		everywhere(2, message, "seen" .. fields:match("^[^;]*"))
	end
end

function Net:SendFace(fields)
	local message = VERSION .. "F;0;" .. fields
	if #message <= 255 then
		everywhere(2, message)
	end
end

-- names: ";name;name"
function Net:AskFaces(names)
	everywhere(3, VERSION .. "Q" .. names)
end

-- What somebody with a part in a contract says about when things reached them.
-- Ledger:Word says whose word counts for what.
local function wordLines(id, asked)
	local lines = {}
	for _, word in ipairs(Ledger:MyWord(id, asked)) do
		local line = VERSION .. "T;" .. id .. ";" .. word.t .. ";" .. Codec.Escape(word.about) .. ";" .. Codec.ToBase36(word.at) .. ";" .. word.place .. ";" .. (word.sure and 1 or 0)
		if #line <= 255 then
			lines[#lines + 1] = { line, id .. word.t .. Compat.Key(word.about) }
		end
	end
	return lines
end

-- The poster tells everybody the order of the kills once it has settled, and a
-- hunter which pledge they did not know of.
local told, telling = {}, {}
function Net:TellWord(id)
	if telling[id] then
		return
	end
	telling[id] = true
	Bus:After(told[id] and 120 or 10, function()
		telling[id] = nil
		local lines, all = wordLines(id), {}
		for i, line in ipairs(lines) do
			all[i] = line[1]
		end
		local text = table.concat(all, "\n")
		if text ~= "" and told[id] ~= text then
			told[id] = text
			local function say()
				for _, line in ipairs(told[id] == text and lines or {}) do
					everywhere(2, line[1], "word" .. line[2])
				end
			end
			say()
			Bus:After(180, say)
		end
	end)
end

-- Digests

-- Says in a hello and in a list that we understand "D". 0.1.4 passes over it.
local KNOWS_REST = "+"

-- Written as one letter or digit each, so all of them fit one message.
local function bucketOf(id)
	return Codec.ToBase36(Codec.Checksum(id) % BUCKETS)
end

local function digest(now)
	local sums = {}
	for i = 1, BUCKETS do
		sums[Codec.ToBase36(i - 1)] = 0
	end
	for id in pairs(Ledger.contracts) do
		if Ledger:IsShared(id, now) then
			local b = bucketOf(id)
			sums[b] = (sums[b] + Codec.Checksum(id .. ";" .. Ledger:Hash(id))) % 4294967291
		end
	end
	local out = {}
	for i = 1, BUCKETS do
		out[i] = Codec.ToBase36(sums[Codec.ToBase36(i - 1)])
	end
	return out
end

-- The first hello hashes every contract, so that is done before, a few a frame.
local function warm(ids, from)
	for i = from, math_min(from + 19, #ids) do
		if Ledger.contracts[ids[i]] then
			Ledger:Hash(ids[i])
		end
	end
	if from + 20 <= #ids then
		Bus:After(0, function()
			warm(ids, from + 20)
		end)
	end
end

function Net:Hello(route, target)
	wire:Push(2, VERSION .. "H;" .. table.concat(digest(Compat.Now()), ",") .. ";" .. KNOWS_REST, route, target, "hello")
end

-- Lists what we have in the buckets that differ. wantsBack asks for the same.
-- "id.hash", or "id!hash" for our own, which is worth asking for in any case.
local function sendList(name, buckets, wantsBack)
	local now, wantedBuckets, items = Compat.Now(), {}, {}
	local peer = heard[Compat.Key(name)]
	peer.listed = {}
	for b in buckets:gmatch(".") do
		wantedBuckets[b] = true
	end
	for id, entry in pairs(Ledger.contracts) do
		if wantedBuckets[bucketOf(id)] and Ledger:IsShared(id, now) then
			peer.listed[id] = true
			items[#items + 1] = id .. (Ledger.Same(entry.records.C.author, ns.me) and "!" or ".") .. Codec.ToBase36(Ledger:Hash(id))
		end
	end
	table.sort(items)
	local function later(line)
		owe(name, "lists", function()
			wire:Push(3, line, "WHISPER", name)
		end)
	end
	local line = VERSION .. "K;" .. (wantsBack and "1" or "0") .. ";" .. buckets .. ";" .. KNOWS_REST
	for _, item in ipairs(items) do
		if #line + #item + 1 > 255 then
			later(line)
			line = VERSION .. "K;0;" .. buckets:sub(1, 1)
		end
		line = line .. ";" .. item
	end
	later(line)
end

local ASK_BATCH, ASK_LIMIT, SERVE_LIMIT, RELAY_LIMIT, DOUBT_LIMIT, LIMIT_TIME = 20, 40, 400, 60, 100, 600
local MAX_TRIES = 3000
-- The last part of a question that is only about the other's own records. It is
-- no id, so 0.1.4 passes over it and sends the whole contract.
local OWN = "."

-- Counts what we do for one player, so that nobody keeps us busy.
local function within(peer, field, limit)
	local now = GetTime()
	if not peer[field] or now - peer[field .. "At"] > LIMIT_TIME then
		peer[field], peer[field .. "At"] = 0, now
	end
	peer[field] = peer[field] + 1
	return peer[field] <= limit
end

function servedOut(key)
	local peer = heard[key]
	return peer.served ~= nil and peer.served >= SERVE_LIMIT and GetTime() - peer.servedAt <= LIMIT_TIME
end

-- Asks a player for contracts, many in one message. own: only for what they
-- wrote themselves, which is all it takes to confirm hearsay.
local function ask(name, id, wait, own)
	local key = Compat.Key(name)
	local now, mark = GetTime(), key .. id .. (own and OWN or "")
	for _, before in ipairs({ asked[key .. id] or false, asked[mark] or false }) do
		if before and now - before < (wait or 60) then
			return
		end
	end
	-- Before it is noted, or a list of made-up bounties fills the memory.
	if heard[key] and not within(heard[key], "wanted", ASK_LIMIT * ASK_BATCH) then
		return
	end
	asked[mark] = now
	local batch = own and key .. OWN or key
	local list = questions[batch]
	if list then
		list[#list + 1] = id
		return
	end
	list = { id }
	questions[batch] = list
	Bus:After(1, function()
		questions[batch] = nil
		local peer = heard[key]
		for from = 1, #list, ASK_BATCH do
			if peer and not within(peer, "asks", ASK_LIMIT) then
				return
			end
			wire:Push(2, VERSION .. "G;" .. table.concat(list, ";", from, math_min(#list, from + ASK_BATCH - 1)) .. (own and ";" .. OWN or ""), "WHISPER", name)
		end
	end)
end

-- What lists offered us. Several players offer nearly the same board, so a contract is
-- fetched from one of them, and from the next when nothing comes.
local WINDOW, REFILL, PATIENCE = 15, 5, 60
local wishes, pumping = {}, false -- id = { offers, of, hash, at, got }

local function hashOf(id)
	return Ledger.contracts[id] and Codec.ToBase36(Ledger:Hash(id))
end

-- Four digits for each record we have, so that only the others are sent.
local function shortSum(rec)
	return ("000" .. Codec.ToBase36(Codec.Checksum(Codec.Encode(rec)) % Codec.FOUR_DIGITS)):sub(-4)
end

local function sumsOf(id)
	local out = {}
	for _, rec in pairs(Ledger.contracts[id].records) do
		if #out < 40 then
			out[#out + 1] = shortSum(rec)
		end
	end
	return table.concat(out)
end

local function pump()
	pumping = false
	local now, load, rest = GetTime(), {}, {}
	for id, wish in pairs(wishes) do
		if wish.of then
			local peer, mine = heard[wish.of], hashOf(id)
			if mine == wish.hash or not peer or now - wish.at > 5 * PATIENCE or now - math_max(wish.at, not mine and peer.gaveAt or 0) > PATIENCE or wish.new and wish.got and now - wish.got > 5 then
				wish.of = nil
			elseif not mine then
				load[wish.of] = (load[wish.of] or 0) + 1
			end
		end
	end
	-- Asked again only when most of it is here, so that one question holds many.
	for key, n in pairs(load) do
		load[key] = n > REFILL and WINDOW or n
	end
	for id, wish in pairs(wishes) do
		if not wish.of then
			local mine, best, left, full = hashOf(id), nil, {}, false
			for _, offer in ipairs(wish.offers) do
				if not offer.used and offer.hash ~= mine and onlineSince(offer.name, ONLINE) then
					left[#left + 1] = offer
					if not mine and (load[offer.key] or 0) >= WINDOW then
						-- Busy. The next one may be free, and "own" is only their word.
						full = true
					elseif not best or offer.own or not best.own and (load[offer.key] or 0) < (load[best.key] or 0) then
						best = offer
					end
				end
			end
			wish.offers = left
			if not best and not full or now - wish.since > 1800 then
				wishes[id] = nil
			elseif best then
				best.used = true
				wish.of, wish.hash, wish.at, wish.got, wish.new = best.key, best.hash, now, nil, not mine
				if mine and heard[best.key].knowsRest then
					local part, lines = id .. ";" .. sumsOf(id), rest[best.name] or {}
					rest[best.name] = lines
					if lines[1] and #lines[#lines] + #part < 250 then
						lines[#lines] = lines[#lines] .. ";" .. part
					else
						lines[#lines + 1] = part
					end
				else
					load[best.key] = (load[best.key] or 0) + (mine and 0 or 1)
					ask(best.name, id, 600)
				end
			end
		end
	end
	for name, lines in pairs(rest) do
		for _, line in ipairs(lines) do
			if within(heard[Compat.Key(name)], "asks", ASK_LIMIT) then
				wire:Push(2, VERSION .. "D;" .. line, "WHISPER", name)
			end
		end
	end
	if next(wishes) then
		pumping = true
		Bus:After(2, pump)
	end
end

local function want(sender, id, hash, own)
	local key, wish = Compat.Key(sender), wishes[id] or { offers = {}, since = GetTime() }
	for _, offer in ipairs(wish.offers) do
		if offer.key == key then
			return -- one each, or one player could leave no room for the others
		end
	end
	if #wish.offers >= 5 or not within(heard[key], "offers", ASK_LIMIT * ASK_BATCH) then
		return
	end
	wishes[id] = wish
	table.insert(wish.offers, { name = sender, key = key, hash = hash, own = own })
	if not pumping then
		pumping = true
		Bus:After(1, pump)
	end
end

-- Somebody has news of this contract that did not get here yet.
function Net:IsBehind(id)
	local wish = wishes[id]
	return wish ~= nil and (wish.of ~= nil or wish.offers[1] ~= nil) and hashOf(id) ~= wish.hash
end

-- A bounty somebody linked in chat. Only after a click of the player.
function Net:Fetch(name, id)
	ask(name, id, 10)
end

-- Everybody who hears something about an author would ask them in the same
-- second. So all that comes up in a while goes into one question.
local doubts = {} -- author = records we only know from others
local function askLater(rec)
	local key = Compat.Key(rec.author)
	local list = doubts[key]
	if list then
		if #list < 100 then
			list[#list + 1] = rec
		end
		return
	end
	doubts[key] = { rec }
	Bus:After(5 + math.random() * 40, function()
		list, doubts[key] = doubts[key], nil
		local chance = 3 / math_max(3, Net:PeerCount())
		for _, one in ipairs(list) do
			local entry = Ledger.contracts[one.id]
			local current = entry and entry.records[Ledger.RecordKey(one)]
			-- A newer relay is a hint; the direct copy stays until the author answers.
			-- Anybody can make one up, so without a part in the contract only a few ask.
			local hint = current and current.direct and current.rev < one.rev
			if current == one or hint and (ns.Contracts:Involved(Ledger:View(one.id)) or math.random() < chance) then
				ask(one.author, one.id, 600, true)
			end
		end
	end)
end

-- Asks the authors themselves about what we only know from others.
function Net:Verify(id)
	local entry = Ledger.contracts[id]
	for _, rec in pairs(entry and entry.records or {}) do
		if not rec.direct and not Ledger.Same(rec.author, ns.me) then
			ask(rec.author, id, 600, true)
		end
	end
end

-- The same for everybody who is online, a few authors at a time, each with all
-- there is to ask them.
local function verifySome()
	local now, chosen, n, words = GetTime(), {}, 0, 0
	for id, entry in pairs(Ledger.contracts) do
		for name in pairs(Ledger:WordWanted(id)) do
			local tag = "word" .. Compat.Key(name) .. ";" .. id
			if words < 20 and onlineSince(name, ONLINE) and (tries[tag] or 0) < 3 and not (asked[tag] and GetTime() - asked[tag] < 600) then
				triesCount = triesCount + (tries[tag] and 0 or 1)
				tries[tag], asked[tag] = (tries[tag] or 0) + 1, GetTime()
				wire:Push(3, VERSION .. "W;" .. id, "WHISPER", name, tag)
				words = words + 1
			end
		end
		for _, rec in pairs(entry.records) do
			if not rec.direct and onlineSince(rec.author, ONLINE) then
				local key = Compat.Key(rec.author)
				if (chosen[key] or n < 8) and now - (asked[key .. id .. OWN] or -ONLINE) >= ONLINE then
					n = n + (chosen[key] and 0 or 1)
					chosen[key] = true
					ask(rec.author, id, nil, true)
				end
			end
		end
	end
end

-- Receiving

local handlers = {}

local function relay(sender, rec, route, hop)
	if hop >= MAX_HOPS then
		return
	end
	-- A record that changes all the time goes on once a minute, as it is then.
	local key = rec.id .. Ledger.RecordKey(rec)
	local waiting = relays[key]
	if waiting then
		waiting.rec, waiting.hop, waiting.routes = rec, hop, { [route] = true }
		return
	end
	if not within(heard[Compat.Key(sender)], "relayed", RELAY_LIMIT) then
		return
	end
	local rest = (relayed[key] or -60) + 60 - GetTime()
	relays[key] = { rec = rec, hop = hop, routes = { [route] = true } }
	Bus:After(math_max(0, rest) + 2 + math.random() * 6, function()
		local item = relays[key]
		local done = item.routes
		relays[key], relayed[key] = nil, GetTime()
		local entry = Ledger.contracts[item.rec.id]
		local current = entry and entry.records[Ledger.RecordKey(item.rec)]
		-- As it is now: a newer one may have come in an answer meanwhile.
		local message = current and packRecord("R", current, item.hop + 1)
		if not message then
			return
		end
		for _, out in ipairs({ "CHANNEL", "GUILD", "GROUP" }) do
			if not done[out] then
				wire:Push(2, message, out, nil, key)
			end
		end
	end)
end

local function hopOf(parts)
	return (parts[2] or ""):find("^[0-3]$") and tonumber(parts[2]) or nil
end

local function receive(sender, route, parts, live)
	local hop = hopOf(parts)
	local rec = hop and Codec.Decode(parts, 3)
	if not rec then
		Net.stats.refused = Net.stats.refused + 1
		return
	end
	if Ledger.Same(rec.author, ns.me) then
		-- Nobody tells us what we did, but after a crash it can be a reminder.
		Ledger:Found(rec, Compat.Now(), sender)
		return
	end
	local waiting = relays[rec.id .. Ledger.RecordKey(rec)]
	if waiting and Codec.Encode(waiting.rec) == Codec.Encode(rec) then
		waiting.routes[route] = true
	end
	local direct = Ledger.Same(rec.author, sender)
	local result = Ledger:Accept(rec, direct, Compat.Now(), sender)
	if result == "new" and live then
		relay(sender, rec, route, hop)
	elseif result == "unknown" then
		ask(sender, rec.id)
	elseif result == "refused" then
		Net.stats.refused = Net.stats.refused + 1
	end
	if not direct and (result == "new" or result == "hearsay") and (onlineSince(rec.author, ONLINE) or ns.Contracts:Involved(Ledger:View(rec.id))) then
		if within(heard[Compat.Key(sender)], "doubts", DOUBT_LIMIT) then
			askLater(rec)
		end
	end
end

function handlers.R(sender, route, parts)
	receive(sender, route, parts, true)
end

function handlers.B(sender, route, parts)
	local key, wish = Compat.Key(sender), wishes[parts[4]]
	heard[key].gaveAt = GetTime()
	if wish and wish.of == key then
		wish.got = GetTime()
	end
	receive(sender, route, parts, false)
end

-- Passes sightings and looks on between channel, guild and group: once for each name
-- and minute, after a wait, and not where somebody else was faster.
local NOTES, NOTE_PAUSE = 60, 60
local notes = {} -- op and name = { at, routes that have it }

local function note(op, sender, route, parts, take)
	local hop = hopOf(parts)
	if not hop or route ~= "WHISPER" and not within(heard[Compat.Key(sender)], "notes", NOTES) then
		return
	end
	local key = op .. Compat.Key(Codec.Unescape(parts[3] or ""))
	local known = notes[key]
	if known then
		known[route] = true
	end
	if not take(sender, parts) or hop > 0 or route ~= "CHANNEL" and route ~= "GUILD" then
		return
	end
	if known and GetTime() - known.at < NOTE_PAUSE then
		return
	end
	known = { at = GetTime(), [route] = true }
	notes[key] = known
	local other = route == "CHANNEL" and "GUILD" or "CHANNEL"
	local text = VERSION .. op .. ";1;" .. table.concat(parts, ";", 3)
	Bus:After(2 + math.random() * 6, function()
		if notes[key] == known and not known[other] then
			wire:Push(3, text, other)
		end
	end)
end

function handlers.S(sender, route, parts)
	if route == "WHISPER" then
		return -- a sighting is for everybody
	end
	note("S", sender, route, parts, function(...)
		return ns.Sightings:Receive(...)
	end)
end

function handlers.F(sender, route, parts)
	note("F", sender, route, parts, function(...)
		return ns.Faces:Receive(...)
	end)
end

function handlers.Q(_, route, parts)
	table.remove(parts, 1)
	if route ~= "WHISPER" then
		ns.Faces:Heard(parts)
	end
	ns.Faces:Answer(parts)
end

function handlers.H(sender, route, parts)
	local key = Compat.Key(sender)
	heard[key].knowsRest = parts[3] == KNOWS_REST
	if answered[key] and GetTime() - answered[key] < 600 then
		return
	end
	-- The same hello comes through the channel, the guild and the group. One roll
	-- for all of them, or a guild would answer three times as often.
	local peer = heard[key]
	if route ~= "WHISPER" then
		if peer.rolledAt and GetTime() - peer.rolledAt < 30 then
			return
		end
		peer.rolledAt = GetTime()
	end
	-- With many players on, a few answers are enough.
	local peers = 0
	for name in pairs(heard) do
		if onlineSince(name, 1800) then
			peers = peers + 1
		end
	end
	if route ~= "WHISPER" and math.random() > 3 / math_max(3, peers) then
		return
	end
	-- Only now, because it goes through the whole board.
	local mine, differ, i = digest(Compat.Now()), "", 0
	for sum in (parts[2] or ""):gmatch("[^,]+") do
		i = i + 1
		if mine[i] and mine[i] ~= sum then
			differ = differ .. Codec.ToBase36(i - 1)
		end
	end
	if i ~= BUCKETS or differ == "" then
		return
	end
	-- Two boards can differ for good, when one is full. Once an hour is enough
	-- to try again if neither has changed.
	local both = parts[2] .. ";" .. table.concat(mine, ",")
	if peer.compared == both and GetTime() - peer.comparedAt < 3600 then
		return
	end
	peer.compared, peer.comparedAt, answered[key] = both, GetTime(), GetTime()
	Bus:After(1 + math.random() * 5, function()
		sendList(sender, differ, true)
	end)
end

-- How many more contracts of others we can take from this player. What we asked
-- for and is still on its way counts, or a long list has us ask for it all.
local function roomFrom(peer, sender)
	local now = GetTime()
	if not peer.expected or now - peer.expectedAt > LIMIT_TIME then
		peer.expected, peer.expectedAt = {}, now
	end
	local room = Ledger:HearsayRoom(sender)
	for id in pairs(peer.expected) do
		if Ledger.contracts[id] then
			peer.expected[id] = nil
		else
			room = room - 1
		end
	end
	return room
end

function handlers.K(sender, route, parts)
	if route ~= "WHISPER" then
		return
	end
	local wantsBack, buckets = parts[2] == "1", parts[3] or ""
	if not buckets:find("^[0-9a-t]+$") or #buckets > BUCKETS then
		return
	end
	local peer = heard[Compat.Key(sender)]
	peer.knowsRest = peer.knowsRest or parts[4] == KNOWS_REST
	local room = roomFrom(peer, sender)
	for i = 4, #parts do
		local id, own, hash = parts[i]:match("^(%w+)([.!])(%w+)$")
		local known = id and Ledger.contracts[id]
		if id and #id <= 7 and (known or own == "!" or room > 0) and not (known and Codec.ToBase36(Ledger:Hash(id)) == hash) then
			-- Some differences stay: we ignore somebody, or refused a record.
			local tag = Compat.Key(sender) .. ";" .. id .. "." .. hash
			if not tries[tag] then
				triesCount = triesCount + 1
				if triesCount > MAX_TRIES then
					wipe(tries)
					triesCount = 1
				end
			end
			-- A question held back by the pause is no try.
			local last = asked[Compat.Key(sender) .. id]
			local paused = last and GetTime() - last < 600
			tries[tag] = (tries[tag] or 0) + (paused and 0 or 1)
			if not paused and tries[tag] <= 3 then
				if not known and own == "." and not peer.expected[id] then
					peer.expected[id] = true
					room = room - 1
				end
				want(sender, id, hash, own == "!")
			end
		end
	end
	local key = "back" .. Compat.Key(sender)
	if wantsBack and not (answered[key] and GetTime() - answered[key] < 300) then
		answered[key] = GetTime()
		sendList(sender, buckets, false)
	end
end

-- The faces to the names in a contract, for somebody who catches up.
local function serveFaces(sender, list)
	local done = {}
	for _, rec in ipairs(list) do
		for _, name in ipairs({ rec.author, rec.target }) do
			local face = ns.Faces:Of(name)
			local key = Compat.Key(name)
			if face and not done[key] and not Ledger.Same(name, sender) and ns.Faces.MayShare(face) then
				done[key] = true
				local message = VERSION .. "F;1;" .. ns.Faces.Pack(face)
				if #message <= 255 and within(heard[Compat.Key(sender)], "served", SERVE_LIMIT) then
					wire:Push(3, message, "WHISPER", sender, "face" .. key)
				end
			end
		end
	end
end

local function sendWord(sender, id)
	for _, line in ipairs(wordLines(id, true)) do
		if within(heard[Compat.Key(sender)], "served", SERVE_LIMIT) then
			wire:Push(3, line[1], "WHISPER", sender, "word" .. line[2])
		end
	end
end

-- own: only what we wrote. has: short sums of the records they have.
local function serve(sender, id, own, has)
	local entry = Ledger.contracts[id]
	local list = {}
	for _, rec in pairs(entry and entry.records or {}) do
		if (not own or Ledger.Same(rec.author, ns.me)) and not (has and has[shortSum(rec)]) then
			list[#list + 1] = rec
		end
	end
	table.sort(list, function(a, b)
		if ORDER[a.t] ~= ORDER[b.t] then
			return ORDER[a.t] < ORDER[b.t]
		end
		return Ledger.RecordKey(a) < Ledger.RecordKey(b)
	end)
	-- A quota can end in the middle of a contract. Keep the unsent position
	-- in the same job. What changed while it waited goes out as it is now.
	local function deliver(from)
		if Ledger.contracts[id] ~= entry or not entry then
			return
		end
		for i = from, #list do
			local rec = entry.records[Ledger.RecordKey(list[i])]
			if rec then
				if #wire.queues[3] >= MAX_WIRE or not within(heard[Compat.Key(sender)], "served", SERVE_LIMIT) then
					return function()
						return deliver(i)
					end
				end
				local message = packRecord("B", rec, 1)
				if message then
					wire:Push(3, message, "WHISPER", sender, revKey(rec))
				end
			end
		end
		sendWord(sender, id)
		serveFaces(sender, list)
	end
	return deliver(1)
end

-- Somebody has all the records and only wants our word on them.
function handlers.W(sender, route, parts)
	if route == "WHISPER" and parts[2] and Ledger.contracts[parts[2]] then
		sendWord(sender, parts[2])
	end
end

function handlers.T(sender, _, parts)
	local at, place = Codec.FromBase36(parts[5] or ""), (parts[6] or ""):match("^%d%d?$")
	if #parts == 7 and at and place and within(heard[Compat.Key(sender)], "words", SERVE_LIMIT) then
		Ledger:Word(sender, parts[2], parts[3], Codec.Unescape(parts[4]), at, tonumber(place), parts[7] == "1")
	end
end

local strangers, STRANGER_LIMIT = {}, 60

function handlers.G(sender, route, parts)
	if route ~= "WHISPER" then
		return -- said to all, it would have everybody send their board
	end
	local own, peer = parts[#parts] == OWN, heard[Compat.Key(sender)]
	for i = 2, math_min(#parts, ASK_BATCH + 1) do
		local id = parts[i]
		-- Not from a list of ours: 0.1.4 asks like this about hearsay in our name, and
		-- somebody can make all of them do it. So there is one limit for everybody.
		local welcome = own or peer.knowsRest or peer.listed and peer.listed[id] or within(peer, "strange", 3) or within(strangers, "asked", STRANGER_LIMIT)
		if welcome and Ledger.contracts[id] then
			owe(sender, "records", function()
				return serve(sender, id, own)
			end, own and id .. OWN or id)
		end
	end
end

-- The same for contracts they have in part: id, sums, id, sums.
function handlers.D(sender, route, parts)
	if route ~= "WHISPER" then
		return
	end
	for i = 2, math_min(#parts, 2 * ASK_BATCH), 2 do
		local id, has = parts[i], {}
		for sum in (parts[i + 1] or ""):gmatch("%w%w%w%w") do
			has[sum] = true
		end
		if Ledger.contracts[id] and within(heard[Compat.Key(sender)], "parts", SERVE_LIMIT) then
			owe(sender, "records", function()
				return serve(sender, id, false, has)
			end, id)
		end
	end
end

-- Lets each player send a burst of 80 messages and then four a second.
local function mayTalk(peer, now)
	peer.tokens = math_min(80, peer.tokens + (now - peer.last) * 4)
	peer.last = now
	if peer.tokens < 1 then
		return false
	end
	peer.tokens = peer.tokens - 1
	return true
end

function Net:OnMessage(prefix, text, route, sender)
	if Compat.IsSecret(prefix) or prefix ~= PREFIX then
		return
	end
	if Compat.IsSecret(text) or Compat.IsSecret(sender) or Compat.IsSecret(route) then
		return
	end
	if type(sender) ~= "string" or sender == "" or type(text) ~= "string" or type(route) ~= "string" then
		return
	end
	if Ledger.Same(sender, ns.me) or Ledger.ignored[Compat.Key(sender)] then
		return
	end
	local version, op = text:match("^(%d+)(%u);")
	if version ~= VERSION or not handlers[op] then
		return
	end
	local now, key = GetTime(), Compat.Key(sender)
	local peer = heard[key]
	if not peer then
		peer = { tokens = 80, last = now }
		heard[key] = peer
	end
	peer.at, gone[key] = now, nil
	if not mayTalk(peer, now) then
		return
	end
	if route == "PARTY" or route == "RAID" then
		route = "GROUP"
	end
	if route == "CHANNEL" then
		onChannel[key] = true
		self.bridges[sender] = nil
	elseif not onChannel[key] then
		self.bridges[sender] = Compat.Now()
	end
	self.stats.received = self.stats.received + 1
	handlers[op](sender, route, Codec.Split(text))
end

function Net:PeerCount()
	local n = 0
	for name in pairs(heard) do
		if onlineSince(name, 1200) then
			n = n + 1
		end
	end
	return n
end

local function cleanUp()
	local now = GetTime()
	for _, map in ipairs({ asked, answered, whispered, relayed, gone }) do
		for key, at in pairs(map) do
			if now - at > 900 then
				map[key] = nil
			end
		end
	end
	for key, known in pairs(notes) do
		if now - known.at > 900 then
			notes[key] = nil
		end
	end
	for key, peer in pairs(heard) do
		if now - peer.at > 3600 then
			heard[key], onChannel[key] = nil, nil
		end
	end
	for name, at in pairs(Net.bridges) do
		if Compat.Now() - at > 14 * 86400 then
			Net.bridges[name] = nil
		end
	end
end

-- The game reports a whisper to somebody offline up to two minutes later, as a
-- line in the chat. The player did not write it, so they do not see it.
local function offlineName(text)
	local before, after = ERR_CHAT_PLAYER_NOT_FOUND_S:match("^(.*)%%s(.*)$")
	if not before or Compat.IsSecret(text) or type(text) ~= "string" then
		return nil
	end
	if text:sub(1, #before) ~= before or #after > 0 and text:sub(-#after) ~= after then
		return nil
	end
	return Compat.Key(text:sub(#before + 1, -#after - 1))
end

local function hideOfflineErrors()
	ChatFrameUtil.AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_, _, text)
		local key = offlineName(text)
		local at = key and whispered[key]
		return at ~= nil and GetTime() - at < 300
	end)
end

-- Our channel must not take number 1, which belongs to General.
local function joinChannel(recovering)
	joining = true
	local attempts = 0
	local function arrived()
		joining = false
		local number = GetChannelName(CHANNEL)
		if not number or number == 0 then
			return
		end
		if number == 1 then
			for other = 2, 10 do
				if (GetChannelName(other) or 0) > 0 then
					C_ChatInfo.SwapChatChannelsByChannelIndex(1, other)
					break
				end
			end
		end
		if recovering or attempts > 3 then
			-- The hello at login came too early for the channel.
			Net:Hello("CHANNEL")
		end
	end
	local function try()
		attempts = attempts + 1
		if (GetChannelName(CHANNEL) or 0) > 0 then
			arrived()
			return
		end
		if (GetChannelName(1) or 0) > 0 or attempts > 12 then
			_G.JoinTemporaryChannel(CHANNEL)
			Bus:After(3, arrived)
			return
		end
		Bus:After(5, try)
	end
	Bus:After(5, try)
end

local started, wasGrouped

-- The first lists come within half a minute after login.
function Net:HasCaughtUp()
	return started ~= nil and GetTime() - started > 45
end

function Net:Start()
	if started then
		return
	end
	started = GetTime()
	self.stats.prefix = C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
	Bus:OnEvent("CHAT_MSG_ADDON", function(...)
		self:OnMessage(...)
	end)
	Bus:On("PUBLISH", function(rec)
		self:Publish(rec)
	end)
	Bus:On("RECORD", function(rec)
		if rec.t == "K" or rec.t == "L" or rec.t == "D" or rec.t == "P" then
			self:TellWord(rec.id)
		end
	end)
	hideOfflineErrors()
	Bus:OnEvent("CHAT_MSG_SYSTEM", function(text)
		local key = offlineName(text)
		if not key or not whispered[key] then
			return
		end
		-- The line comes up to two minutes late; they may be back by now.
		local peer = heard[key]
		if not peer or GetTime() - peer.at > 100 then
			gone[key] = GetTime()
		end
	end)
	joinChannel()
	Bus:After(10, function()
		local ids = {}
		for id in pairs(Ledger.contracts) do
			ids[#ids + 1] = id
		end
		warm(ids, 1)
	end)
	Bus:After(20 + math.random() * 10, function()
		for _, route in ipairs({ "CHANNEL", "GUILD", "GROUP" }) do
			self:Hello(route)
		end
		-- Whoever was heard last is the likeliest to be on.
		local names = {}
		for name in pairs(self.bridges) do
			names[#names + 1] = name
		end
		table.sort(names, function(a, b)
			return self.bridges[a] > self.bridges[b]
		end)
		for i = 1, math_min(3, #names) do
			self:Hello("WHISPER", names[i])
		end
	end)
	Bus:Every(900 + math.random(0, 120), function()
		self:Hello("CHANNEL")
		self:Hello("GUILD")
		cleanUp()
	end)
	Bus:Every(60, verifySome)
	-- The join can fail and the channel can get lost. Not forever, or nobody could
	-- leave it.
	local again = 0
	Bus:Every(300, function()
		if again < 3 and (GetChannelName(CHANNEL) or 0) == 0 then
			again = again + 1
			joinChannel(true)
		end
	end)
	Bus:Every(4 * 3600, function()
		wipe(tries)
		triesCount = 0
	end)
	Bus:On("SETTING", function(name)
		if name == "shareSightings" and not ns.settings:Get(name) then
			wire:DiscardPrefix(VERSION .. "S;0;")
			wire:DiscardPrefix(VERSION .. "F;")
		end
	end)
	-- A transfer says nothing about a stable layer number. Relearn reachability.
	local greeted, greeting = -TRANSFER_PAUSE, false
	Bus:OnEvent("SHARD_TRANSFER", function()
		wipe(onChannel)
		wire:DiscardPrefix(VERSION .. "S;")
		for key in pairs(notes) do
			if key:sub(1, 1) == "S" then
				notes[key] = nil
			end
		end
		if not greeting then
			greeting = true
			Bus:After(math_max(0, greeted + TRANSFER_PAUSE - GetTime()) + 3 + math.random() * 3, function()
				greeted, greeting = GetTime(), false
				self:Hello("CHANNEL")
				if IsInGroup(LE_PARTY_CATEGORY_HOME) then
					self:Hello("GROUP")
				end
			end)
		end
	end)
	wasGrouped = IsInGroup(LE_PARTY_CATEGORY_HOME)
	Bus:OnEvent("GROUP_ROSTER_UPDATE", function()
		local grouped = IsInGroup(LE_PARTY_CATEGORY_HOME)
		if grouped and not wasGrouped then
			Bus:After(3, function()
				self:Hello("GROUP")
			end)
		end
		wasGrouped = grouped
	end)
end
