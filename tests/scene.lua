-- Deadmark: tests/scene.lua
-- Author: Josh "Kkthnx" Russell
--
-- Four players and a bounty, for the tests that try to cheat with them.
local h = require("harness")
local A = { h = h, GOLD = 10000, HOUR = 3600, DAY = 86400, TARGET = "Vex Nightfall", TGUID = "Player-9-VEX" }
function A.setup(cond, names)
	local w = h.world()
	local all = {}
	for i, n in ipairs(names or { "Mira Stormhold", "Hunt Er", "Ev Il", "Wit Ness" }) do
		all[i] = w:client(n)
		all[i].load(nil)
		all[i].players[A.TGUID] = A.TARGET
	end
	for _, x in ipairs(all) do for _, y in ipairs(all) do x.players[y.guid] = y.name end end
	w:advance(60)
	assert(all[1].ns.Contracts:Post(A.TARGET, 5 * A.GOLD, 48, cond or 0))
	w:advance(5)
	return w, all, (next(all[1].ns.Ledger.contracts))
end
function A.inject(w, from, rec, target)
	rec.rev, rec.ts = rec.rev or 1, rec.ts or math.floor(w.now)
	rec.author = rec.author or from.name
	w:deliver(from, "Deadmark", "1R;" .. (rec.author == from.name and 0 or 1) .. ";" .. from.ns.Codec.Encode(rec), target and "WHISPER" or "CHANNEL", target)
	w:advance(1)
end
function A.killRec(w, id, over)
	local r = { t = "K", id = id, at = math.floor(w.now), how = 2, flags = 3, map = 1436, x = 0.5, y = 0.5 }
	for k, v in pairs(over or {}) do r[k] = v end
	return r
end
function A.kill(w, x) x.fire("PARTY_KILL", x.guid, A.TGUID) w:advance(3) end
function A.copy(r) local c = {} for k, v in pairs(r) do c[k] = v end c.direct, c.from = nil, nil return c end
function A.deep(r) if type(r) ~= "table" then return r end local c = {} for k, v in pairs(r) do c[k] = A.deep(v) end return c end
-- Relog. saved: the file; a crash gives an older one.
function A.relog(w, x, saved)
	x.online = false
	local y = w:client(x.name)
	for k, v in pairs(x.players) do y.players[k] = v end
	y.load(saved)
	return y
end
return A
