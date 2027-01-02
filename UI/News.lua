-- Deadmark: UI/News.lua
-- Author: Josh "Kkthnx" Russell
--
-- Toasts: what happens to the player's own contracts, wanted players near, and
-- grudges. It also takes the picture of a kill.
local _, ns = ...
local L, Ledger, Contracts, Compat, Bus, UI = ns.L, ns.Ledger, ns.Contracts, ns.Compat, ns.Bus, ns.UI

local FRESH = 600 -- older things arrive while catching up; the lists show them
local toasts

-- The title is one line of 222 units, so names of players stand in the body.
-- own: shown by us, outside the game's stack, whose click code needs that stack.
-- id: a contract, or { face, open } for a toast that leads somewhere else.
-- stamp: "Dead" or "Paid", comes down on the picture.
local MIDDLE, TITLE, GAP = 47.5, 16, 3
local function setUp(frame, title, body, id, stamp, own)
	local other = type(id) == "table" and id or nil
	local contract = id and not other and Ledger:Contract(id)
	local face = other and other.face or contract and ns.Faces:Show(contract.target)
	if face then
		UI.SetFaceArt(frame.Icon, face, nil, true)
	else
		frame.Icon:SetTexture(UI.ICON)
		frame.Icon:SetTexCoord(0, 1, 0, 1)
	end
	-- A stamp cannot be read on a dark face, so that one goes pale.
	frame.Paper:SetShown(stamp ~= nil)
	frame.Icon:SetAlpha(stamp and 0.4 or 1)
	for _, name in ipairs({ "Dead", "Paid" }) do
		if name == stamp and not frame[name] then
			frame[name] = UI.Stamp(frame, name, 58)
			frame[name]:SetPoint("CENTER", frame.Icon)
		end
		if frame[name] then
			frame[name]:Press(name == stamp)
		end
	end
	-- The frame is still hidden here, and an animation begun now would hang at
	-- its first step, where the stamp cannot be seen.
	if stamp then
		Bus:After(0, function()
			if frame:IsVisible() and frame[stamp]:IsShown() then
				frame[stamp]:Press(true, true)
			end
		end)
	end
	frame.Title:SetText(title)
	UI.Color(frame.Title, UI.BLOOD)
	frame.Body:SetText(body)
	UI.Color(frame.Body, UI.INK)
	frame.Title:ClearAllPoints()
	frame.Title:SetPoint("TOPLEFT", 107, (TITLE + GAP + frame.Body:GetStringHeight()) / 2 - MIDDLE)
	AlertFrame_SetDuration(frame, 5)
	frame:SetScript("OnClick", function(self, button, down)
		-- True for a right click, which only closes it.
		if own and button == "RightButton" then
			self:Hide()
		elseif own or not AlertFrame_OnClick(self, button, down) then
			self:Hide()
			if other then
				other.open()
			else
				UI:Open(id)
			end
		end
	end)
end

-- The game holds toasts back until its "what's new" screen reports in. Where
-- that never comes we show our own; switching the game's on would taint it.
local MAX_OWN, MAX_WAITING = 2, 6
local slots, waiting = {}, {}

local function showOwn(title, body, id, stamp)
	for i = 1, MAX_OWN do
		local frame = slots[i]
		if not frame then
			frame = CreateFrame("ContainedAlertFrame", nil, UIParent, "DeadmarkToastTemplate")
			frame:SetFrameStrata("FULLSCREEN_DIALOG")
			frame:SetPoint("BOTTOM", AlertFrame, "BOTTOM", 0, (i - 1) * 99)
			frame:SetScript("OnHide", function()
				local nextOne = table.remove(waiting, 1)
				if nextOne then
					-- Not from within the hiding itself.
					Bus:After(0, function()
						showOwn(unpack(nextOne, 1, 4))
					end)
				end
			end)
			slots[i] = frame
		end
		if not frame:IsShown() then
			setUp(frame, title, body, id, stamp, true)
			AlertFrame_ShowNewAlert(frame)
			return
		end
	end
	if #waiting < MAX_WAITING then
		waiting[#waiting + 1] = { title, body, id, stamp }
	end
end

local function toast(title, body, id, kit, stamp)
	if not toasts or not ns.settings:Get("toasts") then
		return
	end
	if AlertFrame:AreAlertsEnabled() or SplashFrame and SplashFrame:IsShown() then
		toasts:AddAlert(title, body, id, stamp)
	else
		showOwn(title, body, id, stamp)
	end
	UI.PlaySound(kit or SOUNDKIT.IG_QUEST_LIST_OPEN)
end

local own = {
	myKill = function(view)
		return L["Kill recorded"], L["Kill code: %s\nYou are owed %s for %s."]:format(ns.Payment.Code(view), UI.Money(view.total), view.target)
	end,
	misses = function(view)
		return L["Kill does not count"], L["You missed a condition on %s."]:format(view.target)
	end,
	taken = function(view)
		return L["Somebody else's hunt"], L["%s holds the claim. The poster may still pay you."]:format(view.claim and view.claim.author or L["Somebody else"])
	end,
	second = function(view)
		return L["Kill recorded"], L["%s reported a kill first. The poster decides who is paid."]:format(view.hunter)
	end,
	gotPaid = function(view)
		return L["Payment received"], L["For the kill of %s."]:format(view.target)
	end,
	youPaid = function(view)
		return L["Payment recorded"], L["%s was paid for %s."]:format(view.hunter, view.target)
	end,
	checkSent = function(view, hunter)
		return L["Check your payment"], L["The code in your mail is not for %s's kill of %s. Ask the hunter before you pay again."]:format(hunter, view.target)
	end,
	otherKill = function(_, sender)
		return L["Check this payment"], L["The mail from %s names another kill. If it is right, press \"I was paid\"."]:format(sender)
	end,
	wasItPaid = function(view, name)
		if not Contracts.IsMe(view.hunter) then
			-- There is no button for it before the poster has picked.
			return L["Was that the reward?"], L["%s gave you gold. If it was for %s, they have to press \"I have paid\" first."]:format(name, view.target)
		end
		return L["Was that the reward?"], L["%s gave you gold. If it was for %s, press \"I was paid\"."]:format(name, view.target)
	end,
	didYouPay = function(view, name)
		return L["Was that the reward?"], L["You gave %s gold. If it was for %s, press \"I have paid\"."]:format(name, view.target)
	end,
	returned = function(view, name)
		return L["Your gold came back"], L["%s returned the mail for %s. The reward is still open."]:format(name, view.target)
	end,
	youOwe = function(_, copper, name)
		return L["You owe a reward"], L["%s to %s."]:format(UI.Money(copper), name)
	end,
}

local STAMPS = { myKill = "Dead", gotPaid = "Paid", youPaid = "Paid" }

-- A picture for the poster, if they ask. A little later, so that the toast is
-- on it. One kill can fill several contracts, and one picture shows them all.
local SHOT_DELAY = 0.7
local shotWaits = false
local function takePicture()
	if shotWaits or not ns.settings:Get("killShots") then
		return
	end
	shotWaits = true
	Bus:After(SHOT_DELAY, function()
		shotWaits = false
		Screenshot()
	end)
end

Bus:On("NEWS", function(kind, view, ...)
	if kind == "myKill" then
		takePicture()
	end
	local title, body = own[kind](view, ...)
	toast(title, body, view and view.id, kind == "gotPaid" and SOUNDKIT.LOOT_WINDOW_COIN_SOUND or nil, STAMPS[kind])
end)

-- Has the hunter the gold of this payer? Nil when they do not pay at all.
local function hasPaid(view, name)
	for _, payer in ipairs(view.payers) do
		if Ledger.Same(payer.name, name) then
			return payer.settled
		end
	end
end

-- Somebody can write the same thing again and again, or date it anew.
local told = {} -- contract, author and type = { since when, how often }
local TELL = 2 -- a kill that was doubted and reported again is worth a second one
local function isNews(rec)
	local key, now = rec.id .. Ledger.RecordKey(rec), GetTime()
	local item = told[key]
	if not item or now - item.at > FRESH then
		item = { at = now, times = 0 }
		told[key] = item
	end
	item.times = item.times + 1
	return item.times <= TELL
end

Bus:Every(1800, function()
	for key, item in pairs(told) do
		if GetTime() - item.at > FRESH then
			told[key] = nil
		end
	end
end)

local function counts(view, dispute)
	for _, rec in ipairs(view.disputes) do
		if rec == dispute then
			return true
		end
	end
	return false
end

-- What others did. A payment by trade is no news: the hunter stood there.
Bus:On("RECORD", function(rec, old)
	if Contracts.IsMe(rec.author) or rec.ts < Compat.Now() - FRESH then
		return
	end
	local view = Ledger:View(rec.id)
	local role = Contracts:Role(view)
	if rec.t == "C" then
		if not old and rec.off == 0 and view.active and ns.settings:Get("newBounties") then
			toast(L["New bounty"], L["%s for %s."]:format(UI.Money(view.total), view.target), rec.id)
		elseif rec.off == 1 and role.holdsClaim and not (old and old.off == 1) then
			toast(L["Bounty cancelled"], L["%s: taken down."]:format(view.target), rec.id)
		end
	elseif rec.t == "L" and role.payer and rec.off == 0 and (rec.rev == 1 or old and old.since ~= rec.since) and isNews(rec) then
		toast(L["Hunt started"], L["%s hunts %s."]:format(rec.author, view.target), rec.id)
	elseif rec.t == "K" and (not old or old.at ~= rec.at) and role.payer and isNews(rec) then
		local first = view.hunter and view.state ~= "cancelled" and Ledger.Same(view.hunter, rec.author)
		local body = first and L["%s, by %s. You owe %s."]:format(view.target, rec.author, UI.Money(role.payer.owes))
			or view.state == "cancelled" and L["%s, by %s, after the bounty was cancelled."]:format(view.target, rec.author)
			or not view.hunter and (role.poster and L["%s, by %s. It only counts if you pay."] or L["%s, by %s. It only counts if the poster pays."]):format(view.target, rec.author)
			or (role.poster and L["%s, by %s too. You decide who is paid."] or L["%s, by %s too. The poster decides who is paid."]):format(view.target, rec.author)
		toast(L["Target killed"], body, rec.id, SOUNDKIT.PVP_THROUGH_QUEUE, "Dead")
	elseif rec.t == "S" and not old and Contracts.IsMe(rec.about) and rec.via ~= "t" and hasPaid(view, rec.author) == false then
		toast(L["Payment sent"], L["By %s. Gold by mail can take an hour."]:format(rec.author), rec.id)
	elseif rec.t == "D" and rec.off ~= 1 and Contracts.IsMe(rec.about) and counts(view, rec) and isNews(rec) then
		toast(L["Dispute raised"], L["By %s, over %s."]:format(rec.author, view.target), rec.id, SOUNDKIT.RAID_WARNING)
	end
end)

-- Seen with our own eyes: a wanted player is close by.
local shownNear = {} -- name = when
Bus:OnEvent("SHARD_TRANSFER", function()
	shownNear = {}
end)
local function near(name)
	local key, now = Compat.Key(name), GetTime()
	if not ns.settings:Get("nearby") or shownNear[key] and now - shownNear[key] < 300 then
		return
	end
	local ids = Ledger:BountiesOn(name)
	if ids then
		shownNear[key] = now
		toast(L["Wanted player near you"], L["%s: %s"]:format(name, UI.Money(Ledger:RewardOf(ids))), ids[1], SOUNDKIT.MAP_PING)
	end
end

Bus:On("GRUDGE", function(grudge)
	if ns.settings:Get("grudges") then
		toast(L["You were killed"], L["By %s. Click for a bounty."]:format(grudge.name), { face = grudge.look, open = function()
			UI:Open()
			UI.Detail:ShowPost(grudge.name)
		end })
	end
end)

Bus:On("REVENGE", function(grudge)
	if ns.settings:Get("grudges") then
		toast(L["Revenge!"], L["%s\nYou: %d. They: %d."]:format(grudge.name, grudge.evened, grudge.times), { face = grudge.look, open = function()
			UI:Open()
			UI:ShowGrudge(grudge.name)
		end }, SOUNDKIT.PVP_THROUGH_QUEUE, "Dead")
	end
end)

Bus:On("SIGHTING", function(name, seen, old)
	if Contracts.IsMe(seen.by) then
		near(name)
		return
	-- From others: only what the player hunts, and only when it turns up again.
	elseif old and seen.at - old.at < 300 then
		return
	end
	for _, id in ipairs(Ledger:BountiesOn(name) or {}) do
		local view = Ledger:View(id)
		if Contracts:Role(view).holdsClaim then
			toast(L["Target seen"], L["%s: %s. They may be on another layer."]:format(name, UI.Place(seen.map, seen.x, seen.y) or L["unknown place"]), id, SOUNDKIT.MAP_PING)
			return
		end
	end
end)

Bus:On("READY", function()
	toasts = AlertFrame:AddQueuedAlertFrameSubSystem("DeadmarkToastTemplate", setUp, 2, 6)
end)
