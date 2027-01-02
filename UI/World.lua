-- Deadmark: UI/World.lua
-- Author: Josh "Kkthnx" Russell
--
-- The board out in the world: marks at nameplates and pins on the map.
local _, ns = ...
local L, Ledger, Compat, Bus, UI = ns.L, ns.Ledger, ns.Compat, ns.Bus, ns.UI

-- Nameplates

local marks, spare = {}, {} -- unit token = mark; marks nobody uses

local function newMark()
	local mark = CreateFrame("Frame", nil, UIParent)
	mark:SetSize(28, 27)
	UI.Drawing(mark, "OVERLAY", "Mark", 28):SetPoint("CENTER")
	mark.text = UI.Text(mark, "GameFontNormalOutline")
	return mark
end

-- The choices of the slider in the options, in its order.
local SIDES = { "AUTO", "ABOVE", "RIGHT", "BELOW", "LEFT" }

-- oUF interfaces and Plater keep their frame in plate.unitFrame, Threat Plates in
-- TPFrame. They stack names and auras above the bar, so the mark goes beside it.
local function sideOf(plate)
	local side = SIDES[ns.settings:Get("plateSide")] or "AUTO"
	if side == "AUTO" then
		return (plate.unitFrame or plate.TPFrame) and "RIGHT" or "ABOVE"
	end
	return side
end

-- What oUF interfaces and Threat Plates draw right beside the bar: the level, a
-- raid marker, arrows around the target.
local BESIDE = 22

local function placeMark(mark, plate)
	local side, gap = sideOf(plate), ns.settings:Get("plateGap")
	if side == "LEFT" or side == "RIGHT" then
		-- The bar is not always in the middle of the plate, nor as wide.
		local bar = plate.unitFrame and plate.unitFrame.Health
		if plate.unitFrame or plate.TPFrame then
			gap = gap + BESIDE
		end
		plate = type(bar) == "table" and bar.IsObjectType and bar or plate
	end
	mark.text:ClearAllPoints()
	if side == "LEFT" then
		mark.text:SetPoint("RIGHT", mark, "LEFT", -3, 0)
		mark:SetPoint("RIGHT", plate, "LEFT", -gap, 0)
		return
	end
	mark.text:SetPoint("LEFT", mark, "RIGHT", 3, 0)
	if side == "RIGHT" then
		mark:SetPoint("LEFT", plate, "RIGHT", gap, 0)
		return
	end
	-- Icon and gold together stand over the middle.
	local width = mark.text:GetStringWidth()
	local x = Compat.IsSecret(width) and 0 or -(width + 3) / 2
	if side == "BELOW" then
		mark:SetPoint("TOP", plate, "BOTTOM", x, -gap)
	else
		mark:SetPoint("BOTTOM", plate, "TOP", x, gap)
	end
end

local function clearMark(unit)
	local mark = marks[unit]
	if mark then
		marks[unit] = nil
		mark:Hide()
		mark:ClearAllPoints()
		mark:SetParent(UIParent)
		spare[#spare + 1] = mark
	end
end

-- What stands beside the mark: the reward, or how often this one killed the
-- player. Nil for everybody else.
local function markText(unit)
	if not ns.settings:Get("plates") or next(Ledger:Wanted().names) == nil and not ns.Grudges:Any() or not Compat.InOpenWorld() or not Compat.IsEnemyPlayer(unit) then
		return nil
	end
	local name = Compat.UnitName(unit)
	if not name then
		return nil
	end
	local ids = Ledger:BountiesOn(name)
	if ids then
		return UI.Money(Ledger:RewardOf(ids)), UI.CREAM
	end
	local grudge = ns.Grudges:Of(name)
	if grudge then
		return L["Killed you: %d"]:format(grudge.times), UI.EMBER
	end
end

local function drawMark(unit)
	local text, color = markText(unit)
	local plate = text and C_NamePlate.GetNamePlateForUnit(unit)
	if not plate then
		clearMark(unit)
		return
	end
	local mark = marks[unit]
	if not mark then
		mark = table.remove(spare) or newMark()
		marks[unit] = mark
	end
	mark:SetParent(plate)
	-- Loose while it is measured: the width of what hangs on a nameplate can be
	-- hidden from addons.
	mark:ClearAllPoints()
	mark.text:SetText(text)
	UI.Color(mark.text, color)
	placeMark(mark, plate)
	mark:Show()
end

-- A nameplate addon makes its frame when a plate is first used, and may hear of
-- the plate after this addon does.
local function plateAdded(unit)
	drawMark(unit)
	if marks[unit] then
		Bus:After(0, function()
			if marks[unit] then
				drawMark(unit)
			end
		end)
	end
end

local function drawAllMarks()
	for i = 1, 40 do
		local unit = "nameplate" .. i
		if UnitExists(unit) then
			drawMark(unit)
		else
			clearMark(unit)
		end
	end
end

-- World map

local PIN = 30
local pins = {}

local function pinTip(pin)
	local view, seen = Ledger:View(pin.id), ns.Sightings:Of(pin.name)
	if view and seen then
		local source
		if seen.by == ns.me then
			source = L["You saw this player %s."]:format(UI.Ago(seen.at))
		else
			local label = seen.relayed and L["Passed on by %s"] or L["Seen by %s"]
			source = ("%s · %s\n%s"):format(label:format(seen.by), UI.Ago(seen.at), L["They may be on another layer."])
		end
		UI.Tip(pin, pin.name, ("%s\n%s\n%s"):format(UI.Look(ns.Faces:Show(pin.name)), L["Wanted: %s"]:format(UI.Money(pin.total)), source))
	end
end

local function newPin(canvas)
	local pin = CreateFrame("Button", nil, canvas)
	pin:SetSize(PIN, PIN)
	pin:SetFrameLevel(canvas:GetFrameLevel() + 2500)
	pin.art = pin:CreateTexture(nil, "ARTWORK")
	pin.art:SetPoint("TOPLEFT", 3, -3)
	pin.art:SetPoint("BOTTOMRIGHT", -3, 3)
	local mask = pin:CreateMaskTexture()
	mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(pin.art)
	pin.art:AddMaskTexture(mask)
	local ring = UI.Art(pin, "OVERLAY", "Mode-Selection-Ring-c60")
	ring:SetPoint("TOPLEFT", -2, 2)
	ring:SetPoint("BOTTOMRIGHT", 2, -2)
	local badge = UI.Drawing(pin, "OVERLAY", "Mark", 14, 2)
	badge:SetPoint("CENTER", pin, "BOTTOMRIGHT", -3, 3)
	pin:SetScript("OnEnter", pinTip)
	pin:SetScript("OnLeave", UI.HideTip)
	pin:SetScript("OnClick", function(self)
		UI:Open(self.id)
	end)
	return pin
end

-- Where a place on one map lies on another, 0 to 1, or nil when it is not on it.
local function onMap(from, x, y, to)
	if from == to then
		return x, y
	end
	local left, right, top, bottom = C_Map.GetMapRectOnMap(from, to)
	if not left or left == right then
		return nil
	end
	x, y = left + x * (right - left), top + y * (bottom - top)
	if x < 0 or x > 1 or y < 0 or y > 1 then
		return nil
	end
	return x, y
end

local function drawPins()
	if not WorldMapFrame or not WorldMapFrame:IsShown() then
		return
	end
	local canvas, shown, count = WorldMapFrame:GetCanvas(), WorldMapFrame:GetMapID(), 0
	-- The canvas grows and shrinks with the zoom; the pins keep their size.
	-- Not GetCanvasScale: right after a change of map that is where it is going.
	local zoom = canvas:GetScale()
	local scale = zoom and zoom > 0 and 1 / zoom or 1
	if shown and ns.settings:Get("mapPins") then
		for _, ids in pairs(Ledger:Wanted().names) do
			local view = Ledger:View(ids[1])
			local seen = view and ns.Sightings:Of(view.target)
			local x, y
			if seen then
				x, y = onMap(seen.map, seen.x, seen.y, shown)
			end
			if x then
				count = count + 1
				local pin = pins[count] or newPin(canvas)
				pins[count] = pin
				pin.id, pin.name, pin.total = view.id, view.target, Ledger:RewardOf(ids)
				UI.SetFaceArt(pin.art, ns.Faces:Show(view.target), nil, true)
				-- A right click goes on to the map and zooms out. Protected in combat,
				-- so a pin born there gets it later.
				if not pin.passes and not InCombatLockdown() then
					pin.passes = true
					pin:SetPassThroughButtons("RightButton")
				end
				pin:SetScale(scale)
				pin:ClearAllPoints()
				pin:SetPoint("CENTER", canvas, "TOPLEFT", x * canvas:GetWidth() / scale, -y * canvas:GetHeight() / scale)
				-- Old news fades.
				pin:SetAlpha(Compat.Now() - seen.at > 300 and 0.6 or 1)
				pin:Show()
			end
		end
	end
	for i = count + 1, #pins do
		pins[i]:Hide()
	end
end

Bus:On("READY", function()
	-- Bounties and sightings also run out while nothing happens.
	Bus:Every(20, function()
		drawAllMarks()
		drawPins()
	end)
	Bus:OnEvent("NAME_PLATE_UNIT_ADDED", plateAdded)
	Bus:OnEvent("NAME_PLATE_UNIT_REMOVED", clearMark)
	Bus:OnEvent("UNIT_NAME_UPDATE", function(unit)
		if Compat.IsPlate(unit) then
			drawMark(unit)
		end
	end)
	EventUtil.ContinueOnAddOnLoaded("Blizzard_WorldMap", function()
		local function draw()
			Bus.Run(drawPins)
		end
		WorldMapFrame:HookScript("OnShow", draw)
		hooksecurefunc(WorldMapFrame, "OnMapChanged", draw)
		hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", draw)
	end)
end)
Bus:On("BOARD_CHANGED", function()
	drawAllMarks()
	drawPins()
end)
Bus:On("SEEN_CHANGED", drawPins)
Bus:On("GRUDGE", drawAllMarks)
Bus:On("GRUDGE_GONE", drawAllMarks)
Bus:On("SETTING", function(name)
	if name == "plates" or name == "plateSide" or name == "plateGap" then
		drawAllMarks()
	elseif name == "mapPins" then
		drawPins()
	end
end)
