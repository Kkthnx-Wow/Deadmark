-- Deadmark: Libs/Wire.lua
-- Author: Josh "Kkthnx" Russell
--
-- Sends addon messages at a pace the server accepts. Three queues: what is
-- happening now goes before what can wait. The server allows a burst of ten
-- for each prefix and gives back one a second.
local _, ns = ...

local C_Timer, GetTime, geterrorhandler = C_Timer, GetTime, geterrorhandler
local assert, ipairs, pcall, setmetatable = assert, ipairs, pcall, setmetatable
local math_min, table_remove = math.min, table.remove

local Wire = {}
Wire.__index = Wire
ns.Wire = Wire

local BURST, REFILL, MAX_QUEUE = 8, 1.1, 400
-- Results of the game, Enum.SendAddonMessageResult.
local THROTTLED = { [3] = true, [8] = true } -- the prefix, the channel
local LOCKED = 11
Wire.LOCKED, Wire.WAIT = LOCKED, 8

-- send(message, route, target) returns the game's result code, or nil when the
-- route is gone.
function Wire.New(send)
	return setmetatable({ send = send, queues = { {}, {}, {} }, waiting = {}, held = {}, tokens = BURST, last = GetTime(), size = 0, dropped = 0 }, Wire)
end

-- key: a newer message with the same key and route replaces one still waiting.
function Wire:Push(priority, message, route, target, key)
	assert(#message <= 255, "message too long")
	local slot = key and (key .. "\n" .. route .. "\n" .. (target or ""))
	local old = slot and self.waiting[slot]
	if old then
		old.message = message
		if priority < old.priority then
			local previous = self.queues[old.priority]
			for i, queued in ipairs(previous) do
				if queued == old then
					table_remove(previous, i)
					break
				end
			end
			local queue = self.queues[priority]
			old.priority = priority
			queue[#queue + 1] = old
		end
		return
	end
	if self.size >= MAX_QUEUE then
		self.dropped = self.dropped + 1
		-- What matters less makes room, the newest first.
		local dropped
		for i = 3, priority + 1, -1 do
			dropped = dropped or table_remove(self.queues[i])
		end
		if not dropped then
			return
		end
		if dropped.slot then
			self.waiting[dropped.slot] = nil
		end
		self.size = self.size - 1
	end
	local item = { message = message, route = route, target = target, slot = slot, priority = priority }
	local queue = self.queues[priority]
	queue[#queue + 1] = item
	if slot then
		self.waiting[slot] = item
	end
	self.size = self.size + 1
	self:Wake(0)
end

-- Takes back what still waits, like sightings from the layer we just left.
function Wire:DiscardPrefix(prefix)
	for _, queue in ipairs(self.queues) do
		for i = #queue, 1, -1 do
			local item = queue[i]
			if item.message:sub(1, #prefix) == prefix then
				if item.slot then
					self.waiting[item.slot] = nil
				end
				table_remove(queue, i)
				self.size = self.size - 1
			end
		end
	end
end

function Wire:Wake(delay)
	if self.awake then
		return
	end
	self.awake = true
	C_Timer.After(delay, function()
		self.awake = false
		self:Drain()
	end)
end

-- The first message whose route is not held.
function Wire:Next(now)
	for i = 1, 3 do
		for at, item in ipairs(self.queues[i]) do
			if (self.held[item.route] or 0) <= now then
				return self.queues[i], at
			end
		end
	end
end

function Wire:Drain()
	local now = GetTime()
	self.tokens = math_min(BURST, self.tokens + (now - self.last) / REFILL)
	self.last = now
	while self.tokens >= 1 do
		local queue, at = self:Next(now)
		if not queue then
			break
		end
		local item = queue[at]
		local ok, result = pcall(self.send, item.message, item.route, item.target)
		if not ok then
			-- Dropped, or it would hold up everything behind it.
			self.dropped = self.dropped + 1
			geterrorhandler()(result)
			result = nil
		end
		if THROTTLED[result] then
			-- Only this route waits, the others may still be free.
			self.held[item.route] = now + 3
		elseif result == LOCKED then
			return self:Wake(10)
		else
			table_remove(queue, at)
			if item.slot then
				self.waiting[item.slot] = nil
			end
			self.size = self.size - 1
			if result ~= nil then
				self.tokens = self.tokens - 1
			end
		end
	end
	if self.size > 0 then
		self:Wake(REFILL)
	end
end
