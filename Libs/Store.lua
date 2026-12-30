-- Deadmark: Libs/Store.lua
-- Author: Josh "Kkthnx" Russell
--
-- Saved settings with defaults. Only what differs from the default is saved,
-- so a better default in a later version reaches everybody.
local _, ns = ...

local Store = {}
Store.__index = Store
ns.Store = Store

function Store.New(defaults, onChange)
	return setmetatable({ defaults = defaults, onChange = onChange, saved = {} }, Store)
end

function Store:Load(saved)
	self.saved = saved
	for name, value in pairs(saved) do
		local default = self.defaults[name]
		if default == nil or type(default) ~= type(value) then
			saved[name] = nil
		end
	end
end

function Store:Get(name)
	local default = self.defaults[name]
	assert(default ~= nil, "unknown setting " .. tostring(name))
	local value = self.saved[name]
	if value == nil then
		return default
	end
	return value
end

function Store:Set(name, value)
	local default = self.defaults[name]
	assert(type(default) == type(value), "wrong setting " .. tostring(name))
	if value == default then
		value = nil
	end
	self.saved[name] = value
	if self.onChange then
		self.onChange(name)
	end
end
