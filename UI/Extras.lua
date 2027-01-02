-- Deadmark: UI/Extras.lua
-- Author: Josh "Kkthnx" Russell
--
-- Around the window: tracker, minimap button, tooltip, right-click menu, options,
-- commands.
local _, ns = ...
local L, Ledger, Contracts, Compat, Bus, UI = ns.L, ns.Ledger, ns.Contracts, ns.Compat, ns.Bus, ns.UI

local tostring = tostring

-- Tracker

local MAX_LINES, LINE, HEAD = 5, 38, 28
local tracker

local function buildTracker()
	tracker = CreateFrame("Frame", "DeadmarkTracker", UIParent)
	tracker:SetSize(280, HEAD)
	tracker:SetFrameStrata("LOW")
	tracker:Hide()
	local handle = CreateFrame("Button", nil, tracker)
	handle:SetPoint("TOPLEFT")
	handle:SetPoint("TOPRIGHT")
	handle:SetHeight(HEAD)
	UI.Art(handle, "BACKGROUND", "UI-QuestTracker-Secondary-Objective-Header"):SetAllPoints()
	local glow = UI.Art(handle, "HIGHLIGHT", "UI-QuestTracker-Secondary-Objective-Header")
	glow:SetAllPoints()
	glow:SetBlendMode("ADD")
	glow:SetAlpha(0.4)
	local icon = handle:CreateTexture(nil, "ARTWORK")
	icon:SetSize(16, 16)
	icon:SetPoint("LEFT", 4, 0)
	icon:SetTexture(UI.ICON)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local title = UI.Text(handle, "GameFontNormal")
	title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
	title:SetText(L["Deadmark"])
	handle:SetScript("OnClick", function()
		UI:Toggle()
	end)
	tracker.more = UI.Text(handle, "GameFontHighlightSmall", UI.SAND, "RIGHT")
	tracker.more:SetPoint("RIGHT", -8, 0)
	UI.Movable(tracker, handle, "tracker", "TOPLEFT", 40, -380)

	tracker.lines = {}
	for i = 1, MAX_LINES do
		local line = CreateFrame("Button", nil, tracker)
		line:SetSize(280, LINE)
		line:SetPoint("TOPLEFT", 0, -HEAD - (i - 1) * LINE)
		local back = line:CreateTexture(nil, "BACKGROUND")
		back:SetAllPoints()
		back:SetColorTexture(0, 0, 0, 0.88)
		local light = line:CreateTexture(nil, "HIGHLIGHT")
		light:SetAllPoints()
		light:SetColorTexture(1, 0.85, 0.55, 0.12)
		line.name = UI.OneLine(UI.Text(line, "GameFontHighlight"))
		line.picture = UI.Picture(line, 28)
		line.picture:SetPoint("LEFT", 6, 0)
		line.name:SetPoint("TOPLEFT", 48, -4)
		line.name:SetWidth(226)
		line.info = UI.OneLine(UI.Text(line, "GameFontHighlightSmall", UI.SAND))
		line.info:SetPoint("BOTTOMLEFT", 48, 4)
		line.info:SetWidth(226)
		line:SetScript("OnClick", function(self)
			UI:Open(self.id)
		end)
		tracker.lines[i] = line
	end
end

-- Own hunts, unpaid kills and debts: the things with a clock on them.
local function trackerLine(view, now)
	-- Asked for every contract on each change, so the common answer comes first.
	local decide = view.active and view.rivals and Contracts.IsMe(view.poster)
	if view.closed or view.active and not decide and not (view.claim and Contracts.IsMe(view.claim.author)) then
		return nil
	end
	if decide then
		return 1, L["%s reported a kill"]:format(view.rivals[1].rec.author), UI.EMBER
	end
	local role = Contracts:Role(view)
	if view.active then
		local seen = ns.Sightings:Of(view.target)
		if seen then
			return 1, ("%s, %s"):format(UI.Ago(seen.at), UI.Place(seen.map, seen.x, seen.y) or L["unknown place"]), UI.EMBER
		end
		return 2, L["Claim: %s left"]:format(UI.Duration(view.claim.ends - now)), UI.SAND
	elseif view.kill then
		if role.owes then
			return 3, L["Pay %s: %s"]:format(view.hunter, UI.Money(role.owes)), view.overdue and UI.EMBER or UI.SAND
		elseif Contracts.IsMe(view.hunter) and view.paid < view.total then
			return 4, L["You are owed %s"]:format(UI.Money(view.total - view.paid)), view.overdue and UI.EMBER or UI.SAND
		end
	end
end

local function refreshTracker()
	if not tracker then
		return
	end
	local rows, now = {}, Compat.Now()
	if ns.settings:Get("tracker") then
		for _, view in ipairs(Ledger:Views(now)) do
			local rank, text, color = trackerLine(view, now)
			if rank then
				rows[#rows + 1] = { rank = rank, text = text, color = color, view = view }
			end
		end
		table.sort(rows, function(a, b)
			if a.rank ~= b.rank then
				return a.rank < b.rank
			end
			return a.view.id < b.view.id
		end)
	end
	for i, line in ipairs(tracker.lines) do
		local row = rows[i]
		line:SetShown(row ~= nil)
		if row then
			line.id = row.view.id
			local face = ns.Faces:Show(row.view.target)
			line.picture:SetFace(face)
			line.name:SetText(row.view.target)
			UI.Color(line.name, UI.NameColor(face))
			line.info:SetText(row.text)
			UI.Color(line.info, row.color)
		end
	end
	tracker.more:SetText(#rows > MAX_LINES and L["%d more"]:format(#rows - MAX_LINES) or "")
	tracker:SetHeight(HEAD + math.min(#rows, MAX_LINES) * LINE)
	tracker:SetShown(#rows > 0)
end

-- Minimap button

local pin

local function placePin()
	local angle = math.rad(ns.settings:Get("minimapAngle"))
	local radius = Minimap:GetWidth() / 2 + 8
	pin:ClearAllPoints()
	pin:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
	pin:SetShown(ns.settings:Get("minimap"))
end

local function buildPin()
	pin = CreateFrame("Button", "DeadmarkMinimapButton", Minimap)
	pin:SetSize(31, 31)
	pin:SetFrameStrata("MEDIUM")
	pin:SetFrameLevel(Minimap:GetFrameLevel() + 8)
	local icon = pin:CreateTexture(nil, "ARTWORK")
	icon:SetSize(18, 18)
	icon:SetPoint("CENTER", 0, 1)
	icon:SetTexture(UI.ICON)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local ring = pin:CreateTexture(nil, "OVERLAY")
	ring:SetSize(53, 53)
	ring:SetPoint("TOPLEFT")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	pin:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	pin:RegisterForDrag("LeftButton")
	local function follow()
		local mx, my = Minimap:GetCenter()
		local x, y = GetCursorPosition()
		local scale = Minimap:GetEffectiveScale()
		ns.settings:Set("minimapAngle", math.floor(math.deg(math.atan2(y / scale - my, x / scale - mx)) + 0.5))
	end
	pin:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", follow)
	end)
	pin:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
	end)
	pin:SetScript("OnClick", function()
		UI:Toggle()
	end)
	pin:SetScript("OnEnter", function(self)
		UI.Tip(self, L["Deadmark"], L["Click to open the board. Drag to move this button."])
	end)
	pin:SetScript("OnLeave", UI.HideTip)
	placePin()
end

-- Tooltip

local function addToTooltip(tooltip)
	if tooltip ~= GameTooltip or not ns.settings:Get("tooltip") or next(Ledger:Wanted().names) == nil then
		return
	end
	-- Inside instances names can be secret.
	if not Compat.InOpenWorld() or not Compat.IsEnemyPlayer("mouseover") then
		return
	end
	local name = Compat.UnitName("mouseover")
	local ids = name and Ledger:BountiesOn(name)
	if not ids then
		return
	end
	tooltip:AddLine(L["Wanted: %s"]:format(UI.Money(Ledger:RewardOf(ids))), 1, 0.45, 0.32)
end

-- Only adds lines to menus the game opens; opening one from here crashed this client.
-- In this order: the game's target frame, unit frames of addons, the focus frame.
local MENUS = { "ENEMY_PLAYER", "PLAYER", "FOCUS" }

local function addToMenu(root, context)
	if Compat.IsSecret(context) or type(context) ~= "table" then
		return
	end
	local unit = context.unit
	if Compat.IsSecret(unit) or type(unit) ~= "string" or not Compat.IsEnemyPlayer(unit) then
		return
	end
	-- Kept now: another enemy can be the target by the time of the click.
	local name = Compat.UnitName(unit)
	if not name then
		return
	end
	-- One's own first: gold is added there, and a second one is not allowed.
	local shown, own
	for _, id in ipairs(Ledger:BountiesOn(name) or {}) do
		local view = Ledger:View(id)
		if view and not own then
			own = Contracts.IsMe(view.poster)
			shown = (own or not shown) and view or shown
		end
	end
	-- "true" drops a heading the game has queued but has nothing to put under.
	root:QueueDivider(true)
	root:QueueTitle(L["Deadmark"])
	if not own then
		root:CreateButton(L["Post a bounty"], function()
			Bus.Run(function()
				UI:Open()
				UI.Detail:ShowPost(name)
			end)
		end)
	end
	if shown then
		root:CreateButton(L["Show the bounty: %s"]:format(UI.Money(shown.total)), function()
			Bus.Run(UI.Open, UI, shown.id)
		end)
	end
end

local function buildMenus()
	if not (Menu and Menu.ModifyMenu) then
		return
	end
	for _, which in ipairs(MENUS) do
		Menu.ModifyMenu("MENU_UNIT_" .. which, function(_, root, context)
			Bus.Run(addToMenu, root, context)
		end)
	end
end

-- Options

local category

local function buildOptions()
	category = Settings.RegisterVerticalLayoutCategory(L["Deadmark"])
	local function box(name, title, tip)
		local setting = Settings.RegisterProxySetting(category, "Deadmark_" .. name, Settings.VarType.Boolean, title, ns.settings.defaults[name], function()
			return ns.settings:Get(name)
		end, function(value)
			ns.settings:Set(name, value)
		end)
		return Settings.CreateCheckbox(category, setting, tip)
	end
	local function slider(name, title, tip, low, high, step, format)
		local setting = Settings.RegisterProxySetting(category, "Deadmark_" .. name, Settings.VarType.Number, title, ns.settings.defaults[name], function()
			return ns.settings:Get(name)
		end, function(value)
			ns.settings:Set(name, math.floor(value + 0.5))
		end)
		local options = Settings.CreateSliderOptions(low, high, step)
		options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, format)
		return Settings.CreateSlider(category, setting, options, tip)
	end
	box("shareSightings", L["Share sightings"], L["When you see a wanted player in the open world, tell others where, and what they look like. A kill you report always says where it was. Your name goes with it."])
	box("toasts", L["Show alerts"], L["Hunts, kills and payments in your own contracts. Turning this off also turns off the alerts below."])
	box("newBounties", L["Alert for each new bounty"], L["Also for bounties you have no part in."])
	box("nearby", L["Alert when a wanted player is near"], L["Shows once in five minutes for each player you see yourself."])
	box("grudges", L["Alert when an enemy kills you, and for revenge"], L["Click it to post a bounty. Without the alert they are still listed on the Grudges page."])
	box("killShots", L["Screenshot of your bounty kills"], L["Taken when the game records a kill that earns a reward. It shows the whole screen, chat too, stays in the Screenshots folder of the game and is never sent."])
	local plates = box("plates", L["Mark on nameplates"], L["Shows the reward at a wanted player's nameplate, and at an enemy's how often they have killed you."])
	local sides = { L["Automatic"], L["Above"], L["Right"], L["Below"], L["Left"] }
	local side = slider("plateSide", L["Side of the nameplate"], L["Automatic puts the mark above the game's own nameplates, and to the right of those from Plater, Threat Plates and interfaces built on oUF."], 1, #sides, 1, function(value)
		return sides[math.floor(value + 0.5)]
	end)
	local gap = slider("plateGap", L["Distance from the nameplate"], L["Raise it when the mark covers a name or an icon."], 0, 80, 2)
	for _, below in ipairs({ side, gap }) do
		below:SetParentInitializer(plates, function()
			return ns.settings:Get("plates")
		end)
	end
	box("mapPins", L["Pins on the world map"], L["Where wanted players were seen in the last quarter of an hour."])
	box("sound", L["Play sounds"], L["In the window and with alerts."])
	box("tracker", L["Show the tracker"], L["A small list of your hunts, debts, unpaid kills and kills to decide on. It hides when there is nothing in it."])
	box("tooltip", L["Reward in tooltips"], L["Shows the reward when you point at a wanted player."])
	box("minimap", L["Minimap button"], L["Opens the board."])
	Settings.RegisterAddOnCategory(category)
end

-- Commands

local function say(text)
	print("|cffe0a040Deadmark|r: " .. text)
end
UI.Say = say

local commands = {}

function commands.post(rest)
	UI:Open()
	UI.Detail:ShowPost(rest ~= "" and rest or nil)
end

local optionsWait
function UI.OpenOptions()
	if InCombatLockdown() then
		optionsWait = true
		say(L["The options open after combat."])
		return
	end
	Settings.OpenToCategory(category:GetID())
end
Bus:OnEvent("PLAYER_REGEN_ENABLED", function()
	if optionsWait then
		optionsWait = nil
		UI.OpenOptions()
	end
end)
commands.options = UI.OpenOptions

function commands.ignore(rest)
	local name = Compat.TypedName(rest)
	if name == "" then
		local names = {}
		for _, ignored in pairs(Ledger.ignored) do
			names[#names + 1] = ignored
		end
		table.sort(names)
		say(#names > 0 and L["Ignored: %s"]:format(table.concat(names, ", ")) or L["You ignore nobody. /deadmark ignore Name adds a player."])
		return
	end
	if Contracts.IsMe(name) then
		say(L["You cannot ignore yourself."])
		return
	elseif Contracts.IsHalf(name) then
		say(L["Enter the full name of a player."])
		return
	end
	local function ignore()
		Ledger:SetIgnored(name, true)
		say(L["%s is ignored. /deadmark unignore %s brings them back."]:format(name, name))
	end
	-- Typed on purpose, so it only asks when gold is at stake.
	local debts = UI.DebtsWith(name)
	if debts then
		UI.Confirm(L["Ignore %s?"]:format(name) .. debts, ignore)
	else
		ignore()
	end
end

function commands.unignore(rest)
	local name = Compat.TypedName(rest)
	if not Ledger.ignored[Compat.Key(name)] then
		commands.ignore("")
		return
	end
	Ledger:SetIgnored(name, false)
	say(L["%s is not ignored any more."]:format(name))
end

function commands.status()
	local stats = ns.Net.stats
	local size, drops, channel = ns.Net:QueueStats()
	local out = {
		channel > 0 and L["%s, on channel %d, %d players heard lately."]:format(ns.version, channel, ns.Net:PeerCount())
			or L["%s, not on our channel, %d players heard lately."]:format(ns.version, ns.Net:PeerCount()),
		L["Sent %d of %d, waiting %d, failed %d. Received %d, refused %d."]:format(stats.sent, stats.attempts, size, stats.failed, stats.received, stats.refused),
	}
	-- The rest only when something is wrong.
	local function trouble(text, value)
		if value and value ~= 0 then
			out[#out + 1] = text:format(tostring(value))
		end
	end
	trouble(L["Slowed down by the game: %s."], stats.throttled)
	trouble(L["Held back by the game: %s."], stats.locked)
	trouble(L["Dropped: %s."], drops)
	trouble(L["Last error: %s."], stats.lastError)
	if stats.prefix ~= 1 then
		trouble(L["The game refused our messages: %s."], stats.prefix)
	end
	say(table.concat(out, " "))
end

function commands.help()
	say(L["commands:"])
	print("  /deadmark - " .. L["open or close the board"])
	print("  /deadmark post [name] - " .. L["open the form for a bounty; without a name, on your target"])
	print("  /deadmark ignore [name], unignore name - " .. L["keep a player off your board"])
	print("  /deadmark options, status")
end

SLASH_DEADMARK1 = "/deadmark"
SLASH_DEADMARK2 = "/dmark"
SlashCmdList.DEADMARK = function(text)
	local word, rest = strtrim(text):match("^(%S*)%s*(.*)$")
	local command = commands[word:lower()]
	if word == "" then
		UI:Toggle()
	elseif not ns.me then
		return
	else
		(command or commands.help)(rest)
	end
end

-- For the key binding and the addon menu at the minimap.
function Deadmark_Toggle()
	UI:Toggle()
end
BINDING_NAME_DEADMARK_TOGGLE = L["Open or close the Deadmark board"]

Bus:On("SETTING", function(name)
	if name == "tracker" then
		refreshTracker()
	elseif (name == "minimap" or name == "minimapAngle") and pin then
		placePin()
	end
end)
Bus:On("BOARD_CHANGED", refreshTracker)
Bus:On("SEEN_CHANGED", refreshTracker)

Bus:On("READY", function()
	buildTracker()
	refreshTracker()
	Bus:Every(30, function()
		-- Hidden means nothing with a clock is open; changes show it again.
		if tracker:IsShown() then
			refreshTracker()
		end
	end)
	buildPin()
	buildOptions()
	buildMenus()
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
		Bus.Run(addToTooltip, tooltip)
	end)
	if ns.db.version ~= ns.version then
		ns.db.version = ns.version
		say(L["version %s. /deadmark opens the board."]:format(ns.version))
	end
end)
