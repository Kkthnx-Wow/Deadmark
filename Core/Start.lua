-- Deadmark: Core/Start.lua
-- Author: Josh "Kkthnx" Russell
--
-- Loads the saved board and starts everything in order.
local addonName, ns = ...
local Bus, Ledger, Compat = ns.Bus, ns.Ledger, ns.Compat

ns.version = "0.1.4"

ns.settings = ns.Store.New({
	shareSightings = true,
	toasts = true,
	newBounties = false,
	sound = true,
	tracker = true,
	tooltip = true,
	minimap = true,
	minimapAngle = 210,
	nearby = true,
	grudges = true,
	killShots = true,
	plates = true,
	plateSide = 1,
	plateGap = 12,
	mapPins = true,
}, function(name)
	Bus:Emit("SETTING", name)
end)

local function load()
	if type(DeadmarkDB) ~= "table" then
		DeadmarkDB = {}
	end
	local db = DeadmarkDB
	ns.db = db
	for _, name in ipairs({ "settings", "ignored", "places", "boards" }) do
		if type(db[name]) ~= "table" then
			db[name] = {}
		end
	end
	ns.settings:Load(db.settings)
end

-- Saved data belongs to the account, but the two factions never share a board.
local function loadBoard()
	local faction = UnitFactionGroup("player") or "Neutral"
	local boards = ns.db.boards
	if type(boards[faction]) ~= "table" then
		boards[faction] = {}
	end
	local board = boards[faction]
	for _, name in ipairs({ "contracts", "bridges", "past", "lost", "faces", "grudges" }) do
		if type(board[name]) ~= "table" then
			board[name] = {}
		end
	end
	Ledger:Load(board.contracts)
	Ledger:LoadLists(board.lost, ns.db.ignored)
	ns.Faces:Load(board.faces)
	ns.Grudges:Load(board.grudges)
	for name, at in pairs(board.bridges) do
		if type(name) ~= "string" or type(at) ~= "number" then
			board.bridges[name] = nil
		end
	end
	ns.Net.bridges = board.bridges
	ns.Reputation:Load(board.past)
end

Bus:OnEvent("ADDON_LOADED", function(name)
	if name == addonName then
		load()
	end
end)

local function start()
	if ns.me then
		return
	end
	ns.me = Compat.UnitName("player")
	if not ns.me then
		return
	end
	loadBoard()
	Ledger:Prune(Compat.Now())
	ns.Reputation:Trim(3000)
	ns.Proof:Start()
	ns.Sightings:Start()
	ns.Faces:Start()
	ns.Grudges:Start()
	ns.Payment:Start()
	ns.Net:Start()
	Bus:Emit("READY")
end

-- The name can be missing at the first event; the second one comes later.
Bus:OnEvent("PLAYER_LOGIN", start)
Bus:OnEvent("PLAYER_ENTERING_WORLD", start)
