-- Deadmark: Locales/Locale.lua
-- Author: Josh "Kkthnx" Russell
--
-- The texts of the addon, keyed by their English words. A translation only adds
-- entries, and a missing one shows the English.
local _, ns = ...

ns.L = setmetatable({}, {
	__index = function(_, key)
		return key
	end,
})
