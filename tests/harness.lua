-- Deadmark: tests/harness.lua
-- Author: Josh "Kkthnx" Russell
--
-- Fake game for tests without a client. Each client() is one player with their
-- own addon; clients of one world() share the clock and the server.
local M = {}

local function readTOC(path)
	local files = {}
	for line in io.lines(path) do
		line = line:gsub("\r$", "")
		if line ~= "" and not line:find("^#") then
			files[#files + 1] = (line:gsub("\\", "/"))
		end
	end
	return files
end
M.readTOC = readTOC

function M.world()
	local world = { now = 1800000000, clients = {}, timers = {}, sent = 0, serial = 0, drop = {} }

	function world:after(seconds, fn)
		self.serial = self.serial + 1
		self.timers[#self.timers + 1] = { at = self.now + seconds, n = self.serial, fn = fn }
	end

	function world:advance(seconds)
		local goal = self.now + seconds
		while true do
			local best
			for i, t in ipairs(self.timers) do
				local b = best and self.timers[best]
				if t.at <= goal and (not b or t.at < b.at or (t.at == b.at and t.n < b.n)) then
					best = i
				end
			end
			if not best then
				break
			end
			local t = table.remove(self.timers, best)
			self.now = math.max(self.now, t.at)
			t.fn()
		end
		self.now = goal
	end

	-- The server: hands a message to everybody the route reaches.
	function world:deliver(from, prefix, message, route, target)
		assert(#message <= 255, "message over 255 bytes")
		self.sent = self.sent + 1
		for _, to in ipairs(self.clients) do
			local reached
			if to.online then
				if route == "WHISPER" then
					reached = to.name == target
				elseif route == "CHANNEL" then
					reached = to.realm == from.realm
				elseif route == "GUILD" then
					reached = from.guild ~= nil and to.guild == from.guild
				else
					reached = from.group ~= nil and to.group == from.group
				end
			end
			if reached and not self.drop[to.name] then
				self:after(0.05, function()
					to.fire("CHAT_MSG_ADDON", prefix, message, route, from.name)
				end)
			end
		end
	end

	function world:client(name, opts)
		local client = M.client(self, name, opts or {})
		self.clients[#self.clients + 1] = client
		return client
	end
	return world
end

function M.client(world, name, opts)
	local c = { filters = {}, callbacks = {},
		name = name, realm = opts.realm or 1, guild = opts.guild, group = opts.group, online = true,
		frames = {}, errors = {}, units = {}, players = {}, prints = {}, money = 0, trade = { 0, 0 }, mails = {},
		instance = false, faction = opts.faction or "Horde", guid = "Player-1-" .. name:gsub(" ", ""), secret = {},
	}
	local G = setmetatable({}, { __index = _G })
	c.G, G._G = G, G
	setmetatable(c.secret, { __metatable = false })
	c.units.player = { name = name, guid = c.guid, faction = c.faction, player = true }

	G.issecretvalue = function(v) return v == c.secret end
	G.geterrorhandler = function() return function(err) c.errors[#c.errors + 1] = tostring(err) end end
	G.print = function(text) c.prints[#c.prints + 1] = tostring(text) end
	G.strtrim = function(s, chars) local set = chars and "[" .. tostring(chars):gsub("%W", "%%%0") .. "]" or "%s" return (s:gsub("^" .. set .. "+", ""):gsub(set .. "+$", "")) end
	G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
	G.tinsert, G.tremove, G.floor = table.insert, table.remove, math.floor
	G.date, G.time = os.date, function() return math.floor(world.now) end
	G.GetServerTime = G.time
	G.GetTime = function() return world.now end
	G.C_Timer = { After = function(s, fn) world:after(s, function() if c.online then fn() end end) end }
	G.C_Timer.NewTicker = function(s, fn)
		local ticker = {}
		function ticker:Cancel() self.off = true end
		local function tick() if not ticker.off then if c.online then fn() end world:after(s, tick) end end
		world:after(s, tick)
		return ticker
	end
	G.C_EventUtils = { IsEventValid = function() return true end }
	G.UNKNOWNOBJECT = "Unknown"

	require("frames").install(c, G)

	function c.fire(event, ...)
		for i = 1, #c.frames do
			local f = c.frames[i]
			if f.events and f.events[event] and f.scripts.OnEvent then
				f.scripts.OnEvent(f, event, ...)
			end
		end
	end

	-- Units: c.units[token] = { name, guid, faction, player }
	local function unit(field, default)
		return function(token)
			local u = c.units[token]
			if not u then return default end
			return u[field]
		end
	end
	G.GetUnitName, G.UnitGUID = unit("name"), unit("guid")
	-- A unit on screen can be found by its GUID, and a pet names its owner.
	G.UnitOwnerGUID = unit("owner")
	G.UnitTokenFromGUID = function(guid)
		if c.hideTokens then return c.secret end
		for token, u in pairs(c.units) do
			if u.guid == guid then return token end
		end
	end
	-- Forever gives the surname as a second value.
	G.UnitName = function(token)
		local n = G.GetUnitName(token)
		if type(n) == "string" and n:find(" ") then return n:match("^(%S+) (.*)$") end
		return n
	end
	G.UnitIsPlayer, G.UnitFactionGroup = unit("player", false), unit("faction")
	-- Looks: { class id, race id, sex, level, guild }, a level 60 human rogue when nothing is said.
	local function look(i, default)
		return function(token)
			local u = c.units[token]
			if not u then return nil end
			if u.hidden then return c.secret end
			if u.look then return u.look[i] end
			return default
		end
	end
	local classOf, raceOf = look(1, 4), look(2, 1)
	G.UnitClass = function(token) local id = classOf(token) return "Class", "CLASS", id end
	G.UnitRace = function(token) local id = raceOf(token) return "Race", "Race", id end
	G.UnitSex, G.UnitLevel, G.GetGuildInfo = look(3, 2), look(4, 60), look(5, nil)
	local CLASS = { "Warrior", "Paladin", "Hunter", "Rogue", "Priest", [7] = "Shaman", [8] = "Mage", [9] = "Warlock", [11] = "Druid" }
	local RACE = { "Human", "Orc", "Dwarf", "NightElf", "Scourge", "Tauren", "Gnome", "Troll" }
	G.C_CreatureInfo = {
		GetClassInfo = function(id) return CLASS[id] and { className = CLASS[id], classFile = CLASS[id]:upper(), classID = id } end,
		GetRaceInfo = function(id) return RACE[id] and { raceName = RACE[id], clientFileString = RACE[id], raceID = id } end,
	}
	G.C_CreatureInfo.GetFactionInfo = function(race) return { groupTag = (race == 2 or race == 5 or race == 6 or race == 8) and "Horde" or "Alliance" } end
	G.Enum = G.Enum or {}
	G.Enum.PlayerInteractionType = { MailInfo = 17 }
	G.C_DeathRecap = { HasRecapEvents = function() return c.recap ~= nil end, GetRecapEvents = function() return c.recap or {} end }
	G.UnitExists = function(token) return c.units[token] ~= nil end
	G.GetPlayerInfoByGUID = function(guid)
		local n = c.players[guid]
		if n == c.secret then return n, n, n, n, n, n, n end
		if n then return "Rogue", "ROGUE", "Human", "Human", 2, n, "", c.level end
	end
	G.IsInInstance = function() return c.instance, c.instance and "party" or "none" end
	G.IsInGuild = function() return c.guild ~= nil end
	G.IsInGroup = function() return c.group ~= nil end
	G.IsInRaid = function() return false end
	G.LE_PARTY_CATEGORY_HOME = 1
	G.InCombatLockdown = function() return false end
	G.C_Map = {
		GetBestMapForUnit = function() return c.map or 1436 end,
		GetPlayerMapPosition = function() return { GetXY = function() return 0.526, 0.087 end } end,
		GetMapInfo = function(id) return { name = "Westfall", mapID = id } end,
		GetMapRectOnMap = function(_, top) if top == 1415 then return 0.2, 0.4, 0.5, 0.7 end end,
		CanSetUserWaypointOnMap = function() return true end,
		SetUserWaypoint = function(p) c.waypoint = p end,
	}
	G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
	G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m, x, y } end }

	-- Messages. c.result forces a result code; without it the send succeeds.
	G.C_ChatInfo = {
		RegisterAddonMessagePrefix = function() return 0 end,
		InChatMessagingLockdown = function() return false end,
		SendAddonMessage = function(prefix, message, route, target)
			if c.result then return c.result end
			world:deliver(c, prefix, message, route, target)
			return 0
		end,
		SwapChatChannelsByChannelIndex = function() end,
	}
	G.GetChannelName = function(which)
		if which == 1 then return 1, "General - Westfall" end
		if c.joined == which then return 5, which end
		return 0
	end
	G.JoinTemporaryChannel = function(n) c.joined = n end
	G.ChatFrameUtil = { OpenChat = function(text) c.chatBox = text end, InsertLink = function(text) if not c.typing then return false end c.typing = c.typing .. text return true end, AddMessageEventFilter = function(event, fn)
		c.filters[event] = fn
	end }
	G.IsModifiedClick = function(action) return c.shift == true and (action == nil or action == "CHATLINK") end
	G.EventRegistry = { RegisterCallback = function(_, event, fn, owner) c.callbacks[event] = function(...) fn(owner, ...) end end }
	G.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."

	-- Trade and mail
	G.GetPlayerTradeMoney = function() return c.trade[1] end
	G.GetTargetTradeMoney = function() return c.trade[2] end
	G.MAX_TRADE_ITEMS = 7
	G.GetTradePlayerItemInfo = function(i) return i == (c.trade.slot or 1) and c.trade.gives or nil end
	G.GetTradeTargetItemInfo = function(i) return i == (c.trade.slot or 1) and c.trade.gets or nil end
	G.ERR_TRADE_COMPLETE = "Trade complete."
	G.GetMoney = function() return c.money end
	G.GetSendMailMoney = function() return c.mailMoney or 0 end
	for _, name in ipairs({ "SendMailNameEditBox", "SendMailSubjectEditBox", "SendMailBodyEditBox" }) do
		local text = ""
		G[name] = { SetText = function(_, s) text = s end, GetText = function() return text end, SetCursorPosition = function() end }
	end
	G.SendMailFrame = { IsVisible = function() return c.mailOpen end }
	G.MoneyInputFrame_SetCopper = function(f, copper) c.mailMoney = copper if f then f.amount = copper end end
	G.SendMailCODButton = { GetChecked = function() return c.cod end }
	G.GetInboxNumItems = function() return #c.mails, #c.mails end
	G.GetInboxHeaderInfo = function(i)
		local m = c.mails[i]
		if m then return nil, nil, m.sender, m.subject, m.money, 0, 30, 0, false, m.returned end
	end
	G.SendMail, G.TakeInboxMoney, G.AutoLootMailItem = function() end, function() end, function() end
	G.hooksecurefunc = function(a, b, fn)
		local t, key = G, a
		if type(a) == "table" then t, key = a, b else fn = b end
		local old = t[key]
		t[key] = function(...) old(...) fn(...) end
	end

	function c.load(saved)
		G.DeadmarkDB = saved
		local ns = {}
		for _, path in ipairs(readTOC("Deadmark.toc")) do
			if path:find("%.lua$") then
				local chunk = assert(loadfile(path))
				setfenv(chunk, G)
				chunk("Deadmark", ns)
			end
		end
		c.ns = ns
		c.fire("ADDON_LOADED", "Deadmark")
		c.fire("PLAYER_LOGIN")
		c.fire("PLAYER_ENTERING_WORLD", true, false)
		return ns
	end
	function c.check()
		assert(#c.errors == 0, c.name .. ": " .. tostring(c.errors[1]))
	end
	return c
end

function M.equal(got, want, what)
	if got ~= want then
		error((what or "value") .. ": expected " .. tostring(want) .. ", got " .. tostring(got), 2)
	end
end

return M
