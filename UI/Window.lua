-- Deadmark: UI/Window.lua
-- Author: Josh "Kkthnx" Russell
--
-- The notice board: frame, tabs, and what is selected.
local _, ns = ...
local L, Bus, UI = ns.L, ns.Bus, ns.UI

-- The grid: EDGE around everything, a bar of controls above the board, a line of
-- text below it, the sheet at the right.
local WIDTH, HEIGHT, SHEET, EDGE, TOP, FOOT = 984, 660, 344, 22, 76, 42
local window

local function build()
	window = CreateFrame("Frame", "DeadmarkWindow", UIParent)
	window:Hide()
	window:SetSize(WIDTH, HEIGHT)
	window:SetFrameStrata("HIGH")
	window:SetToplevel(true)
	window:EnableMouse(true)
	local handle, above = UI.FactionFrame(window, true)
	-- Crest and tabs stand outside the frame and must stay on the screen too.
	window:SetClampRectInsets(0, 0, above, -36)
	UI.Movable(window, handle, "window", "CENTER", 0, -20)
	tinsert(UISpecialFrames, "DeadmarkWindow")

	local board = CreateFrame("Frame", nil, window)
	board:SetPoint("TOPLEFT", EDGE, -TOP)
	board:SetPoint("BOTTOMRIGHT", -(SHEET + EDGE + 8), FOOT)
	local wood = UI.Art(board, "BACKGROUND", "warboard-background")
	wood:SetAllPoints()
	local edge = CreateFrame("Frame", nil, board, "InsetFrameTemplate")
	edge:SetAllPoints()
	edge.Bg:Hide()

	local detail = CreateFrame("Frame", nil, window)
	detail:SetPoint("TOPRIGHT", -EDGE, -TOP)
	detail:SetPoint("BOTTOMRIGHT", -EDGE, FOOT)
	detail:SetWidth(SHEET)
	UI.Detail:Build(detail, HEIGHT - TOP - FOOT)

	window.empty = UI.Text(board, "GameFontNormalMed3", UI.CREAM, "CENTER")
	window.empty:SetPoint("TOP", board, "CENTER", 0, -40)
	window.empty:SetWidth(380)
	-- What a page is for, where a short list leaves room for it.
	window.about = UI.Text(board, "GameFontHighlight", UI.SAND, "CENTER")
	window.about:SetPoint("BOTTOM", 0, 24)
	window.about:SetWidth(420)
	window.scraps = UI.Drawing(board, "ARTWORK", "Empty", 170)
	window.scraps:SetPoint("BOTTOM", window.empty, "TOP", 0, 12)
	window.scraps:SetVertexColor(0.8, 0.76, 0.7)

	-- Under the board: what is on it, and whether anybody is out there.
	window.sum = UI.OneLine(UI.Text(window, "GameFontHighlightSmall", UI.SAND))
	window.sum:SetPoint("BOTTOMLEFT", EDGE + 24, 24)
	window.sum:SetWidth(280)
	window.net = UI.OneLine(UI.Text(window, "GameFontHighlightSmall", UI.SAND, "RIGHT"))
	window.net:SetPoint("BOTTOMRIGHT", -(SHEET + EDGE + 32), 24)
	window.net:SetWidth(280)

	local bar = CreateFrame("Frame", nil, window)
	bar:SetPoint("TOPLEFT", EDGE + 12, -44)
	bar:SetPoint("TOPRIGHT", -(EDGE + 6), -44)
	bar:SetHeight(UI.ROW)
	local icon = bar:CreateTexture(nil, "ARTWORK")
	icon:SetSize(24, 24)
	icon:SetPoint("LEFT", 2, 0)
	icon:SetTexture(UI.ICON)
	local title = UI.Text(bar, "GameFontNormalLarge")
	title:SetPoint("LEFT", icon, "RIGHT", 8, 0)
	title:SetText(L["Deadmark"])
	local gear = CreateFrame("Button", nil, bar)
	gear:SetSize(24, 24)
	gear:SetPoint("RIGHT", -2, 0)
	gear:SetNormalAtlas("QuestLog-icon-setting")
	gear:SetPushedAtlas("QuestLog-icon-setting")
	gear:GetPushedTexture():ClearAllPoints()
	gear:GetPushedTexture():SetPoint("TOPLEFT", 1, -1)
	gear:GetPushedTexture():SetPoint("BOTTOMRIGHT", 1, -1)
	gear:SetHighlightAtlas("QuestLog-icon-setting", "ADD")
	gear:SetScript("OnClick", function()
		UI.OpenOptions()
	end)
	gear:SetScript("OnEnter", function(self)
		UI.Tip(self, L["Options"])
	end)
	gear:SetScript("OnLeave", UI.HideTip)
	window.post = UI.Button(bar, L["Post a bounty"], 150, function()
		UI.Detail:ShowPost()
	end)
	window.post:SetPoint("RIGHT", gear, "LEFT", -12, 0)

	for i, page in ipairs(UI.pages) do
		page.bar = CreateFrame("Frame", nil, bar)
		page.bar:SetPoint("TOPLEFT", 134, 0)
		page.bar:SetPoint("BOTTOMRIGHT", window.post, "BOTTOMLEFT", -8, 0)
		page.body = CreateFrame("Frame", nil, board)
		page.body:SetPoint("TOPLEFT", 8, -8)
		page.body:SetPoint("BOTTOMRIGHT", -6, 8)
		page:Build(page.body, page.bar)

		local tab = CreateFrame("Button", "DeadmarkWindowTab" .. i, window, "PanelTabButtonTemplate", i)
		tab:SetText(page.title)
		if i == 1 then
			tab:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 22, -4)
		end
		tab:SetScript("OnClick", function()
			UI.PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
			UI:ShowPage(i)
		end)
	end
	PanelTemplates_SetNumTabs(window, #UI.pages)

	window:SetScript("OnShow", function()
		UI.PlaySound(SOUNDKIT.IG_QUEST_LIST_OPEN)
		-- Times on the board move on by themselves.
		window.clock = C_Timer.NewTicker(20, function()
			Bus.Run(UI.Refresh, UI)
		end)
	end)
	window:SetScript("OnHide", function()
		UI.PlaySound(SOUNDKIT.IG_QUEST_LIST_CLOSE)
		window.clock:Cancel()
	end)
	UI:ShowPage(1)
end

function UI:ShowPage(index)
	self.page = index
	PanelTemplates_SetTab(window, index)
	for i, page in ipairs(self.pages) do
		page.bar:SetShown(i == index)
		page.body:SetShown(i == index)
	end
	self:Refresh()
end

local SHORT = 5 -- rows that leave half of the board empty

function UI:Refresh()
	if not window or not window:IsShown() then
		return
	end
	-- Why a page is empty, and whether that is for want of something typed.
	local page = self.pages[self.page]
	local empty, searching = page:Refresh()
	window.about:SetText(page.about and not empty and #page.box.rows <= SHORT and page.about or "")
	window.scraps:SetShown(empty ~= nil and not searching)
	window.empty:SetText(empty or "")
	local bounties, copper = 0, 0
	for _, view in ipairs(ns.Ledger:Views()) do
		if view.active then
			bounties, copper = bounties + 1, copper + view.total
		end
	end
	window.sum:SetText(bounties > 0 and L["Open bounties: %d, worth %s"]:format(bounties, UI.Money(copper)) or L["No open bounties"])
	local peers = ns.Net:PeerCount()
	window.net:SetText(peers > 0 and L["Deadmark players online: %d"]:format(peers) or L["No other Deadmark player seen yet"])
	self.Detail:Refresh()
end

function UI:IsOpen()
	return window ~= nil and window:IsShown()
end

function UI:Open(id)
	if not ns.me then
		return
	end
	if not window then
		build()
	end
	window:Show()
	if id then
		self.Detail:ShowContract(id)
	end
	self:Refresh()
end

function UI:Toggle()
	if self:IsOpen() then
		window:Hide()
	else
		self:Open()
	end
end

-- The choice in a list, shared by all pages.
function UI:Select(id)
	UI.PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	self.Detail:ShowContract(id)
	self:Refresh()
end

function UI:ShowGrudge(name)
	self.Detail:ShowGrudge(name)
	for i, page in ipairs(self.pages) do
		if page.isGrudges then
			self:ShowPage(i)
		end
	end
end

local function refresh()
	UI:Refresh()
end

Bus:On("BOARD_CHANGED", refresh)
Bus:On("SEEN_CHANGED", refresh)
