-- Deadmark: Libs/Bus.lua
-- Author: Josh "Kkthnx" Russell
--
-- Events, messages and timers. Every callback runs protected, so one that
-- fails does not stop the others.
local _, ns = ...

local Bus = {}
ns.Bus = Bus

local function run(fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		geterrorhandler()(err)
	end
end
Bus.Run = run

local function addTo(map, name, fn)
	assert(type(fn) == "function", "a listener must be a function")
	local list = map[name]
	if not list then
		list = {}
		map[name] = list
	end
	list[#list + 1] = fn
	return #list == 1
end

local function callAll(list, ...)
	-- A listener added meanwhile waits for the next time.
	for i = 1, list and #list or 0 do
		run(list[i], ...)
	end
end

-- Game events

local gameEvents = {}
local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, ...)
	callAll(gameEvents[event], ...)
end)

-- Skips an event this client does not know: registering it would raise an error.
function Bus:OnEvent(event, fn)
	if not C_EventUtils.IsEventValid(event) then
		return
	end
	if addTo(gameEvents, event, fn) then
		frame:RegisterEvent(event)
	end
end

-- Messages inside the addon

local messages = {}

function Bus:On(message, fn)
	addTo(messages, message, fn)
end

function Bus:Emit(message, ...)
	callAll(messages[message], ...)
end

-- Many changes lead to one message: a moment after the first, then at most one
-- a second, as everything that is drawn anew hangs on these.
local queued, lastAt = {}, {}

function Bus:EmitSoon(message)
	if queued[message] then
		return
	end
	queued[message] = true
	C_Timer.After(math.max(0.1, (lastAt[message] or 0) + 1 - GetTime()), function()
		queued[message], lastAt[message] = nil, GetTime()
		self:Emit(message)
	end)
end

-- Timers

function Bus:After(seconds, fn)
	C_Timer.After(seconds, function()
		run(fn)
	end)
end

function Bus:Every(seconds, fn)
	C_Timer.NewTicker(seconds, function()
		run(fn)
	end)
end
