-- Deadmark: Core/Net.lua
-- Author: Josh "Kkthnx" Russell
--
-- Keeps the boards of all players alike. Four things travel: single records
-- when something happens, a digest now and then to find what is missing,
-- sightings, and what players look like. See docs/design.md for the trust rules.
local _, ns = ...
local Codec, Ledger, Compat, Bus = ns.Codec, ns.Ledger, ns.Compat, ns.Bus

local Net = {}
ns.Net = Net

local PREFIX, CHANNEL, VERSION = "Deadmark", "DeadmarkNet", "1"
local MAX_HOPS, BUCKETS = 3, 30
local ORDER = { C = 1, P = 2, L = 3, K = 4, W = 5, S = 6, R = 7, D = 8 }

Net.bridges = {} -- saved: people reached outside our channel, name = last heard
Net.stats = { sent = 0, received = 0, refused = 0 }

local heard = {} -- name = { at, tokens, last, and what within() counts }
local whispered = {} -- name = when we last whispered, to hide the game's error
local asked, answered, relays = {}, {}, {}
local relayed = {} -- record = when we last passed it on
local ONLINE = 900 -- heard from in the last quarter of an hour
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

local function send(message, route, target)
	if C_ChatInfo.InChatMessagingLockdown() then
		return ns.Wire.LOCKED
	end
	if route == "CHANNEL" then
		local number = GetChannelName(CHANNEL)
		if not number or number == 0 then
			return nil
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
		whispered[Compat.Key(target)] = GetTime()
	end
	Net.stats.sent = Net.stats.sent + 1
	return C_ChatInfo.SendAddonMessage(PREFIX, message, route, target)
end

local wire = ns.Wire.New(send)

local function everywhere(priority, message, key, except)
	for _, route in ipairs({ "CHANNEL", "GUILD", "GROUP" }) do
		if route ~= except then
			wire:Push(priority, message, route, nil, key)
		end
	end
end

-- What a player who catches up still gets from us. It would fill the queue and
-- be thrown away there, so it waits here and follows in small portions, one
-- player after the other. Records go before lists, so a board fills at once.
local MAX_WIRE, MAX_OWED = 24, 600
local owed, owedTo, feeding = {}, {}, false

local onlineSince

local function feed()
	feeding = false
	while wire.size < MAX_WIRE and owedTo[1] do
		local key = table.remove(owedTo, 1)
		local debt = owed[key]
		local job = table.remove(debt.records, 1) or table.remove(debt.lists, 1)
		if job and onlineSince(debt.name, ONLINE) then
			job()
			owedTo[#owedTo + 1] = key
		else
			owed[key] = nil
		end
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
	return peer ~= nil and GetTime() - peer.at < seconds
end

local function revKey(rec)
	return rec.id .. ";" .. Ledger.RecordKey(rec) .. ";" .. rec.rev
end

local function packRecord(op, rec, hop)
	local message = VERSION .. op .. ";" .. hop .. ";" .. Codec.Encode(rec)
	return #message <= 255 and message or nil
end

-- A record of ours: to everybody near, and straight to those in the contract.
function Net:Publish(rec)
	local message = packRecord("R", rec, 0)
	if not message then
		return
	end
	local key = rec.id .. Ledger.RecordKey(rec)
	everywhere(1, message, key)
	local view = Ledger:View(rec.id)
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
	for name in pairs(names) do
		if not Ledger.Same(name, ns.me) and onlineSince(name, ONLINE) then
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

-- Digests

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

function Net:Hello(route, target)
	wire:Push(2, VERSION .. "H;" .. table.concat(digest(Compat.Now()), ","), route, target, "hello")
end

-- Lists what we have in the buckets that differ. wantsBack asks for the same.
-- "id.hash", or "id!hash" for our own, which is worth asking for in any case.
local function sendList(name, buckets, wantsBack)
	local now, wantedBuckets, items = Compat.Now(), {}, {}
	for b in buckets:gmatch(".") do
		wantedBuckets[b] = true
	end
	for id, entry in pairs(Ledger.contracts) do
		if wantedBuckets[bucketOf(id)] and Ledger:IsShared(id, now) then
			items[#items + 1] = id .. (Ledger.Same(entry.records.C.author, ns.me) and "!" or ".") .. Codec.ToBase36(Ledger:Hash(id))
		end
	end
	table.sort(items)
	local function later(line)
		owe(name, "lists", function()
			wire:Push(3, line, "WHISPER", name)
		end)
	end
	local line = VERSION .. "K;" .. (wantsBack and "1" or "0") .. ";" .. buckets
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

-- Counts what we do for one player, so that nobody keeps us busy.
local function within(peer, field, limit)
	local now = GetTime()
	if not peer[field] or now - peer[field .. "At"] > LIMIT_TIME then
		peer[field], peer[field .. "At"] = 0, now
	end
	peer[field] = peer[field] + 1
	return peer[field] <= limit
end

-- Asks a player for contracts, many in one message.
local function ask(name, id, wait)
	local key = Compat.Key(name)
	if asked[key .. id] and GetTime() - asked[key .. id] < (wait or 60) then
		return
	end
	-- Before it is noted, or a list of made-up bounties fills the memory.
	if heard[key] and not within(heard[key], "wanted", ASK_LIMIT * ASK_BATCH) then
		return
	end
	asked[key .. id] = GetTime()
	local list = questions[key]
	if list then
		list[#list + 1] = id
		return
	end
	list = { id }
	questions[key] = list
	Bus:After(1, function()
		questions[key] = nil
		local peer = heard[key]
		for from = 1, #list, ASK_BATCH do
			if peer and not within(peer, "asks", ASK_LIMIT) then
				return
			end
			wire:Push(2, VERSION .. "G;" .. table.concat(list, ";", from, math.min(#list, from + ASK_BATCH - 1)), "WHISPER", name)
		end
	end)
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
		for _, one in ipairs(list) do
			local entry = Ledger.contracts[one.id]
			if entry and entry.records[Ledger.RecordKey(one)] == one then
				ask(one.author, one.id, 600)
			end
		end
	end)
end

-- Asks the authors themselves about what we only know from others.
function Net:Verify(id)
	local entry = Ledger.contracts[id]
	for _, rec in pairs(entry and entry.records or {}) do
		if not rec.direct and not Ledger.Same(rec.author, ns.me) then
			ask(rec.author, id, 600)
		end
	end
end

-- The same for everybody who is online, a few at a time.
local function verifySome()
	local n = 0
	for id, entry in pairs(Ledger.contracts) do
		for _, rec in pairs(entry.records) do
			if n >= 20 then
				return
			end
			if not rec.direct and onlineSince(rec.author, ONLINE) and not (asked[Compat.Key(rec.author) .. id] and GetTime() - asked[Compat.Key(rec.author) .. id] < ONLINE) then
				ask(rec.author, id)
				n = n + 1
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
	Bus:After(math.max(0, rest) + 2 + math.random() * 6, function()
		local item = relays[key]
		local done = item.routes
		relays[key], relayed[key] = nil, GetTime()
		local message = packRecord("R", item.rec, item.hop + 1)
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
	receive(sender, route, parts, false)
end

-- Sightings and looks go on once, so that the guild hears the channel and the
-- other way round. Like records: after a wait, and not where somebody else was
-- faster. One for each name and minute, however often it is said.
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
		if not known[other] then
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

function handlers.Q(_, _, parts)
	table.remove(parts, 1)
	ns.Faces:Answer(parts)
end

function handlers.H(sender, route, parts)
	local key = Compat.Key(sender)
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
	if route ~= "WHISPER" and math.random() > 3 / math.max(3, peers) then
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

function handlers.K(sender, _, parts)
	local wantsBack, buckets = parts[2] == "1", parts[3] or ""
	if not buckets:find("^[0-9a-t]+$") or #buckets > BUCKETS then
		return
	end
	local peer = heard[Compat.Key(sender)]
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
			tries[tag] = (tries[tag] or 0) + 1
			if tries[tag] <= 3 then
				if not known and own == "." and not peer.expected[id] then
					peer.expected[id] = true
					room = room - 1
				end
				ask(sender, id, 600)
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

local function serve(sender, id)
	local entry = Ledger.contracts[id]
	local list = {}
	for _, rec in pairs(entry and entry.records or {}) do
		list[#list + 1] = rec
	end
	table.sort(list, function(a, b)
		if ORDER[a.t] ~= ORDER[b.t] then
			return ORDER[a.t] < ORDER[b.t]
		end
		return Ledger.RecordKey(a) < Ledger.RecordKey(b)
	end)
	for _, rec in ipairs(list) do
		if not within(heard[Compat.Key(sender)], "served", SERVE_LIMIT) then
			return
		end
		local message = packRecord("B", rec, 1)
		if message then
			wire:Push(3, message, "WHISPER", sender, revKey(rec))
		end
	end
	serveFaces(sender, list)
end

function handlers.G(sender, _, parts)
	for i = 2, math.min(#parts, ASK_BATCH + 1) do
		local id = parts[i]
		if Ledger.contracts[id] then
			owe(sender, "records", function()
				serve(sender, id)
			end, id)
		end
	end
end

-- Lets each player send a burst of 80 messages and then four a second.
local function mayTalk(peer, now)
	peer.tokens = math.min(80, peer.tokens + (now - peer.last) * 4)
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
	if Compat.IsSecret(text) or Compat.IsSecret(sender) then
		return
	end
	if Ledger.Same(sender, ns.me) or Ledger.ignored[Compat.Key(sender)] then
		return
	end
	local now, key = GetTime(), Compat.Key(sender)
	local peer = heard[key]
	if not peer then
		peer = { tokens = 80, last = now }
		heard[key] = peer
	end
	peer.at = now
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
	local parts = Codec.Split(text)
	local version, op = parts[1]:match("^(%d+)(%u)$")
	if version == VERSION and handlers[op] then
		handlers[op](sender, route, parts)
	end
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
	for _, map in ipairs({ asked, answered, whispered, relayed }) do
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
local function hideOfflineErrors()
	local before, after = ERR_CHAT_PLAYER_NOT_FOUND_S:match("^(.*)%%s(.*)$")
	if not before then
		return
	end
	ChatFrameUtil.AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_, _, text)
		if Compat.IsSecret(text) or type(text) ~= "string" then
			return false
		end
		if text:sub(1, #before) ~= before or #after > 0 and text:sub(-#after) ~= after then
			return false
		end
		local at = whispered[Compat.Key(text:sub(#before + 1, -#after - 1))]
		return at ~= nil and GetTime() - at < 300
	end)
end

-- Our channel must not take number 1, which belongs to General.
local function joinChannel()
	local attempts = 0
	local function arrived()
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
		if attempts > 3 then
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
			JoinTemporaryChannel(CHANNEL)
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
	C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
	Bus:OnEvent("CHAT_MSG_ADDON", function(...)
		self:OnMessage(...)
	end)
	Bus:On("PUBLISH", function(rec)
		self:Publish(rec)
	end)
	hideOfflineErrors()
	joinChannel()
	Bus:After(20 + math.random() * 10, function()
		for _, route in ipairs({ "CHANNEL", "GUILD", "GROUP" }) do
			self:Hello(route)
		end
		local n = 0
		for name in pairs(self.bridges) do
			if n < 3 then
				self:Hello("WHISPER", name)
				n = n + 1
			end
		end
	end)
	Bus:Every(900 + math.random(0, 120), function()
		self:Hello("CHANNEL")
		self:Hello("GUILD")
		cleanUp()
	end)
	Bus:Every(60, verifySome)
	Bus:Every(4 * 3600, function()
		wipe(tries)
		triesCount = 0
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
