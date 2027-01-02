-- Deadmark: tests/frames.lua
-- Author: Josh "Kkthnx" Russell
--
-- Stand-in for frames. It keeps scripts, text, events and whether something is
-- shown; every other method does nothing. A template that is not in
-- KNOWN_TEMPLATES raises an error, so a wrong one is noticed.
local M = {}

local KNOWN_TEMPLATES = {
	NineSlicePanelTemplate = true, DialogBorderDarkTemplate = true, UIPanelCloseButtonNoScripts = true, PanelTabButtonTemplate = true, SharedButtonSmallTemplate = true, SharedButtonLargeTemplate = true,
	InputBoxTemplate = true, SearchBoxTemplate = true,
	UICheckButtonTemplate = true, MoneyInputFrameTemplate = true, WowScrollBoxList = true,
	MinimalScrollBar = true, InsetFrameTemplate = true,
	DeadmarkToastTemplate = true,
}

function M.install(c, G)
	local frameMeta = {}
	local function object(kind, name, parent)
		local o = setmetatable({ kind = kind, name = name, parent = parent, events = {}, scripts = {}, shown = true, enabled = true, w = 0, h = 0, points = {}, children = {} }, frameMeta)
		if parent and rawget(parent, "children") then
			parent.children[#parent.children + 1] = o
		end
		return o
	end
	local methods = {}
	function methods:RegisterEvent(e) self.events[e] = true end
	function methods:RegisterUnitEvent(e) self.events[e] = true end
	function methods:UnregisterEvent(e) self.events[e] = nil end
	function methods:SetScript(s, fn) self.scripts[s] = fn end
	function methods:GetScript(s) return self.scripts[s] end
	function methods:HookScript(s, fn)
		local old = self.scripts[s]
		self.scripts[s] = function(...) if old then old(...) end fn(...) end
	end
	function methods:Show() if not self.shown then self.shown = true if self.scripts.OnShow then self.scripts.OnShow(self) end end end
	function methods:Hide() if self.shown then self.shown = false if self.scripts.OnHide then self.scripts.OnHide(self) end end end
	function methods:SetShown(v) if v then self:Show() else self:Hide() end end
	function methods:IsShown() return self.shown end
	function methods:IsVisible() return self.shown and (not self.parent or not self.parent.IsVisible or self.parent:IsVisible()) end
	function methods:SetText(t) self.text = t end
	function methods:SetFormattedText(f, ...) self.text = f:format(...) end
	function methods:GetText() return self.text or "" end
	function methods:SetEnabled(v) self.enabled = v and true or false end
	function methods:Enable() self.enabled = true end
	function methods:Disable() self.enabled = false end
	function methods:IsEnabled() return self.enabled end
	function methods:SetChecked(v) self.checked = v and true or false end
	function methods:GetChecked() return self.checked or false end
	function methods:SetSize(w, h) self.w, self.h = w, h end
	function methods:SetWidth(w) self.w = w end
	function methods:SetHeight(h) self.h = h end
	function methods:GetWidth() return self.w end
	function methods:GetHeight() return self.h end
	function methods:GetStringHeight() return M.measure and M.measure(self) or 14 end
	function methods:GetStringWidth() return #(self.text or "") * 6 end
	function methods:SetAllPoints(to)
		to = to or self.parent
		self.points = { { "TOPLEFT", to, "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", to, "BOTTOMRIGHT", 0, 0 } }
	end
	function methods:ClearAllPoints() self.points = {} end
	function methods:SetPoint(point, a, b, x, y)
		if type(a) == "number" or a == nil then a, b, x, y = self.parent, point, a, b
		elseif type(b) == "number" then b, x, y = point, b, x end
		assert(type(point) == "string" and a ~= self, "bad anchor")
		self.points[#self.points + 1] = { point, a, b or point, x or 0, y or 0 }
	end
	function methods:SetTextColor(r, g, b) self.color = { r, g, b } end
	function methods:SetVertexColor(r, g, b) self.tint = { r, g, b } end
	function methods:SetColorTexture(r, g, b, a) self.solid = { r, g, b, a or 1 } end
	function methods:SetTexture(t) self.file, self.atlas = t, nil end
	function methods:SetAlpha(a) self.alpha = a end
	function methods:SetBlendMode(m) self.blend = m end
	function methods:SetJustifyH(j) self.justify = j end
	function methods:SetMaxLines(n) self.maxLines = n end
	function methods:SetOwner() end
	function methods:SetNumber(n) self.text = tostring(n) end
	function methods:GetNumber() return tonumber(self.text) or 0 end
	function methods:GetParent() return self.parent end
	function methods:GetFrameLevel() return 1 end
	function methods:GetPoint() return "CENTER", nil, "CENTER", 0, 0 end
	function methods:GetCenter() return 500, 400 end
	function methods:GetEffectiveScale() return 1 end
	function methods:IsMouseOver() return false end
	function methods:GetCanvas() return self.canvas end
	function methods:GetMapID() return c.mapShown end
	function methods:GetCanvasScale() return 5 end
	function methods:OnMapChanged() end
	function methods:OnCanvasScaleChanged() end
	function methods:GetLeft() return 100 end
	function methods:GetTop() return 500 end
	function methods:GetUnboundedStringWidth() return #(self.text or "") * 6 end
	function methods:GetTextWidth() return #(self.text or "") * 6 end
	function methods:GetScale() return self.isCanvas and 2 or 1 end
	function methods:GetPushedTexture() return self:CreateTexture() end
	function methods:SetAtlas(a) assert(type(a) == "string") self.atlas, self.file = a, nil end
	function methods:CreateTexture(_, layer, _, sub) local o = object("Texture", nil, self) o.layer, o.sub = layer or "ARTWORK", sub return o end
	function methods:CreateMaskTexture() return object("Mask", nil, self) end
	function methods:CreateFontString(_, layer, font) assert(font, "no font") local o = object("FontString", nil, self) o.layer, o.font = layer or "ARTWORK", font return o end
	function methods:CreateAnimationGroup() return object("AnimationGroup", nil, self) end
	-- Started on something hidden, the game's animation stays at its first step.
	function methods:Restart()
		local at = self.parent
		while at do
			if at.IsShown and not at:IsShown() then c.stuck = (c.stuck or 0) + 1 return end
			at = at.parent
		end
		c.played = (c.played or 0) + 1
	end
	function methods:CreateAnimation() return object("Animation", nil, self) end
	function methods:Click() if self.enabled then self.scripts.OnClick(self, "LeftButton") end end
	function methods:SetDataProvider(p)
		self.provider = p
		-- Shows every row, as a very tall list would.
		self.drawnRows, self.children = {}, {}
		for i, data in ipairs(p.list) do
			local row = object("Button", nil, self)
			row.index = i
			self.drawnRows[i] = row
			self.view.init(row, data)
		end
	end
	function methods:ForEachFrame(fn) for i, row in ipairs(self.drawnRows or {}) do fn(row, self.provider.list[i]) end end
	function methods:ScrollToBegin() self.scrolledToTop = true end
	-- The game's own menus crashed the client, so no code may open one.
	function methods:SetupMenu()
		error("the game's menus are off limits")
	end
	frameMeta.__index = function(self, key)
		if methods[key] then return methods[key] end
		if key == "portrait" or type(key) == "string" and key:find("^%u") then
			-- Methods we do not care about, and the parts a template brings.
			if key:find("^Set") or key:find("^Clear") or key:find("^Enable") or key:find("^Register") or key:find("^Start")
				or key:find("^Stop") or key:find("^Add") or key:find("^Play") or key:find("^Raise") or key:find("^Lock")
				or key:find("^Unlock") or key:find("^Highlight") or key:find("^Get") or key:find("^Generate") or key:find("^Is") or key == "FullUpdate" then
				return function() end
			end
			local part = object("Part", key, self)
			rawset(self, key, part)
			return part
		end
	end

	G.CreateFrame = function(kind, name, parent, template)
		if template then
			for one in template:gmatch("[^,%s]+") do
				assert(KNOWN_TEMPLATES[one], "unknown template " .. one)
			end
		end
		local f = object(kind, name, parent)
		c.frames[#c.frames + 1] = f
		f.template = template
		if template == "MoneyInputFrameTemplate" then
			for _, part in ipairs({ "gold", "silver", "copper" }) do f[part] = object("EditBox", nil, f) end
		end
		-- As UI/Toast.xml says.
		if template == "DeadmarkToastTemplate" then f.shown, f.Dead, f.Paid = false, false, false end
		if name then G[name] = f end
		return f
	end
	G.UIParent = object("Frame", "UIParent")
	G.GameTooltip = object("GameTooltip", "GameTooltip")
	G.Minimap = object("Frame", "Minimap", G.UIParent)
	G.Minimap.w = 200
	G.GetCursorPosition = function() return 600, 400 end
	G.AlertFrame_OnClick = function(_, button) return button == "RightButton" end
	G.AlertFrame_SetDuration = function() end
	G.SetPortraitTexture = function(art, unit) art.atlas, art.file = nil, 'portrait:' .. unit end
	G.C_Texture = { GetAtlasInfo = function(a) return { width = 1, height = 1, name = a } end }
	G.GetClassAtlas = function(c) return 'classicon-' .. c end
	G.GetRaceAtlas = function(r, s, big) return 'raceicon' .. (big and '128' or '') .. '-' .. (r == 'scourge' and 'undead' or r) .. '-' .. s end
	G.RAID_CLASS_COLORS = setmetatable({}, { __index = function() return { r = 0.67, g = 0.83, b = 0.45 } end })
	G.YES, G.NO, G.CANCEL = "Yes", "No", "Cancel"
	G.UISpecialFrames = {}
	G.NineSliceUtil = { ApplyIdenticalCornersLayout = function() end }
	G.UIPanelCloseButton_SetBorderAtlas = function() end
	G.EventUtil = { ContinueOnAddOnLoaded = function(_, fn) fn() end }
	c.plates = {}
	G.C_NamePlate = { GetNamePlateForUnit = function(unit)
		if not c.plates[unit] then
			c.plates[unit] = object("Frame", nil, G.UIParent)
			-- An unknown name would come back as a method.
			c.plates[unit].unitFrame, c.plates[unit].TPFrame = false, false
		end
		return c.plates[unit]
	end }
	G.WorldMapFrame = object("Frame", "WorldMapFrame", G.UIParent)
	G.WorldMapFrame.shown = false
	G.WorldMapFrame.canvas = object("Frame", nil, G.WorldMapFrame)
	G.WorldMapFrame.canvas.isCanvas = true
	G.WorldMapFrame.canvas.w, G.WorldMapFrame.canvas.h = 1000, 600
	G.SlashCmdList = {}
	G.StaticPopupDialogs = {}
	G.StaticPopup_Show = function(which, a, b, data) c.popup = { which = which, data = data, text = a } end
	G.PanelTemplates_SetNumTabs = function() end
	G.PanelTemplates_SetTab = function(f, id) f.selectedTab = id end
	G.MoneyInputFrame_GetCopper = function(f) return f.amount or 0 end
	G.MoneyInputFrame_SetCopper = function(f, v) f.amount = v end
	G.MoneyInputFrame_ResetMoney = function(f) f.amount = 0 end
	G.MoneyInputFrame_SetPreviousFocus = function(f, box) f.previousFocus = box end
	G.MoneyInputFrame_SetNextFocus = function(f, box) f.nextFocus = box end
	G.GetMoneyString = function(v) return math.floor(v / 10000) .. "g" end
	G.CreateDataProvider = function(list) return { list = list } end
	local function view()
		local v = {}
		function v:SetElementInitializer(_, fn) self.init = fn end
		function v:SetElementExtent(e) self.extent = e end
		function v:SetElementSize(w, h) self.size = { w, h } end
		function v:SetElementSizeCalculator() end
		function v:SetPadding() end
		return v
	end
	G.CreateScrollBoxListGridView, G.CreateScrollBoxListLinearView = view, view
	G.ScrollUtil = {
		InitScrollBoxListWithScrollBar = function(box, _, v) box.view = v end,
		InitScrollFrameWithScrollBar = function() end,
		AddManagedScrollBarVisibilityBehavior = function() end,
	}
	G.ScrollBoxConstants = { RetainScrollPosition = true }
	G.CreateColor = function(r, g, b) return { r = r, g = g, b = b, GetRGB = function() return r, g, b end } end
	c.shots = 0
	G.Screenshot = function() c.shots = c.shots + 1 end
	G.PlaySound = function(id) assert(type(id) == "number", "no such sound") c.sound = id end
	G.SOUNDKIT = setmetatable({}, { __index = function(_, k) return #k end })
	-- What the game's stack does while something has switched it off: keep it.
	G.AlertFrame_ShowNewAlert = function(f) c.toasts = (c.toasts or 0) + 1 f:Show() end
	G.AlertFrame = {
		AreAlertsEnabled = function() return not c.alertsOff end,
		AddQueuedAlertFrameSubSystem = function(_, _, setUp)
			return { AddAlert = function(_, ...) if c.alertsOff then return end c.toasts = (c.toasts or 0) + 1 c.toastSaid = select(2, ...) local f = object("Button") f.Dead, f.Paid = false, false setUp(f, ...) end }
		end,
	}
	G.TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) c.tooltip = fn end }
	G.Enum = { TooltipDataType = { Unit = 2 } }
	c.menus = {}
	G.Menu = { ModifyMenu = function(tag, fn) c.menus[tag] = fn end }
	c.options = {}
	G.MinimalSliderWithSteppersMixin = { Label = { Right = 2 } }
	G.Settings = {
		RegisterVerticalLayoutCategory = function() return { GetID = function() return 7 end }, {} end,
		RegisterProxySetting = function(_, name, _, _, _, get, set) c.options[name] = { get = get, set = set } return c.options[name] end,
		CreateCheckbox = function() return {} end, RegisterAddOnCategory = function() end, OpenToCategory = function() end,
		CreateSliderOptions = function(low, high, rate)
			return { low = low, high = high, rate = rate, SetLabelFormatter = function(self, _, fn) self.format = fn end }
		end,
		CreateSlider = function(_, setting, options)
			setting.slider = options
			return { SetParentInitializer = function(_, parent, on) assert(parent) setting.on = on end }
		end,
		VarType = { Boolean = "boolean", Number = "number" },
	}
	G.LinkUtil = { RegisterLinkHandler = function(_, fn) c.link = fn end }
end

return M
