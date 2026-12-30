-- Deadmark: Libs/Wire.lua
-- Author: Josh "Kkthnx" Russell
--
-- Sends addon messages at a pace the server accepts. Three queues: what is
-- happening now goes before what can wait. The server allows a burst of ten
-- for each prefix and gives back one a second.
local _, ns = ...

local Wire = {}
Wire.__index = Wire
ns.Wire = Wire

local BURST, REFILL, MAX_QUEUE = 8, 1.1, 400
-- Results of the game, Enum.SendAddonMessageResult.
local THROTTLED = { [3] = true, [8] = true } -- the prefix, the channel
local LOCKED = 11
Wire.LOCKED = LOCKED

-- send(message, route, target) returns the game's result code, or nil when the
-- route is gone.
function Wire.New(send)
	return setmetatable({ send = send, queues = { {}, {}, {} }, waiting = {}, tokens = BURST, last = GetTime(), size = 0 }, Wire)
end

-- key: a newer message with the same key and route replaces one still waiting.
function Wire:Push(priority, message, route, target, key)
	assert(#message <= 255, "message too long")
	local slot = key and (key .. "\n" .. route .. "\n" .. (target or ""))
	local old = slot and self.waiting[slot]
	if old then
		old.message = message
		return
	end
	if self.size >= MAX_QUEUE then
		-- What matters less makes room, the newest first.
		local dropped
		for i = 3, priority + 1, -1 do
			dropped = dropped or table.remove(self.queues[i])
		end
		if not dropped then
			return
		end
		if dropped.slot then
			self.waiting[dropped.slot] = nil
		end
		self.size = self.size - 1
	end
	local item = { message = message, route = route, target = target, slot = slot }
	local queue = self.queues[priority]
	queue[#queue + 1] = item
	if slot then
		self.waiting[slot] = item
	end
	self.size = self.size + 1
	self:Wake(0)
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

function Wire:Next()
	for i = 1, 3 do
		if self.queues[i][1] then
			return self.queues[i]
		end
	end
end

function Wire:Drain()
	local now = GetTime()
	self.tokens = math.min(BURST, self.tokens + (now - self.last) / REFILL)
	self.last = now
	while self.tokens >= 1 do
		local queue = self:Next()
		if not queue then
			return
		end
		local item = queue[1]
		local ok, result = pcall(self.send, item.message, item.route, item.target)
		if not ok then
			-- Dropped, or it would hold up everything behind it.
			geterrorhandler()(result)
			result = nil
		end
		if THROTTLED[result] then
			self.tokens = 0
			return self:Wake(3)
		elseif result == LOCKED then
			return self:Wake(10)
		end
		table.remove(queue, 1)
		if item.slot then
			self.waiting[item.slot] = nil
		end
		self.size = self.size - 1
		if result ~= nil then
			self.tokens = self.tokens - 1
		end
	end
	if self:Next() then
		self:Wake(REFILL)
	end
end
