-- Deadmark: UI/Form.lua
-- Author: Josh "Kkthnx" Russell
--
-- The form to post a bounty or add gold, and the receipt.
local _, ns = ...
local L, Ledger, Contracts, Compat, Faces, UI = ns.L, ns.Ledger, ns.Contracts, ns.Compat, ns.Faces, ns.UI

local Form = { hours = 24 }
UI.Form = Form

local frame

-- What is filled in, kept while the player looks at something else. "auto" is the name
-- that we put in, which is no reason to keep it.
local draft

local function keepDraft()
	if Form.open and not Form.id then
		draft = { name = frame.target:GetText(), auto = Form.auto, copper = MoneyInputFrame_GetCopper(frame.money) }
	end
end

local PAD, WIDE = UI.PAD, UI.WIDE

local TIMES = { { 12, L["12 hours"] }, { 24, L["1 day"] }, { 48, L["2 days"] }, { 72, L["3 days"] } }

local function anybody()
	return #Faces:Recent() > 0 or #ns.Grudges:All() > 0
end

local function label(text, above, gap)
	local out = UI.Text(frame, "QuestFont", UI.INK)
	out:SetText(text)
	out:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -gap)
	return out
end

local function check(text, above, gap)
	local box = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	box:SetSize(26, 26)
	box:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -gap)
	local words = UI.Text(frame, "QuestFont", UI.INK)
	words:SetPoint("LEFT", box, "RIGHT", 4, 0)
	words:SetText(text)
	box:SetHitRectInsets(0, -(words:GetStringWidth() + 6), 0, 0)
	return box, words
end

-- The game's boxes are see-through, made for dark windows. On parchment they
-- need a dark ground for their light text.
local function darken(box)
	local ground = box:CreateTexture(nil, "BACKGROUND", nil, -8)
	ground:SetPoint("LEFT", -4, 0)
	ground:SetPoint("RIGHT", -1, 0)
	ground:SetHeight(17)
	ground:SetColorTexture(0.07, 0.05, 0.03, 0.85)
end

local function input(above, name)
	local box = CreateFrame("EditBox", name, frame, "InputBoxTemplate")
	box:SetAutoFocus(false)
	box:SetSize(WIDE - 6, UI.ROW)
	box:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 6, -2)
	box:SetScript("OnEnterPressed", box.ClearFocus)
	darken(box)
	return box
end

function Form:Build(parent)
	frame = CreateFrame("Frame", nil, parent)
	frame:SetAllPoints()
	frame:Hide()
	frame.sheet = UI.SheetHead(frame)

	-- An empty line at the left edge that everything hangs from.
	local start = CreateFrame("Frame", nil, frame)
	start:SetSize(WIDE, 1)
	start:SetPoint("TOPLEFT", PAD, -140)

	frame.targetLabel = label(L["Who is wanted?"], start, 2)
	frame.target = input(frame.targetLabel)
	frame.target:SetMaxLetters(60)
	frame.target:SetWidth(WIDE - 6 - UI.ROW - 6)
	frame.target:SetScript("OnTextChanged", function()
		self:DrawHead()
	end)
	frame.met = CreateFrame("Button", nil, frame)
	frame.met:SetSize(UI.ROW, UI.ROW)
	frame.met:SetPoint("LEFT", frame.target, "RIGHT", 6, 0)
	frame.met:SetNormalAtlas("common-dropdown-a-button")
	frame.met:SetPushedAtlas("common-dropdown-a-button-pressedhover")
	frame.met:SetHighlightAtlas("common-dropdown-a-button-hover")
	frame.met:SetDisabledAtlas("common-dropdown-a-button-disabled")
	frame.met:SetScript("OnClick", function(button)
		-- Killers first, then whoever crossed the player's way.
		local options, listed = {}, {}
		local function add(name, text, face)
			if #options < 12 and not listed[Compat.Key(name)] then
				listed[Compat.Key(name)] = true
				options[#options + 1] = { name, ("%s, %s"):format(name, text), face }
			end
		end
		for i, grudge in ipairs(ns.Grudges:All()) do
			if i <= 5 then
				add(grudge.name, L["killed you"], grudge.look or {})
			end
		end
		for _, face in ipairs(Faces:Recent()) do
			add(face.name, UI.Look(face), face)
		end
		UI.Choose(button, options, nil, function(name)
			frame.target:SetText(name)
		end)
	end)
	frame.met:SetScript("OnEnter", function(button)
		UI.Tip(button, L["Enemies you met"], not anybody() and L["Nobody yet. Target an enemy or see their nameplate."] or L["Who killed you, then the latest enemies you targeted, pointed at or saw a nameplate of since you logged in."])
	end)
	frame.met:SetScript("OnLeave", UI.HideTip)
	frame.met:SetMotionScriptsWhileDisabled(true)

	local below = CreateFrame("Frame", nil, frame)
	below:SetSize(WIDE, 1)
	below:SetPoint("TOPLEFT", frame.targetLabel, "BOTTOMLEFT", 0, -30)
	frame.moneyLabel = label(L["Reward"], below, 6)
	frame.money = CreateFrame("Frame", "DeadmarkMoney", frame, "MoneyInputFrameTemplate")
	frame.money:SetPoint("TOPLEFT", frame.moneyLabel, "BOTTOMLEFT", 6, -4)
	for _, part in ipairs({ "gold", "silver", "copper" }) do
		darken(frame.money[part])
	end

	local post = CreateFrame("Frame", nil, frame)
	post:SetSize(WIDE, 1)
	post:SetPoint("TOPLEFT", frame.moneyLabel, "BOTTOMLEFT", 0, -28)
	frame.timeLabel = label(L["Runs for"], post, 8)
	frame.time = UI.Chooser(frame, 130, TIMES, function()
		return self.hours
	end, function(hours)
		self.hours = hours
	end)
	frame.time:SetPoint("RIGHT", frame, "TOPLEFT", PAD + WIDE, 0)
	frame.time:SetPoint("TOP", frame.timeLabel, "TOP", 0, 6)
	frame.solo, frame.soloText = check(L["The hunter must be alone"], frame.timeLabel, 10)
	frame.world, frame.worldText = check(L["Only in the open world"], frame.solo, 0)
	frame.noteLabel = label(L["Note (optional)"], frame.world, 6)
	frame.note = input(frame.noteLabel)
	-- The limit counts the closing byte of the string too.
	frame.note:SetMaxBytes(Ledger.NOTE_BYTES + 1)
	frame.target:SetScript("OnTabPressed", function()
		(IsShiftKeyDown() and frame.note or frame.money.gold):SetFocus()
	end)
	frame.note:SetScript("OnTabPressed", function()
		(IsShiftKeyDown() and frame.money.copper or frame.target):SetFocus()
	end)
	for _, part in ipairs({ "gold", "silver", "copper" }) do
		frame.money[part]:HookScript("OnTextChanged", function()
			self:DrawPurse()
		end)
	end

	frame.promise = UI.Text(frame, "QuestFontNormalSmall", UI.FADED)
	frame.promise:SetPoint("BOTTOMLEFT", PAD, 72)
	frame.promise:SetWidth(WIDE)
	frame.promise:SetText(L["This is a promise. The gold stays in your bags, and you pay the hunter by trade or mail within two days of the kill. Everybody sees whether you did."])
	frame.problem = UI.Text(frame, "QuestFontNormalSmall", UI.BLOOD, "CENTER")
	frame.problem:SetPoint("BOTTOMLEFT", frame.promise, "TOPLEFT", 0, 6)
	frame.problem:SetWidth(WIDE)

	frame.go = UI.Button(frame, "", 176, function()
		self:Submit()
	end, true)
	frame.go:SetPoint("BOTTOMLEFT", PAD, 30)
	local back = UI.Button(frame, CANCEL, 96, function()
		if not self.id then
			self.open, draft = nil, nil
		end
		UI.Detail:CloseForm(self.id)
	end, true)
	back:SetPoint("LEFT", frame.go, "RIGHT", 8, 0)
end

-- The picture follows the name while it is typed.
function Form:DrawHead()
	local name = Compat.TypedName(frame.target:GetText())
	local face = Faces:Show(name)
	local text = name == "" and L["Target an enemy, type a name, or pick somebody you met."] or not face and L["Not seen yet. The picture comes once somebody sees them."] or nil
	if not self.id and Contracts:OwnBountyOn(name) then
		text = L["You already have a bounty on this player. Add gold to that one."]
	end
	frame.sheet:Draw(self.id and L["ADD GOLD"] or L["POST A BOUNTY"], name, face, text)
end

-- A promise of gold that is not there is allowed, but the player should know.
function Form:DrawPurse()
	local carried = GetMoney()
	if MoneyInputFrame_GetCopper(frame.money) > carried then
		frame.problem:SetText(L["You carry %s right now."]:format(UI.Money(carried)))
		frame.poor = true
	elseif frame.poor then
		frame.problem:SetText("")
		frame.poor = nil
	end
end

function Form:SetShown(shown)
	frame:SetShown(shown and true or false)
end

local function setMode(self, id)
	self.id = id
	for _, region in ipairs({ "targetLabel", "target", "met", "timeLabel", "time", "solo", "soloText", "world", "worldText", "noteLabel", "note" }) do
		frame[region]:SetShown(not id)
	end
	frame.met:SetEnabled(anybody())
	frame.problem:SetText("")
	MoneyInputFrame_ResetMoney(frame.money)
	MoneyInputFrame_SetPreviousFocus(frame.money, not id and frame.target or nil)
	MoneyInputFrame_SetNextFocus(frame.money, not id and frame.note or nil)
end

-- The enemy the player has targeted, if any.
local function currentEnemy()
	if UnitExists("target") and Compat.IsEnemyPlayer("target") then
		return Compat.UnitName("target"), Compat.UnitGUID("target")
	end
end

function Form:Post(target)
	keepDraft()
	local kept = draft
	local typed = kept and Compat.TypedName(kept.name) or ""
	local ours = kept and typed == (kept.auto or "")
	local filled = kept and (kept.copper > 0 or frame.note:GetText() ~= "" or frame.solo:GetChecked() or frame.world:GetChecked())
	-- The name of an old target gives way to whoever is targeted now. One the player
	-- asked for stays, once there is more than the name.
	local wanted = target or ours and not (filled and self.chosen) and currentEnemy() or nil
	local other = wanted and typed ~= "" and not Ledger.Same(typed, wanted)
	if other or ours and not filled then
		kept = nil
	end
	local name = wanted or kept and typed ~= "" and kept.name or currentEnemy() or ""
	setMode(self, nil)
	self.open = true
	self.chosen = target ~= nil or kept ~= nil and self.chosen
	self.auto = kept and typed ~= "" and kept.auto or Compat.TypedName(name)
	frame.go:SetText(L["Post bounty"])
	frame.moneyLabel:SetText(L["Reward, up to %d gold"]:format(Ledger.MAX_REWARD / 10000))
	frame.target:SetText(name)
	self:DrawHead()
	if kept then
		MoneyInputFrame_SetCopper(frame.money, kept.copper)
		return
	end
	frame.note:SetText("")
	frame.solo:SetChecked(false)
	frame.world:SetChecked(false)
end

function Form:Add(view)
	keepDraft()
	setMode(self, view.id)
	frame.go:SetText(L["Add gold"])
	frame.target:SetText(view.target)
	self:DrawHead()
	frame.moneyLabel:SetText(L["Now %s. You add:"]:format(UI.Money(view.total)))
end

function Form:Submit()
	local copper = MoneyInputFrame_GetCopper(frame.money)
	local ok, why, id
	if self.id then
		id = self.id
		ok, why = Contracts:AddGold(id, copper)
	else
		local target = Compat.TypedName(frame.target:GetText())
		local name, guid = currentEnemy()
		local ghash = guid and name and Ledger.Same(name, target) and Compat.GuidHash(guid) or ""
		local cond = (frame.solo:GetChecked() and Ledger.COND_SOLO or 0) + (frame.world:GetChecked() and Ledger.COND_WORLD or 0)
		ok, why, id = Contracts:Post(target, copper, self.hours, cond, frame.note:GetText(), ghash)
	end
	if not ok then
		frame.problem:SetText(why)
		frame.poor = nil
		return
	end
	if not self.id then
		self.open, draft = nil, nil
	end
	UI.PlaySound(SOUNDKIT.IG_BACKPACK_COIN_OK)
	UI.Detail:CloseForm(id)
	-- Only the first two pages list a new bounty.
	if not self.id and UI.page > 2 then
		UI:ShowPage(1)
	end
end

-- Receipt

local Receipt = {}
UI.Receipt = Receipt
local card

function Receipt.Text(view)
	local lines = {
		L["Deadmark receipt %s"]:format(view.id),
		L["Wanted: %s"]:format(view.target),
		L["Posted by: %s"]:format(view.poster),
	}
	ns.Payment.Describe(lines, view, view.kill)
	for _, payer in ipairs(view.payers) do
		local state = payer.settled and L["paid"] or payer.saysPaid and L["sent, not confirmed"] or L["not paid"]
		lines[#lines + 1] = ("%s: %s, %s"):format(payer.name, UI.PlainMoney(payer.owes), state)
	end
	return table.concat(lines, "\n")
end

function Receipt:Show(id)
	local view = Ledger:View(id)
	if not view or not view.kill then
		return
	end
	if not card then
		card = CreateFrame("Frame", "DeadmarkReceipt", UIParent)
		card:SetSize(500, 280)
		card:SetFrameStrata("DIALOG")
		card:EnableMouse(true)
		CreateFrame("Frame", nil, card, "DialogBorderDarkTemplate"):SetAllPoints()
		-- A crest of neither side: a receipt is for both.
		local crest = CreateFrame("Frame", nil, card)
		crest:SetFrameLevel(card:GetFrameLevel() + 20)
		crest:SetSize(210, 90)
		crest:SetPoint("BOTTOM", card, "TOP", 0, -24)
		UI.Drawing(crest, "ARTWORK", "Crest", 210):SetPoint("CENTER")
		card:SetClampRectInsets(0, 0, 66, 0)
		local close = CreateFrame("Button", nil, card, "UIPanelCloseButtonNoScripts")
		close:SetPoint("TOPRIGHT", -6, -6)
		close:SetScript("OnClick", function()
			card:Hide()
		end)
		local handle = CreateFrame("Frame", nil, card)
		handle:SetPoint("TOPLEFT")
		handle:SetPoint("TOPRIGHT", close, "TOPLEFT")
		handle:SetHeight(48)
		UI.Movable(card, handle, "receipt", "CENTER", 0, 40)
		local title = UI.Text(card, "GameFontNormalLarge", nil, "CENTER")
		title:SetPoint("TOP", 0, -28)
		title:SetText(L["Receipt"])
		tinsert(UISpecialFrames, "DeadmarkReceipt")
		local hint = UI.Text(card, "GameFontHighlight")
		hint:SetPoint("TOP", 0, -50)
		hint:SetText(L["Press Ctrl+C to copy, for Discord or a forum."])
		local box = CreateFrame("EditBox", nil, card)
		box:SetMultiLine(true)
		box:SetAutoFocus(true)
		box:SetFontObject("ChatFontNormal")
		box:SetPoint("TOPLEFT", 28, -78)
		box:SetPoint("RIGHT", -28, 0)
		box:SetScript("OnEscapePressed", function()
			card:Hide()
		end)
		-- Read only: typing puts the text back.
		box:SetScript("OnTextChanged", function(self, byUser)
			if byUser then
				self:SetText(card.text)
				self:HighlightText()
			end
		end)
		card.box = box
		-- The box does not tell how high its text is, a text does.
		card.ruler = UI.Text(card, "ChatFontNormal")
		card.ruler:SetWidth(440)
		card.ruler:Hide()
	end
	card.text = self.Text(view)
	card.box:SetText(card.text)
	card.ruler:SetText(card.text)
	card:SetHeight(112 + card.ruler:GetStringHeight())
	card:Show()
	card.box:SetFocus()
	card.box:HighlightText()
end
