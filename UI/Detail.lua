-- Deadmark: UI/Detail.lua
-- Author: Josh "Kkthnx" Russell
--
-- The large sheet on the right: a contract, lost records, a player's record, a
-- grudge, or the first words for a newcomer.
local _, ns = ...
local L, Ledger, Contracts, Compat, Faces, UI = ns.L, ns.Ledger, ns.Contracts, ns.Compat, ns.Faces, ns.UI

local Detail = {}
UI.Detail = Detail

local PAD, WIDE, PHOTO = UI.PAD, UI.WIDE, 80
local MAX_ROWS, MAX_BUTTONS, MAX_PAYERS, STEPS = 24, 7, 4, 4
local sheet, tall

local TONE = { good = UI.MOSS, bad = UI.BLOOD, none = UI.INK }

-- The top of every sheet: photo at the left, who it is at the right.
local Head = {}

function Head:Draw(head, name, face, text, unit, icon)
	self.head:SetText(head)
	self.name:SetFontObject("QuestFont_Huge")
	self.name:SetText(name)
	-- A name of two lines gets smaller letters, and the guild gives way.
	local long = self.name:GetStringHeight() > 28
	if long then
		self.name:SetFontObject("QuestFont_Large")
	end
	UI.Color(self.name, UI.INK)
	if icon then
		self.picture:SetIcon(icon)
	else
		self.picture:SetFace(face, unit)
	end
	self.look:SetText(text or UI.Look(face))
	self.guild:SetText(not text and not long and face and face.guild ~= "" and ("<%s>"):format(face.guild) or "")
end

function UI.SheetHead(parent)
	local top = CreateFrame("Frame", nil, parent)
	top:SetSize(WIDE, PHOTO)
	-- Below the burnt edge, where red cannot be read.
	top:SetPoint("TOPLEFT", PAD, -44)
	top.picture = UI.Picture(top, PHOTO)
	top.picture:SetPoint("TOPLEFT")
	local width = WIDE - PHOTO - 16
	top.head = UI.OneLine(UI.Text(top, "QuestFont_Large", UI.BLOOD))
	top.head:SetPoint("TOPLEFT", PHOTO + 16, 0)
	top.head:SetWidth(width)
	top.name = UI.Text(top, "QuestFont_Huge", UI.INK)
	top.name:SetPoint("TOPLEFT", top.head, "BOTTOMLEFT", 0, -3)
	top.name:SetWidth(width)
	top.name:SetMaxLines(2)
	top.look = UI.Text(top, "QuestFontNormalSmall", UI.INK)
	top.look:SetPoint("TOPLEFT", top.name, "BOTTOMLEFT", 0, -4)
	top.look:SetWidth(width)
	top.look:SetMaxLines(3)
	top.guild = UI.OneLine(UI.Text(top, "QuestFontNormalSmall", UI.FADED))
	top.guild:SetPoint("TOPLEFT", top.look, "BOTTOMLEFT", 0, -2)
	top.guild:SetWidth(width)
	top.Draw = Head.Draw
	return top
end

local function buildSteps(page)
	page.steps = {}
	local names = { L["Posted"], L["Hunted"], L["Killed"], L["Paid"] }
	local width = (WIDE - (STEPS - 1) * 4) / STEPS
	for i = 1, STEPS do
		local bar = page:CreateTexture(nil, "ARTWORK")
		bar:SetSize(width, 5)
		bar:SetPoint("TOPLEFT", PAD + (i - 1) * (width + 4), -171)
		local text = UI.OneLine(UI.Text(page, "QuestFontNormalSmall", UI.INK, "CENTER"))
		text:SetPoint("TOP", bar, "BOTTOM", 0, -3)
		text:SetWidth(width)
		text:SetText(names[i])
		page.steps[i] = { bar = bar, text = text, name = names[i] }
	end
end

-- done: the step where it stands. The last one has nothing after it.
local function drawSteps(page, done)
	for i, step in ipairs(page.steps) do
		step.bar:SetShown(done ~= nil)
		step.text:SetShown(done ~= nil)
		if done then
			-- A tick for what is behind us, so that it is not told by colour alone.
			local past = i < done or done == STEPS
			local color = past and UI.MOSS or i == done and UI.AMBER or UI.FADED
			local bar = i == done and not past and UI.GOLD or color
			step.bar:SetColorTexture(bar[1], bar[2], bar[3], i > done and 0.3 or 0.9)
			step.text:SetText((past and "|A:common-icon-checkmark:10:10|a " or "") .. step.name)
			if UI.IsCut(step.text) then
				step.text:SetText(step.name)
			end
			UI.Color(step.text, color)
		end
	end
end

-- height: of the sheet, which its anchors make.
function Detail:Build(parent, height)
	sheet, tall = parent, height
	local paper = UI.Art(parent, "BACKGROUND", "warboard-parchment")
	paper:SetAllPoints()

	local page = CreateFrame("Frame", nil, parent)
	page:SetAllPoints()
	sheet.page = page
	page.top = UI.SheetHead(page)
	page.state = UI.OneLine(UI.Text(page, "QuestFont", UI.INK, "RIGHT"))
	page.state:SetPoint("TOPRIGHT", page, "TOPLEFT", PAD + WIDE, -145)
	page.sum = UI.OneLine(UI.Text(page, "QuestFont_Huge", UI.INK))
	page.sum:SetPoint("TOPLEFT", PAD, -142)
	buildSteps(page)
	-- Pales the photo under a stamp, or the ink is lost on a dark one.
	page.wash = page.top.picture:CreateTexture(nil, "ARTWORK", nil, 5)
	page.wash:SetAllPoints()
	page.wash:SetColorTexture(0.86, 0.74, 0.52, 0.6)
	page.dead = UI.Stamp(page.top.picture, "Dead", 104, 6)
	page.dead:SetPoint("CENTER", 0, -2)
	page.paidSmall = UI.Stamp(page.top.picture, "Paid", 104, 6)
	page.paidSmall:SetPoint("CENTER", 0, -2)
	page.paid = UI.Stamp(page, "Paid", 176)
	page.line = page:CreateTexture(nil, "ARTWORK")
	page.line:SetColorTexture(UI.FADED[1], UI.FADED[2], UI.FADED[3], 0.45)
	page.line:SetSize(WIDE, 1)

	-- A deal with many payers has more rows than the sheet has room for.
	page.scroll = CreateFrame("ScrollFrame", nil, page)
	page.scroll:SetWidth(WIDE)
	page.facts = CreateFrame("Frame", nil, page.scroll)
	page.facts:SetSize(WIDE, 1)
	page.facts:SetPoint("TOPLEFT")
	page.scroll:SetScrollChild(page.facts)
	local bar = CreateFrame("EventFrame", nil, page, "MinimalScrollBar")
	bar:SetPoint("TOPLEFT", page.scroll, "TOPRIGHT", 4, 0)
	bar:SetPoint("BOTTOMLEFT", page.scroll, "BOTTOMRIGHT", 4, 0)
	ScrollUtil.InitScrollFrameWithScrollBar(page.scroll, bar)
	bar:SetHideIfUnscrollable(true)
	page.rows = {}
	for i = 1, MAX_ROWS do
		local label = UI.Text(page.facts, "QuestFontNormalSmall", UI.FADED)
		local value = UI.Text(page.facts, "QuestFontNormalSmall", UI.INK)
		label:SetWidth(92)
		value:SetWidth(WIDE - 98)
		value:SetPoint("TOPLEFT", label, "TOPRIGHT", 6, 0)
		page.rows[i] = { label = label, value = value }
	end
	page.buttons = {}
	for i = 1, MAX_BUTTONS do
		local button = UI.Button(page, "", 136, function(self)
			self.action(self)
		end, i == 1)
		page.buttons[i] = button
	end
	-- What the last click did, why it did nothing, or why a button is missing.
	page.problem = UI.Text(page, "QuestFontNormalSmall", UI.BLOOD, "CENTER")
	page.problem:SetWidth(WIDE)

	UI.Form:Build(parent)
	self:ShowNothing()
end

-- Selection

local function show(id, player, form, grudge)
	Detail.id, Detail.player, Detail.form, Detail.grudge = id, player, form, grudge
	Detail.why, Detail.good = nil, nil
	sheet.page:SetShown(not form)
	sheet.page.scroll:SetVerticalScroll(0)
	UI.Form:SetShown(form)
end

function Detail:ShowNothing()
	show()
end

function Detail:ShowContract(id)
	show(id)
	ns.Net:Verify(id)
end

function Detail:ShowPlayer(key)
	show(nil, key)
end

-- Somebody who killed the player.
function Detail:ShowGrudge(name)
	show(nil, nil, nil, name)
end

function Detail:ShowPost(target)
	show(nil, nil, true)
	UI.Form:Post(target)
	UI:Refresh()
end

-- Contents

-- Where a contract stands for the player. What was said about the last step is
-- out of date once this changes.
local function stage(view)
	local payer = view and Contracts:Role(view).payer
	return view and view.state .. (payer and payer.saysPaid and "+" or "")
end

-- Shows how an action of the rules went. good: what to say when it worked.
local function try(good, ok, why)
	Detail.why, Detail.good = not ok and why or nil, ok and good or nil
	local view = Detail.id and Ledger:View(Detail.id)
	Detail.saidAt = stage(view)
	if ok then
		UI.PlaySound(SOUNDKIT.IG_QUEST_LIST_OPEN)
	end
	UI:Refresh()
end

local function conditions(cond)
	local solo, world = cond % 2 == 1, cond >= 2
	if solo and world then
		return L["alone, in the open world"]
	elseif solo then
		return L["alone"]
	elseif world then
		return L["in the open world"]
	end
	return L["any kill counts"]
end

local function withTrust(name)
	return ("%s (%s)"):format(name, (UI.PayText(ns.Reputation:Of(name))))
end

local function contractFacts(view)
	local facts = {}
	local function add(label, value, tone)
		if value and value ~= "" and #facts < MAX_ROWS then
			facts[#facts + 1] = { label, value, tone }
		end
	end
	local now = Compat.Now()
	if view.contract.note ~= "" then
		add(L["Note"], view.contract.note)
	end
	add(L["Posted by"], withTrust(view.poster))
	if #view.payers > 1 then
		add(L["Payers"], L["%d, each pays their own part"]:format(#view.payers))
	end
	if view.active then
		add(L["Conditions"], conditions(view.contract.cond))
		add(L["Ends in"], UI.Duration(view.contract.expires - now))
		if view.claim then
			add(L["Hunter"], L["%s, claim: %s left"]:format(view.claim.author, UI.Duration(view.claim.ends - now)))
		end
		local seen = ns.Sightings:Of(view.target)
		if seen then
			local source = seen.by == ns.me and L["Seen by you"] or seen.relayed and L["Seen, passed on by others"] or L["Seen by others"]
			add(source, ("%s, %s"):format(UI.Place(seen.map, seen.x, seen.y) or L["unknown place"], UI.Ago(seen.at)), "bad")
		end
	end
	if view.kill then
		local rec = view.kill.rec
		add(L["Killed by"], view.hunter)
		local place = UI.Place(rec.map, rec.x, rec.y)
		add(L["When"], place and ("%s, %s"):format(UI.Ago(rec.at), place) or UI.Ago(rec.at))
		local grade = view.kill.grade
		add(L["Kill code"], ns.Payment.Code(view))
		add(L["Proof"], grade == Ledger.WITNESSED and L["Witnessed, other players: %d"]:format(view.kill.witnesses) or grade == Ledger.RECORDED and L["Recorded by the hunter's game"] or L["Only the hunter's word"], grade == Ledger.WITNESSED and "good" or grade == Ledger.SAID and "bad" or nil)
		-- The player's own share first; the receipt has all of them.
		local payers = {}
		for _, payer in ipairs(view.payers) do
			table.insert(payers, Contracts.IsMe(payer.name) and 1 or #payers + 1, payer)
		end
		for i = 1, math.min(#payers, MAX_PAYERS) do
			local payer = payers[i]
			local text, tone = L["%s: %s, not paid"], view.overdue and "bad" or nil
			if payer.settled then
				text, tone = L["%s: %s, paid"], "good"
			elseif payer.saysPaid then
				text = L["%s: %s, sent, not confirmed"]
			end
			add(i == 1 and L["Payment"] or " ", text:format(payer.name, UI.Money(payer.owes)), tone)
		end
		if #payers > MAX_PAYERS then
			add(" ", L["and %d more, see the receipt"]:format(#payers - MAX_PAYERS))
		end
	end
	for i = 1, math.min(#(view.rivals or {}), 2) do
		local kill = view.rivals[i]
		add(i == 1 and (view.kill and L["Also reported by"] or L["Reported by"]) or " ", ("%s, %s"):format(kill.rec.author, ns.Proof.GradeText(kill.grade)))
		local place = UI.Place(kill.rec.map, kill.rec.x, kill.rec.y)
		add(" ", place and ("%s, %s"):format(UI.Ago(kill.rec.at), place) or UI.Ago(kill.rec.at))
		add(" ", L["Kill code"] .. " " .. ns.Payment.Code(view, kill))
	end
	for i = 1, math.min(#view.disputes, 2) do
		local rec = view.disputes[i]
		add(L["Dispute"], L["%s against %s"]:format(rec.author, rec.about), "bad")
	end
	if view.hearsay then
		local from = view.contract.from
		add(L["Source"], from and L["Heard from %s, the poster has not confirmed it"]:format(from) or L["Heard from others, the poster has not confirmed it"])
	end
	if view.saidCancelled then
		add(L["Rumour"], L["Somebody says it is cancelled. The poster has not confirmed it."])
	end
	if view.rumour and not view.kill then
		add(L["Rumour"], L["Somebody says that %s killed the target. Not confirmed."]:format(view.rumour))
	end
	return facts
end

-- What is still to be paid between the player and somebody. Ignoring them takes those
-- kills off the board, so it has to be said before. nil when there is nothing.
function UI.DebtsWith(name)
	local owed, owing = 0, 0
	for _, view in ipairs(Ledger:Views()) do
		local role = view.kill and not view.closed and Contracts:Role(view)
		if role and role.kill == view.kill then
			-- Without the poster the whole contract goes.
			for _, payer in ipairs(view.payers) do
				if not payer.settled and (Ledger.Same(view.poster, name) or Ledger.Same(payer.name, name)) then
					owed = owed + payer.owes
				end
			end
		elseif role and role.owes and (Ledger.Same(view.hunter, name) or Ledger.Same(view.poster, name)) then
			owing = owing + role.owes
		end
	end
	local out = ""
	if owing > 0 then
		out = out .. "\n\n" .. L["You still owe %s for a kill. Others will see it if you don't pay."]:format(UI.Money(owing))
	end
	if owed > 0 then
		out = out .. "\n\n" .. L["You are still owed %s. Those kills leave your board too."]:format(UI.Money(owed))
	end
	return out ~= "" and out or nil
end

local function confirmReceived(view, payer)
	UI.Confirm(L["Did %s pay you %s? This cannot be taken back."]:format(payer.name, UI.Money(payer.owes)), function()
		try(nil, Contracts:RecordReceived(view.id, payer.name, payer.owes, "h"))
	end)
end

local function received(view, owner)
	local open = {}
	for _, payer in ipairs(view.payers) do
		if not payer.settled then
			open[#open + 1] = payer
		end
	end
	if #open == 1 then
		confirmReceived(view, open[1])
		return
	end
	local options = {}
	for i, payer in ipairs(open) do
		options[i] = { payer, ("%s: %s"):format(payer.name, UI.Money(payer.owes)) }
	end
	UI.Choose(owner, options, nil, function(payer)
		confirmReceived(view, payer)
	end)
end

-- Who gets the gold? The poster decides when several say they made the kill.
local function pickHunter(view, owner, action)
	local list = Contracts:Payable(view)
	if #list == 1 then
		action(list[1].rec.author)
		return
	end
	local options = {}
	for i, kill in ipairs(list) do
		options[i] = { kill.rec.author, ("%s (%s)"):format(kill.rec.author, ns.Proof.GradeText(kill.grade)) }
	end
	UI.Choose(owner, options, nil, action)
end

function Detail.Pin(name)
	local seen = ns.Sightings:Of(name)
	if not seen or not C_Map.CanSetUserWaypointOnMap(seen.map) then
		return nil, L["This map cannot hold a pin."]
	end
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(seen.map, seen.x, seen.y))
	C_SuperTrack.SetSuperTrackedUserWaypoint(true)
	return true
end

-- One chat line. Players with the addon see a link in it, others the name.
function Detail.ShareText(view)
	local face, seen = Faces:Show(view.target), ns.Sightings:Of(view.target)
	local text = L["WANTED: %s%s. Reward %s, posted by %s."]:format(ns.Links.Tag(view), face and ", " .. UI.Look(face) or "", UI.PlainMoney(view.total), view.poster)
	if seen then
		local more = text .. " " .. L["Seen in %s, %s."]:format(UI.Place(seen.map, seen.x, seen.y) or L["unknown place"], UI.Ago(seen.at))
		-- The chat takes 255 bytes.
		text = #more <= 255 and more or text
	end
	return text
end

-- What the player can do now, most likely first.
local function contractActions(view)
	local id, role, out = view.id, Contracts:Role(view), {}
	local function add(text, action, danger)
		out[#out + 1] = { text, action, danger }
	end
	-- Always in its place: if it came and went with a sighting, the buttons
	-- would move under the mouse.
	local function pin()
		if ns.Sightings:Of(view.target) then
			add(L["Pin on map"], function()
				try(L["Pinned on your map."], Detail.Pin(view.target))
			end)
		else
			add(L["Not seen yet"])
		end
	end
	local function pay()
		if #Contracts:Payable(view) == 0 then
			return
		end
		-- Not once the hunter has confirmed: it would be paid twice.
		if not role.payer.settled then
			add(L["Fill in mail"], function(button)
				pickHunter(view, button, function(hunter)
					-- Measured on Forever: mail goes by first name only.
					UI.Confirm(L["The game delivers mail by first name only. If somebody else has the same first name as %s, they get the gold, and it does not come back. A trade is safer. Fill in the mail?"]:format(hunter), function()
						try(L["The mail is filled in. Check it and press Send."], ns.Payment:PrepareMail(id, hunter))
					end)
				end)
			end)
		end
		add(L["I have paid"], function(button)
			pickHunter(view, button, function(hunter)
				UI.Confirm(L["Did you pay %s %s? The hunter has to confirm it."]:format(hunter, UI.Money(role.payer.owes)), function()
					try(nil, Contracts:RecordPaid(id, hunter, role.payer.owes, "h"))
				end)
			end)
		end)
	end
	if view.active or view.huntable and role.holdsClaim and not role.killed then
		if role.holdsClaim then
			local function renew()
				if not view.active then
					return
				end
				add(L["Renew claim"], function()
					try(L["Claim renewed."], Contracts:Claim(id))
				end)
			end
			local ending = view.claim.ends - Compat.Now() < 1800
			if ending then
				renew()
			end
			pin()
			add(L["I got the kill"], function()
				UI.Confirm(L["Report the kill by hand? Without a witness it counts only as your word, and the poster can turn it down."], function()
					try(nil, ns.Proof:SubmitByHand(id))
				end)
			end)
			add(L["Give up"], function()
				UI.Confirm(L["Give up the hunt on %s? Another hunter can claim it."]:format(view.target), function()
					try(nil, Contracts:Release(id))
				end)
			end)
			if not ending then
				renew()
			end
		elseif not role.payer and not view.claim and not Contracts.IsMe(view.target) then
			add(L["Claim the hunt"], function()
				local ok, why = Contracts:Claim(id)
				local claim = ok and Ledger:View(id).claim
				try(claim and L["The hunt is yours for %s."]:format(UI.Duration(claim.ends - Compat.Now())), ok, why)
			end)
		end
		if not role.holdsClaim and not role.killed and not Contracts.IsMe(view.target) then
			add(role.payer and L["Add gold"] or L["Pledge gold"], function()
				show(id, nil, true)
				UI.Form:Add(view)
			end)
		end
		if role.poster then
			add(L["Cancel bounty"], function()
				local question = L["Cancel the bounty on %s? A kill made before that still has to be paid."]:format(view.target)
				if ns.Net:IsBehind(id) then
					question = question .. "\n\n" .. L["Another player has news about this bounty that you don't have yet. It may be a kill. Wait a minute first."]
				end
				UI.Confirm(question, function()
					try(nil, Contracts:Cancel(id))
				end)
			end, true)
		elseif role.payer and not view.claim and not view.rivals then
			add(L["Take back pledge"], function()
				UI.Confirm(L["Take back your pledge of %s?"]:format(UI.Money(role.payer.owes)), function()
					try(nil, Contracts:Unpledge(id))
				end)
			end, true)
		end
		if not role.holdsClaim then
			pin()
		end
		pay()
	else
		pay()
		if Contracts.IsMe(view.hunter) and not view.closed and view.paid < view.total then
			add(L["I was paid"], function(button)
				received(view, button)
			end)
		end
		if Contracts:CanDispute(view) then
			local hunter = Contracts.IsMe(view.hunter)
			add(hunter and L["Report late pay"] or L["Doubt the kill"], function()
				UI.Confirm(hunter and L["Report that payment is late? Everybody on the network sees it."] or L["Say that this kill did not happen? Everybody on the network sees it, and it stays on both records."], function()
					try(nil, Contracts:Dispute(id))
				end)
			end)
		end
	end
	-- Not what the poster has not confirmed: the player would vouch for it.
	if view.active and not view.hearsay then
		add(L["Share in chat"], function()
			-- Only written into the chat box; the player sends it, or not.
			ChatFrameUtil.OpenChat(Detail.ShareText(view))
		end)
	end
	for _, rec in ipairs(view.disputes) do
		if Contracts.IsMe(rec.author) then
			add(L["Withdraw dispute"], function()
				try(nil, Contracts:WithdrawDispute(id, rec.about))
			end)
		end
	end
	if view.kill then
		add(L["Receipt"], function()
			UI.Receipt:Show(view.id)
		end)
	end
	return out
end

-- Why a player cannot hunt or pay for this one.
local function contractHint(view)
	local role = Contracts:Role(view)
	if view.closed then
		-- Others who heard of the kill in time still wait for this payment.
		return view.state == "cancelled" and #Contracts:Payable(view) > 0 and L["Killed before you cancelled. You can still pay for it."] or nil
	elseif view.rivals and role.payer and not role.poster then
		return L["Pay once the poster has picked the hunter."]
	elseif role.kill and role.kill ~= view.kill then
		return role.kill.rejected and L["The poster turned your kill down."] or L["Your kill counts only if %s pays for it."]:format(view.poster)
	elseif not view.active then
		return nil
	elseif Contracts.IsMe(view.target) then
		return L["This bounty is on you."]
	elseif role.poster and view.rivals then
		return L["%s reported a kill. It only counts if you pay."]:format(view.rivals[1].rec.author)
	elseif role.payer then
		return L["Payers cannot hunt their own bounty."]
	elseif view.claim and not role.holdsClaim then
		return L["%s hunts this one for %s more."]:format(view.claim.author, UI.Duration(view.claim.ends - Compat.Now()))
	end
end

-- what: { head, name, face, unit, icon, text, sum, state, tone, steps, facts,
-- actions, hint, quiet, dead, paid }. quiet: no large button, for something
-- rarely wanted. dead, paid: the stamps on it.
local stamped -- what the stamps on the sheet belong to
local function draw(what)
	local page, facts, actions = sheet.page, what.facts, what.actions
	page.top:Draw(what.head, what.name, what.face, what.text, what.unit, what.icon)
	page.sum:SetText(what.sum or "")
	page.state:SetText(what.state or "")
	UI.Color(page.state, TONE[what.tone or "none"])
	page.sum:SetWidth(WIDE - page.state:GetStringWidth() - 10)
	UI.Fit(page.sum, UI.INK)
	drawSteps(page, what.steps)
	local from = what.steps and 199 or (what.sum or what.state) and 169 or 138
	page.line:SetPoint("TOPLEFT", PAD, -from)
	local y = 0
	for i, row in ipairs(page.rows) do
		local fact = facts[i]
		row.label:SetShown(fact ~= nil)
		row.value:SetShown(fact ~= nil)
		if fact then
			row.label:SetText(fact[1])
			row.value:SetText(fact[2])
			UI.Color(row.value, TONE[fact[3] or "none"])
			row.label:SetPoint("TOPLEFT", 0, -y)
			y = y + math.max(row.label:GetStringHeight(), row.value:GetStringHeight()) + 6
		end
	end
	page.facts:SetHeight(math.max(1, y))
	-- One wide button for the likely thing, the others in pairs below it.
	local skip = what.quiet and #actions > 0 and 1 or 0
	local count = math.min(#actions + skip, MAX_BUTTONS)
	local pairsBelow = math.ceil((count - 1) / 2)
	for i, button in ipairs(page.buttons) do
		local action = actions[i - skip]
		button:SetShown(action ~= nil)
		if action then
			button:SetText(action[1])
			button.action = action[2]
			button:SetEnabled(action[2] ~= nil)
			button:ClearAllPoints()
			if i == 1 then
				button:SetWidth(WIDE)
				button:SetPoint("BOTTOMLEFT", PAD, 30 + pairsBelow * (UI.ROW + 4))
			else
				local place = i - 2 + skip
				-- Alone in its row it fills it, unless it takes something away.
				local alone = i == count and place % 2 == 0
				button:SetWidth(alone and not action[3] and WIDE or 136)
				button:SetPoint("BOTTOMLEFT", PAD + (alone and action[3] and 1 or place % 2) * 144, 30 + (pairsBelow - 1 - math.floor(place / 2)) * (UI.ROW + 4))
			end
		end
	end
	page.problem:SetText(Detail.why or Detail.good or what.hint or "")
	UI.Color(page.problem, Detail.why and UI.BLOOD or Detail.good and UI.MOSS or UI.FADED)
	page.problem:ClearAllPoints()
	local floor = 30 + (count > 0 and pairsBelow * (UI.ROW + 4) + (1 - skip) * 34 + 6 or 4)
	page.problem:SetPoint("BOTTOM", 0, floor)
	if page.problem:GetText() ~= "" then
		floor = floor + page.problem:GetStringHeight() + 6
	end
	page.scroll:SetPoint("TOPLEFT", PAD, -from - 9)
	page.scroll:SetPoint("BOTTOMLEFT", PAD, floor)

	-- The large stamp needs free paper under the facts. Without it the payment
	-- is stamped on the photo.
	local free = tall - from - 9 - y - floor
	local large = what.paid and free >= page.paid:GetHeight() + 8
	local mark = (what.dead or what.paid) and ("%s;%s;%s"):format(tostring(Detail.id), tostring(what.dead), tostring(what.paid)) or nil
	local again = mark ~= stamped
	stamped = mark
	page.paid:SetPoint("CENTER", page, "BOTTOM", 0, floor + free / 2)
	page.paid:Press(large or false, again)
	page.paidSmall:Press(what.paid and not large or false, again)
	page.wash:SetShown(what.dead or what.paid or false)
	page.dead:Press(what.dead and (large or not what.paid) or false, again)
end

-- The step a contract stands at, or nil when it ended another way.
local function stepsOf(view)
	if view.state == "paid" then
		return 4
	elseif view.kill then
		return 3
	elseif view.state == "claimed" then
		return 2
	end
	return view.active and 1 or nil
end

local function playerFacts(rep)
	local facts = {
		{ L["Kills"], L["%d, %d of them witnessed"]:format(rep.kills, rep.witnessed) },
		{ L["Earned"], UI.Money(rep.earned) },
		{ L["Posted"], L["Bounties: %d"]:format(rep.posted) },
		{ L["Paid out"], UI.Money(rep.paidCopper) },
	}
	if rep.paidDeals > 0 then
		facts[#facts + 1] = { L["Pays after"], UI.Duration(rep.payTime / rep.paidDeals) }
	end
	if rep.disputed > 0 then
		facts[#facts + 1] = { L["Disputes"], L["Over late payment: %d"]:format(rep.disputed), "bad" }
	end
	if rep.contested > 0 then
		facts[#facts + 1] = { L["Doubted"], L["Kills: %d"]:format(rep.contested), "bad" }
	end
	if rep.rejected > 0 then
		facts[#facts + 1] = { L["Turned down"], L["Kills by others: %d, witnessed: %d"]:format(rep.rejected, rep.rejectedSeen) }
	end
	if rep.unconfirmed > 0 then
		facts[#facts + 1] = { L["Unconfirmed"], L["Payments the hunter has not confirmed: %d"]:format(rep.unconfirmed) }
	end
	if rep.sameTarget then
		facts[#facts + 1] = { L["Notice"], L["Killed the same target three times in a day"], "bad" }
	end
	if rep.samePartner then
		facts[#facts + 1] = { L["Notice"], L["Nearly all deals are with one partner"], "bad" }
	end
	return facts
end

function Detail:Refresh()
	if self.form then
		return
	end
	local id = self.id
	local lost = id and Ledger:Lost(id)
	if lost then
		local contract = lost.C or Ledger:Contract(id)
		local facts = {}
		local names = { C = L["Your bounty"], P = L["Your pledge"], L = L["Your claim"], K = L["Your kill"], W = L["You as a witness"], S = L["Your payment"], R = L["Gold you received"], D = L["Your dispute"] }
		for _, rec in pairs(lost) do
			local text = names[rec.t] .. (rec.about and ", " .. rec.about or "") .. ((rec.reward or rec.amount) and ": " .. UI.Money(rec.reward or rec.amount) or "")
			-- Restoring one of these would undo something, so it has to say so.
			local undone = rec.off == 1
			facts[#facts + 1] = { UI.Ago(rec.ts), undone and L["%s, taken back"]:format(text) or text, undone and "bad" or nil }
			if rec.note and rec.note ~= "" then
				facts[#facts + 1] = { L["Note"], rec.note }
			end
		end
		local target = contract and contract.target
		draw({ head = L["LOST?"], name = target or L["Unknown"], face = target and Faces:Show(target), hint = L["Other players say you did this, but your game does not know it. That happens after a crash. Restore it only if it is true."], facts = facts, actions = {
			{ L["Restore"], function()
				local _, rec = next(lost)
				local from = rec.from
				Ledger:Restore(id, Compat.Now())
				if from then
					-- What others wrote came while we did not have the bounty.
					ns.Net:Fetch(from, id)
				end
				ns.Net:Hello("CHANNEL")
				UI:Refresh()
			end },
			{ L["Not mine"], function()
				Ledger:Discard(id)
				UI:Refresh()
			end },
		} })
		return
	end
	local view = id and Ledger:View(id)
	if view then
		if stage(view) ~= self.saidAt then
			self.why, self.good = nil, nil
		end
		local state, tone = UI.State(view)
		draw({
			head = L["WANTED"], name = view.target, face = Faces:Show(view.target), unit = Faces:UnitOf(view.target),
			sum = UI.Money(view.total), state = state, tone = tone, steps = stepsOf(view),
			facts = contractFacts(view), actions = contractActions(view), hint = contractHint(view),
			dead = view.kill ~= nil and view.state ~= "disputed", paid = view.state == "paid",
		})
		return
	end
	local rep = self.player and ns.Reputation:All()[self.player]
	if rep then
		local pay, tone = UI.PayText(rep)
		local actions = {}
		if not Contracts.IsMe(rep.name) then
			actions[1] = { L["Ignore player"], function()
				UI.Confirm(L["Ignore %s? Their bounties and reports leave your board and stay away. /deadmark unignore %s brings them back."]:format(rep.name, rep.name) .. (UI.DebtsWith(rep.name) or ""), function()
					Ledger:SetIgnored(rep.name, true)
					self:ShowNothing()
					UI:Refresh()
				end)
			end }
		end
		draw({
			head = L["RECORD"], name = rep.name, face = Faces:Show(rep.name), unit = Faces:UnitOf(rep.name),
			sum = L["Kills: %d"]:format(rep.kills), state = pay, tone = tone, facts = playerFacts(rep), actions = actions, quiet = true,
		})
		return
	end
	local grudge = self.grudge and ns.Grudges:Of(self.grudge)
	if grudge then
		local ids = Ledger:BountiesOn(grudge.name)
		local place = UI.Place(grudge.map, grudge.x or 0, grudge.y or 0)
		local even = grudge.evened ~= nil and grudge.evened >= grudge.times
		draw({
			head = L["GRUDGE"], name = grudge.name, face = Faces:Show(grudge.name), unit = Faces:UnitOf(grudge.name),
			sum = L["Killed you: %d"]:format(grudge.times), state = even and L["Settled"] or ids and L["Wanted"] or L["Not wanted"], tone = even and "good" or ids and "bad" or "none",
			facts = {
				{ L["Last time"], UI.Ago(grudge.at) },
				{ L["Where"], place or L["unknown place"] },
				{ L["Your revenge"], L["Kills: %d"]:format(grudge.evened or 0), even and "good" or nil },
			},
			hint = L["Only you see this list. A bounty shares what they look like, not the score."],
			actions = {
				ids and { L["Show the bounty"], function()
					UI:Select(ids[1])
				end } or { L["Post a bounty"], function()
					self:ShowPost(grudge.name)
				end },
				{ L["Forget"], function()
					UI.Confirm(L["Forget %s? The count of kills is lost."]:format(grudge.name), function()
						ns.Grudges:Forget(grudge.name)
						self:ShowNothing()
						UI:Refresh()
					end)
				end, true },
			},
		})
		return
	end
	local mine, owe, owed = ns.Reputation:Of(ns.me), 0, 0
	for _, other in ipairs(Ledger:Views()) do
		if other.kill and not other.closed then
			owe = owe + (Contracts:Role(other).owes or 0)
			if Contracts.IsMe(other.hunter) then
				owed = owed + other.total - other.paid
			end
		end
	end
	draw({ head = L["NOTICE BOARD"], name = L["Deadmark"], icon = UI.ICON, text = UI.page == 1 and L["Pick a bounty to read it, claim the hunt or add gold."] or L["Pick an entry to read it."], actions = {}, facts = {
		{ L["How it works"], L["Right-click an enemy's target frame, or click Post a bounty. A hunter claims it and gets the kill. You pay by trade or mail."] },
		{ L["Your gold"], L["It stays in your bags until you pay. No addon can hold or send gold."] },
		{ L["Trust"], L["The Reputation page shows who pays and who kills."] },
		{ L["Your record"], L["Kills: %d, earned %s"]:format(mine.kills, UI.Money(mine.earned)) },
		{ L["You owe"], owe > 0 and UI.Money(owe) or L["nothing"], owe > 0 and "bad" or nil },
		{ L["Owed to you"], owed > 0 and UI.Money(owed) or L["nothing"], owed > 0 and "good" or nil },
	} })
end

function Detail:CloseForm(id)
	show(id)
	UI:Refresh()
end
