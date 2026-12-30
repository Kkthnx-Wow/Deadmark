-- Deadmark: UI/Skin.lua
-- Author: Josh "Kkthnx" Russell
--
-- Shared parts: colours, money and time as text, buttons, choice lists, faces,
-- stamps, the window frame and the question box.
local _, ns = ...
local L, Bus = ns.L, ns.Bus

local UI = {}
ns.UI = UI

UI.pages = {} -- { title, Build(body, bar), Refresh() }, in the order of the tabs
local ART = "Interface\\AddOns\\Deadmark\\Art\\"
UI.ICON = ART .. "Icon"
UI.PAD, UI.WIDE = 32, 280 -- margin and text width of the sheet

-- Ink for parchment, light colours for wood.
UI.INK = { 0.17, 0.10, 0.04 }
UI.FADED = { 0.36, 0.25, 0.13 }
UI.DUSK = { 0.28, 0.18, 0.08 } -- like FADED, for the darker small posters
UI.BLOOD = { 0.52, 0.05, 0.03 }
UI.AMBER = { 0.42, 0.22, 0.01 }
UI.GOLD = { 0.80, 0.45, 0.05 } -- bars only, too pale for text on paper
UI.MOSS = { 0.10, 0.30, 0.06 }
UI.CREAM = { 0.93, 0.86, 0.70 }
UI.SAND = { 0.74, 0.65, 0.49 }
UI.EMBER = { 1.00, 0.45, 0.32 }
UI.LEAF = { 0.52, 0.86, 0.40 }

function UI.Color(region, color)
	region:SetTextColor(color[1], color[2], color[3])
end

-- |W keeps a number and its coin on one line.
function UI.Money(copper)
	return "|W" .. GetMoneyString(copper, true) .. "|w"
end

-- For chat and mail, where no coins can stand.
function UI.PlainMoney(copper)
	local out = {}
	for _, part in ipairs({ { math.floor(copper / 10000), "g" }, { math.floor(copper % 10000 / 100), "s" }, { copper % 100, "c" } }) do
		if part[1] > 0 then
			out[#out + 1] = part[1] .. part[2]
		end
	end
	return #out > 0 and table.concat(out, " ") or "0c"
end

function UI.Duration(seconds)
	if seconds < 60 then
		return L["under a minute"]
	elseif seconds < 3600 then
		return L["%d min"]:format(seconds / 60)
	elseif seconds < 86400 then
		if seconds % 3600 < 60 then
			return L["%d h"]:format(seconds / 3600)
		end
		return L["%d h %d min"]:format(seconds / 3600, seconds % 3600 / 60)
	end
	return L["%d d %d h"]:format(seconds / 86400, seconds % 86400 / 3600)
end

function UI.Ago(at)
	local passed = ns.Compat.Now() - at
	return passed < 60 and L["just now"] or L["%s ago"]:format(UI.Duration(passed))
end

function UI.Place(map, x, y)
	local name = ns.Compat.MapName(map)
	if not name then
		return nil
	end
	return ("%s %d, %d"):format(name, x * 100 + 0.5, y * 100 + 0.5)
end

-- Does every payer say that the gold is on its way?
local function allSent(view)
	for _, payer in ipairs(view.payers) do
		if not payer.settled and not payer.saysPaid then
			return false
		end
	end
	return true
end

-- State in words, and whether it is good, bad or neither.
function UI.State(view)
	if view.state == "killed" and allSent(view) then
		return L["Gold sent"], "none"
	elseif view.overdue and view.state ~= "paid" then
		return L["Payment is late"], "bad"
	elseif view.state == "open" then
		return L["Open"], "none"
	elseif view.state == "claimed" then
		return L["Being hunted"], "none"
	elseif view.state == "killed" then
		return L["Not paid yet"], "none"
	elseif view.state == "disputed" then
		return L["Disputed"], "bad"
	elseif view.state == "paid" then
		return L["Paid"], "good"
	elseif view.state == "cancelled" then
		return L["Cancelled"], "none"
	end
	return L["Expired"], "none"
end

function UI.Text(parent, font, color, justify)
	local text = parent:CreateFontString(nil, "ARTWORK", font)
	text:SetJustifyH(justify or "LEFT")
	if color then
		UI.Color(text, color)
	end
	return text
end

function UI.OneLine(text)
	text:SetWordWrap(false)
	text:SetMaxLines(1)
	return text
end

function UI.Art(parent, layer, atlas, sublevel)
	local art = parent:CreateTexture(nil, layer, nil, sublevel)
	art:SetAtlas(atlas)
	return art
end

-- Our own pictures. The files are stretched to sides the game can load; this is
-- how much wider than high each one really is.
local SHAPE = { Wanted = 4.709, Dead = 1.653, Paid = 1.653, Mark = 1.045, Empty = 0.922, Crest = 2.329 }

function UI.Drawing(parent, layer, name, width, sublevel)
	local art = parent:CreateTexture(nil, layer, nil, sublevel)
	art:SetTexture(ART .. name)
	art:SetSize(width, width / SHAPE[name])
	return art
end

function UI.SetMedal(art, name)
	art:SetTexture(ART .. name)
end

-- Comes down on the paper like a stamp. again: play it, not only show it.
function UI.Stamp(parent, name, width, sublevel)
	local stamp = UI.Drawing(parent, "OVERLAY", name, width, sublevel)
	local hit = stamp:CreateAnimationGroup()
	local fall = hit:CreateAnimation("Scale")
	fall:SetDuration(0.16)
	fall:SetScaleFrom(1.7, 1.7)
	fall:SetScaleTo(1, 1)
	fall:SetSmoothing("IN")
	local fade = hit:CreateAnimation("Alpha")
	fade:SetDuration(0.12)
	fade:SetFromAlpha(0)
	fade:SetToAlpha(1)
	function stamp:Press(shown, again)
		self:SetShown(shown)
		-- A refresh in between leaves it running.
		if not shown then
			hit:Stop()
		elseif again then
			hit:Restart()
		end
	end
	return stamp
end

-- One height for everything in a row of controls: buttons, lists, search box.
UI.ROW = 26

-- big: for the one thing the player most likely wants to do.
function UI.Button(parent, text, width, onClick, big)
	local button = CreateFrame("Button", nil, parent, big and "SharedButtonLargeTemplate" or "SharedButtonSmallTemplate")
	button:SetText(text)
	button:SetSize(math.max(width, button:GetTextWidth() + 30), big and 34 or UI.ROW)
	button:SetScript("OnClick", onClick)
	return button
end

-- The window of the player's faction: its border, its crest standing on top, its
-- own close button. All parts come from one set of the game's art, so they fit.
local CRESTS = {
	Alliance = { 315, 134, 48 },
	Horde = { 459, 119, 55 },
}
local CREST = 0.8

function UI.FactionFrame(frame)
	local side = UnitFactionGroup("player") == "Horde" and "Horde" or "Alliance"
	local ground = UI.Art(frame, "BACKGROUND", "UI-Frame-" .. side .. "-BackgroundTile", -8)
	ground:SetHorizTile(true)
	ground:SetVertTile(true)
	ground:SetAllPoints()
	-- A little darker, so that light text stands out.
	local shade = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
	shade:SetAllPoints()
	shade:SetColorTexture(0, 0, 0, 0.45)
	local border = CreateFrame("Frame", nil, frame, "NineSlicePanelTemplate")
	border:SetPoint("TOPLEFT", -6, 6)
	border:SetPoint("BOTTOMRIGHT", 6, -6)
	NineSliceUtil.ApplyIdenticalCornersLayout(border, side)
	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButtonNoScripts")
	close:SetPoint("TOPRIGHT", 1, 2)
	UIPanelCloseButton_SetBorderAtlas(close, "UI-Frame-%s-ExitButtonBorder", side == "Horde" and -1 or 0, side == "Horde" and 1 or 0, side)
	close:SetScript("OnClick", function()
		frame:Hide()
	end)
	local size = CRESTS[side]
	local crest = CreateFrame("Frame", nil, frame)
	crest:SetFrameLevel(frame:GetFrameLevel() + 500)
	crest:SetSize(size[1] * CREST, size[2] * CREST)
	crest:SetPoint("BOTTOM", frame, "TOP", 0, -size[3] * CREST)
	UI.Art(crest, "ARTWORK", "UI-Frame-" .. side .. "-Header"):SetAllPoints()
	-- The top edge is the handle to move it by.
	local handle = CreateFrame("Frame", nil, frame)
	handle:SetPoint("TOPLEFT")
	handle:SetPoint("TOPRIGHT", close, "TOPLEFT")
	handle:SetHeight(40)
	return handle, (size[2] - size[3]) * CREST
end

-- Players

function UI.ClassFile(face)
	local info = face and ns.Compat.ClassInfo(face.class)
	return info and info.classFile
end

-- The colour of a name on wood. Class colours are too pale for parchment.
function UI.NameColor(face)
	local file = UI.ClassFile(face)
	local color = file and RAID_CLASS_COLORS[file]
	if file == "SHAMAN" then
		return { 0.35, 0.65, 1 } -- the game's blue is too dark on wood
	end
	return color and { color.r, color.g, color.b } or UI.CREAM
end

function UI.Look(face)
	if not face then
		return L["Not seen yet"]
	end
	local race, class = ns.Compat.RaceInfo(face.race), ns.Compat.ClassInfo(face.class)
	if not race or not class then
		return L["Not seen yet"]
	elseif face.level == 0 then
		return L["?? %s %s"]:format(race.raceName, class.className)
	end
	return L["%d %s %s"]:format(face.level, race.raceName, class.className)
end

local function raceAtlas(face)
	local race = face and ns.Compat.RaceInfo(face.race)
	local atlas = race and GetRaceAtlas(race.clientFileString:lower(), face.sex == 2 and "male" or "female", true)
	return atlas and C_Texture.GetAtlasInfo(atlas) and atlas or nil
end

local function classAtlas(face)
	local file = UI.ClassFile(face)
	local atlas = file and GetClassAtlas(file:lower())
	return atlas and C_Texture.GetAtlasInfo(atlas) and atlas or nil
end

-- The face of a player in a texture: the real one when they are in sight, else
-- one of their race, else somebody under a hood. small: drawn at 50 or less.
function UI.SetFaceArt(art, face, unit, small)
	local race = raceAtlas(face)
	if unit then
		SetPortraitTexture(art, unit, true)
		art:SetTexCoord(0, 1, 0, 1)
	elseif race then
		art:SetAtlas(race)
	else
		art:SetTexture(ART .. (small and "UnknownSmall" or "Unknown"))
		art:SetTexCoord(0, 1, 0, 1)
	end
end

-- A square photo with the class as a round badge in its corner.
local Picture = {}

function Picture:SetFace(face, unit)
	UI.SetFaceArt(self.art, face, unit, self.small)
	local class = classAtlas(face)
	self.badge:SetShown(class ~= nil)
	self.ring:SetShown(class ~= nil)
	if class then
		self.badge:SetAtlas(class)
	end
end

function Picture:SetIcon(icon)
	self.art:SetTexture(icon)
	self.art:SetTexCoord(0, 1, 0, 1)
	self.badge:Hide()
	self.ring:Hide()
end

function UI.Picture(parent, size)
	local pic = CreateFrame("Frame", nil, parent)
	pic:SetSize(size, size)
	pic.small = size <= 50
	local edge = pic:CreateTexture(nil, "BACKGROUND")
	edge:SetPoint("TOPLEFT", -2, 2)
	edge:SetPoint("BOTTOMRIGHT", 2, -2)
	edge:SetColorTexture(0.13, 0.08, 0.03, 1)
	pic.art = pic:CreateTexture(nil, "ARTWORK")
	pic.art:SetAllPoints()
	local small = math.max(16, math.floor(size * 0.36))
	pic.badge = pic:CreateTexture(nil, "OVERLAY", nil, 1)
	pic.badge:SetSize(small, small)
	pic.badge:SetPoint("CENTER", pic, "BOTTOMRIGHT", -small * 0.25, small * 0.25)
	local mask = pic:CreateMaskTexture()
	mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(pic.badge)
	pic.badge:AddMaskTexture(mask)
	pic.ring = UI.Art(pic, "OVERLAY", "Mode-Selection-Ring-c60", 2)
	pic.ring:SetPoint("CENTER", pic.badge)
	pic.ring:SetSize(small * 1.3, small * 1.3)
	pic.SetFace, pic.SetIcon = Picture.SetFace, Picture.SetIcon
	return pic
end

-- A small list to choose from. Our own, because opening one of the game's menus
-- from an addon has crashed this client. options: { { value, text, face }, },
-- the face only where players are listed.
local flyout
local hooked = {}
local CHOICE = 24

-- The key that closed the list was for us alone; the next one is not. When a
-- fight starts in that very moment, this has to wait for its end, and until
-- then the list stays shut: open, it would keep every key from the game.
local function giveKeysBack()
	if flyout.keepsKeys and not InCombatLockdown() then
		flyout:SetPropagateKeyboardInput(true)
		flyout.keepsKeys = nil
	end
end

local function buildFlyout()
	flyout = CreateFrame("Frame", "DeadmarkChoices", UIParent)
	flyout:SetFrameStrata("FULLSCREEN_DIALOG")
	flyout:SetClampedToScreen(true)
	-- The art lets the page behind show through a little.
	local back = flyout:CreateTexture(nil, "BACKGROUND", nil, -8)
	back:SetPoint("TOPLEFT", 4, -4)
	back:SetPoint("BOTTOMRIGHT", -4, 4)
	back:SetColorTexture(0.05, 0.04, 0.03, 1)
	local art = UI.Art(flyout, "BACKGROUND", "common-dropdown-bg", -7)
	art:SetPoint("TOPLEFT", -10, 3)
	art:SetPoint("BOTTOMRIGHT", 10, -13)
	flyout:EnableMouse(true)
	flyout:Hide()
	-- Escape closes the list and leaves the board open. The game's own list of
	-- windows would close both. In combat the key cannot be kept from the game,
	-- so there the list goes together with the board.
	flyout:SetScript("OnShow", function(self)
		if not InCombatLockdown() then
			self:EnableKeyboard(true)
			self:SetPropagateKeyboardInput(true)
		end
	end)
	flyout:SetScript("OnKeyDown", function(self, key)
		if InCombatLockdown() then
			return
		end
		if key == "ESCAPE" then
			self:SetPropagateKeyboardInput(false)
			self.keepsKeys = true
			self:Hide()
			Bus:After(0, giveKeysBack)
		end
	end)
	Bus:OnEvent("PLAYER_REGEN_ENABLED", giveKeysBack)
	-- A click anywhere else closes it.
	local outside = CreateFrame("Button", nil, flyout)
	outside:SetFrameStrata("FULLSCREEN")
	outside:SetAllPoints(UIParent)
	outside:RegisterForClicks("AnyDown")
	outside:SetScript("OnClick", function()
		flyout:Hide()
	end)
	flyout.rows = {}
end

local function flyoutRow(i)
	local row = CreateFrame("Button", nil, flyout)
	row:SetHeight(CHOICE)
	row:SetPoint("TOPLEFT", 6, -8 - (i - 1) * CHOICE)
	row:SetPoint("TOPRIGHT", -6, -8 - (i - 1) * CHOICE)
	local light = row:CreateTexture(nil, "HIGHLIGHT")
	light:SetAllPoints()
	light:SetColorTexture(1, 0.85, 0.55, 0.15)
	row.tick = UI.Art(row, "ARTWORK", "common-icon-checkmark-yellow")
	row.tick:SetSize(12, 12)
	row.tick:SetPoint("LEFT", 4, 0)
	row.text = UI.OneLine(UI.Text(row, "GameFontHighlight"))
	row.text:SetPoint("RIGHT", -4, 0)
	row.picture = UI.Picture(row, 20)
	row.picture:SetPoint("LEFT", 6, 0)
	row:SetScript("OnClick", function(self)
		flyout:Hide()
		flyout.onPick(self.value)
	end)
	flyout.rows[i] = row
	return row
end

function UI.Choose(owner, options, current, onPick)
	if not flyout then
		buildFlyout()
	elseif flyout:IsShown() and flyout.owner == owner then
		flyout:Hide()
		return
	end
	if flyout.keepsKeys then
		return
	end
	flyout.owner, flyout.onPick = owner, onPick
	if not hooked[owner] then
		hooked[owner] = true
		owner:HookScript("OnHide", function()
			if flyout.owner == owner then
				flyout:Hide()
			end
		end)
	end
	local width = owner:GetWidth()
	for i, option in ipairs(options) do
		local row = flyout.rows[i] or flyoutRow(i)
		row.value = option[1]
		row.text:SetText(option[2])
		row.tick:SetShown(current == option[1])
		local face = option[3]
		row.picture:SetShown(face ~= nil)
		if face then
			row.picture:SetFace(face)
		end
		local left = face and 38 or 22
		row.text:SetPoint("LEFT", left, 0)
		row:Show()
		width = math.max(width, row.text:GetUnboundedStringWidth() + left + 20)
	end
	for i = #options + 1, #flyout.rows do
		flyout.rows[i]:Hide()
	end
	flyout:SetSize(width, #options * CHOICE + 16)
	flyout:ClearAllPoints()
	flyout:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
	flyout:Show()
end

-- A field that shows the choice and opens the list, in the game's own art.
-- options: a list, or a function that makes one each time it opens.
function UI.Chooser(parent, width, options, get, set)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(width, UI.ROW)
	local back = UI.Art(button, "BACKGROUND", "common-dropdown-textholder")
	back:SetPoint("TOPLEFT", -8, 7)
	back:SetPoint("BOTTOMRIGHT", 8, -8)
	local arrow = UI.Art(button, "OVERLAY", "common-dropdown-a-button")
	arrow:SetSize(27, 27)
	arrow:SetPoint("RIGHT", 1, -2)
	button.label = UI.OneLine(UI.Text(button, "GameFontHighlight"))
	button.label:SetPoint("LEFT", 9, 0)
	button.label:SetPoint("RIGHT", arrow, "LEFT", -2, 0)
	local function list()
		return type(options) == "function" and options() or options
	end
	function button:Update()
		for _, option in ipairs(list()) do
			if option[1] == get() then
				self.label:SetText(option[2])
			end
		end
	end
	button:SetScript("OnEnter", function()
		arrow:SetAtlas("common-dropdown-a-button-hover")
	end)
	button:SetScript("OnLeave", function()
		arrow:SetAtlas("common-dropdown-a-button")
	end)
	button:SetScript("OnMouseDown", function()
		arrow:SetAtlas("common-dropdown-a-button-pressedhover")
	end)
	button:SetScript("OnMouseUp", function(self)
		arrow:SetAtlas(self:IsMouseOver() and "common-dropdown-a-button-hover" or "common-dropdown-a-button")
	end)
	button:SetScript("OnClick", function(self)
		UI.Choose(self, list(), get(), function(value)
			set(value)
			self:Update()
		end)
	end)
	button:Update()
	return button
end

-- True when a line does not fit its width and ends in dots.
function UI.IsCut(text)
	return text:GetUnboundedStringWidth() > text:GetWidth() + 0.5
end

-- Smaller letters for a line that would be cut in large ones.
function UI.Fit(text, color)
	text:SetFontObject("QuestFont_Huge")
	if UI.IsCut(text) then
		text:SetFontObject("QuestFont_Large")
	end
	UI.Color(text, color)
end

function UI.Tip(owner, title, body, anchor)
	GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
	GameTooltip:SetText(title, 1, 1, 1)
	if body then
		GameTooltip:AddLine(body, nil, nil, nil, true)
	end
	GameTooltip:Show()
end

function UI.HideTip()
	GameTooltip:Hide()
end

function UI.PlaySound(kit)
	if ns.settings:Get("sound") then
		PlaySound(kit)
	end
end

-- Windows remember where the player put them.
function UI.Movable(frame, handle, key, point, x, y)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	handle:EnableMouse(true)
	handle:RegisterForDrag("LeftButton")
	handle:SetScript("OnDragStart", function()
		frame:StartMoving()
	end)
	handle:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
		-- Saved here, not in the game's own layout file.
		frame:SetUserPlaced(false)
		-- By the top left corner, so that a frame which grows keeps its head still.
		local px, py = frame:GetLeft(), frame:GetTop() - UIParent:GetHeight() / frame:GetScale()
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", px, py)
		ns.db.places[key] = { "TOPLEFT", "TOPLEFT", px, py }
	end)
	local saved = ns.db.places[key]
	frame:ClearAllPoints()
	if type(saved) == "table" and type(saved[1]) == "string" and type(saved[2]) == "string" and type(saved[3]) == "number" and type(saved[4]) == "number" then
		frame:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4])
	else
		frame:SetPoint(point, UIParent, point, x, y)
	end
end

-- Questions before something that cannot be undone.
StaticPopupDialogs["DEADMARK_CONFIRM"] = {
	text = "%s",
	button1 = YES,
	button2 = NO,
	OnAccept = function(_, data)
		Bus.Run(data)
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

function UI.Confirm(question, onYes)
	StaticPopup_Show("DEADMARK_CONFIRM", question, nil, onYes)
end
