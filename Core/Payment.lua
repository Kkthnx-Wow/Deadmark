-- Deadmark: Core/Payment.lua
-- Author: Josh "Kkthnx" Russell
--
-- Watches trades and mail for gold that settles a bounty. It only reads: the
-- player presses every button that moves gold.
local _, ns = ...
local L, Ledger, Contracts, Compat, Bus = ns.L, ns.Ledger, ns.Contracts, ns.Compat, ns.Bus
local Codec = ns.Codec

local GetMoney, GetSendMailMoney, GetInboxHeaderInfo = GetMoney, GetSendMailMoney, GetInboxHeaderInfo
local GetPlayerTradeMoney, GetTargetTradeMoney = GetPlayerTradeMoney, GetTargetTradeMoney
local GetTradePlayerItemInfo, GetTradeTargetItemInfo = GetTradePlayerItemInfo, GetTradeTargetItemInfo
local GetTime, hooksecurefunc, date = GetTime, hooksecurefunc, date
local ipairs, type, table_sort, table_concat = ipairs, type, table.sort, table.concat

local Payment = {}
ns.Payment = Payment

local SUBJECT = "Deadmark "

-- Books an amount on what is due between us and somebody: on the debt of exactly
-- that size, else oldest first.
local function settle(toMe, partner, copper, via)
	local debts = Contracts:Debts(toMe, partner)
	local function rank(debt)
		local exact = debt.amount == copper
		return debt.sure and (exact and 1 or 3) or exact and 2 or 4
	end
	local order = {}
	for i, debt in ipairs(debts) do
		order[debt] = rank(debt) * 10000 + i
	end
	table_sort(debts, function(a, b)
		return order[a] < order[b]
	end)
	for _, debt in ipairs(debts) do
		if debt.sure and debt.amount <= copper then
			local ok
			if toMe then
				ok = Contracts:RecordReceived(debt.id, partner, debt.amount, via)
			else
				ok = Contracts:RecordPaid(debt.id, partner, debt.amount, via)
			end
			if ok then
				copper = copper - debt.amount
				Bus:Emit("NEWS", toMe and "gotPaid" or "youPaid", Ledger:View(debt.id))
			end
		elseif debt.amount <= copper then
			Bus:Emit("NEWS", toMe and "wasItPaid" or "didYouPay", Ledger:View(debt.id), partner)
			return
		end
	end
end

-- Trade

local trade

local function readTrade()
	if not trade then
		return
	end
	local mine, theirs = GetPlayerTradeMoney(), GetTargetTradeMoney()
	if not Compat.IsSecret(mine) and not Compat.IsSecret(theirs) then
		trade.mine, trade.theirs = mine or 0, theirs or 0
	end
end

-- Gold for something in the trade window is a sale, whatever is owed.
local function hasItems(read)
	-- The last slot is for a service: an enchant, a lock picked.
	for slot = 1, MAX_TRADE_ITEMS do
		local name = read(slot)
		if Compat.IsSecret(name) or name and name ~= "" then
			return true
		end
	end
	return false
end

-- Gold came, but for what? The player has a button for it on the contract.
local function askAbout(toMe, partner, copper)
	for _, debt in ipairs(Contracts:Debts(toMe, partner)) do
		if debt.amount <= copper then
			Bus:Emit("NEWS", toMe and "wasItPaid" or "didYouPay", Ledger:View(debt.id), partner)
			return
		end
	end
end

local function startTrade()
	trade = { partner = Compat.UnitName("NPC"), mine = 0, theirs = 0 }
	if trade.partner then
		local owed = 0
		for _, debt in ipairs(Contracts:Debts(false, trade.partner)) do
			owed = owed + (debt.sure and not debt.settled and debt.amount or 0)
		end
		if owed > 0 then
			Bus:Emit("NEWS", "youOwe", nil, owed, trade.partner)
		end
	end
end

local function finishTrade()
	local t = trade
	trade = nil
	if not t or not t.partner then
		return
	end
	if t.final then
		t.mine, t.theirs = t.final[1], t.final[2]
	end
	-- A two-way exchange of gold is ambiguous even with no items.
	local book = (t.sale or t.mine > 0 and t.theirs > 0) and askAbout or settle
	if t.mine > 0 then
		book(false, t.partner, t.mine, "t")
	end
	if t.theirs > 0 then
		book(true, t.partner, t.theirs, "t")
	end
end

-- Mail

local outgoing, incoming, letter

-- Names one kill: the contract, and four characters that both sides work out from who
-- killed whom and when. It is no proof, because anybody can work it out.
function Payment.Code(view, kill)
	local rec = (kill or view.kill).rec
	local sum = Codec.Checksum(table_concat({ view.id, Compat.Key(rec.author), Compat.Key(view.target), rec.at }, ";"))
	return (view.id .. "-" .. ("000" .. Codec.ToBase36(sum % Codec.FOUR_DIGITS)):sub(-4)):upper()
end

local function idFromSubject(subject)
	if type(subject) ~= "string" or Compat.IsSecret(subject) then
		return nil
	end
	local id, code = subject:match("^" .. SUBJECT .. "(%w+)%-(%w+)")
	id = id or subject:match("^" .. SUBJECT .. "(%w+)$")
	return id and id:lower(), code and code:upper()
end

-- The first part of the subject is for the addon, the rest for people.
local MAX_SUBJECT = 64
local function subjectOf(view, kill)
	local short = SUBJECT .. Payment.Code(view, kill)
	local long = short .. " " .. view.target
	return #long <= MAX_SUBJECT and long or short
end

-- Adds the lines about a kill that the letter and the receipt share.
function Payment.Describe(lines, view, kill)
	local rec = kill.rec
	lines[#lines + 1] = L["Killed by: %s"]:format(rec.author)
	lines[#lines + 1] = L["When: %s"]:format(date("%Y-%m-%d %H:%M", rec.at))
	local place = ns.UI.Place(rec.map, rec.x, rec.y)
	if place then
		lines[#lines + 1] = L["Place: %s"]:format(place)
	end
	lines[#lines + 1] = L["Proof: %s"]:format(ns.Proof.GradeText(kill.grade))
	lines[#lines + 1] = L["Kill code: %s"]:format(Payment.Code(view, kill))
end

-- What the hunter reads, with or without the addon.
local function letterOf(view, kill, payer)
	local lines = {
		L["Bounty paid: %s"]:format(view.target),
		L["Reward: %s"]:format(ns.UI.PlainMoney(payer.owes)),
	}
	Payment.Describe(lines, view, kill)
	lines[#lines + 1] = ""
	lines[#lines + 1] = L["The same code is on the contract in Deadmark and on the hunter's kill picture."]
	return table_concat(lines, "\n")
end

-- Fills the game's own mail window. The player checks it and presses Send.
-- hunter: one of those the player could pay, or nil for the first.
function Payment:PrepareMail(id, hunter)
	local view = Ledger:View(id)
	local payer = view and Contracts:Role(view).payer
	local kill
	if view then
		kill = hunter and Contracts:PayableTo(view, hunter) or not hunter and Contracts:Payable(view)[1]
	end
	if not kill or not payer or payer.settled then
		return nil, L["There is nothing to pay here."]
	end
	if not SendMailFrame or not SendMailFrame:IsVisible() then
		return nil, L["Open a mailbox and its Send Mail page first."]
	end
	if SendMailCODButton:GetChecked() then
		return nil, L["The mail is set to C.O.D. Choose Send Money first."]
	end
	SendMailNameEditBox:SetText(kill.rec.author)
	-- A long name would only show its end, and it is there to be checked.
	SendMailNameEditBox:SetCursorPosition(0)
	SendMailSubjectEditBox:SetText(subjectOf(view, kill))
	SendMailSubjectEditBox:SetCursorPosition(0)
	-- What the player wrote themselves stays.
	local written = SendMailBodyEditBox:GetText()
	if written == "" or written == letter then
		letter = letterOf(view, kill, payer)
		SendMailBodyEditBox:SetText(letter)
	end
	MoneyInputFrame_SetCopper(SendMailMoney, payer.owes)
	return true
end

local function hookMail()
	hooksecurefunc("SendMail", function(name, subject)
		local id, code = idFromSubject(subject)
		local money = GetSendMailMoney()
		outgoing = nil
		if id and Ledger:Contract(id) and not Compat.IsSecret(name) and type(name) == "string" and not Compat.IsSecret(money) and money and money > 0 then
			outgoing = { id = id, code = code, name = Compat.CleanName(name), money = money }
		end
	end)
	local function taking(index)
		local _, _, sender, subject, money, _, _, _, _, returned = GetInboxHeaderInfo(index)
		local id, code = idFromSubject(subject)
		incoming = nil
		if id and not Compat.IsSecret(sender) and sender and not Compat.IsSecret(money) and money and money > 0 and not Compat.IsSecret(returned) then
			incoming = { id = id, sender = sender, money = money, code = code, at = GetTime(), returned = returned }
		end
	end
	hooksecurefunc("TakeInboxMoney", taking)
	hooksecurefunc("AutoLootMailItem", taking)
end

-- Mail may show or take the first name only.
local function isSender(name, sender)
	return Ledger.Same(name, sender) or not sender:find(" ", 1, true) and Ledger.Same(name:match("^%S+"), sender)
end

local function mailSent()
	local mail = outgoing
	outgoing = nil
	local view = mail and Ledger:View(mail.id)
	local kill = view and Contracts:PayableTo(view, mail.name)
	if view and not kill and not mail.name:find(" ", 1, true) then
		-- The player may have typed the first name only.
		for _, one in ipairs(Contracts:Payable(view)) do
			if isSender(one.rec.author, mail.name) then
				if kill then
					return
				end
				kill = one
			end
		end
	end
	if not kill then
		return
	end
	-- A draft may have been prepared for a different kill. Older
	-- subjects that carry only a contract id still work.
	if mail.code and mail.id .. "-" .. mail.code:lower() ~= Payment.Code(view, kill):lower() then
		Bus:Emit("NEWS", "checkSent", view, kill.rec.author)
		return
	end
	local owes = Contracts:Role(view).payer.owes
	if mail.money >= owes and Contracts:RecordPaid(mail.id, kill.rec.author, owes, "m") then
		Bus:Emit("NEWS", "youPaid", Ledger:View(mail.id))
	end
end

-- Taking gold is only a request: the game may ask first. It counts once
-- exactly this amount has arrived at one stroke.
local purse
local AFTER_CLOSE = 5 -- seconds

local function moneyChanged()
	local gained = GetMoney() - (purse or GetMoney())
	purse = GetMoney()
	local mail = incoming
	if not mail or gained ~= mail.money then
		return
	end
	incoming = nil
	if GetTime() - mail.at > 300 or mail.till and GetTime() > mail.till then
		return
	end
	local view = Ledger:View(mail.id)
	if view and mail.returned then
		if view.kill and (not mail.code or mail.id .. "-" .. mail.code:lower() == Payment.Code(view):lower())
			and Contracts:MarkReturned(mail.id, mail.sender) then
			Bus:Emit("NEWS", "returned", Ledger:View(mail.id), mail.sender)
		end
		return
	end
	local kill = view and Contracts:Role(view).kill
	if not kill then
		return
	end
	-- Gold for another kill than the one on the contract: the player decides.
	if mail.code and view.id .. "-" .. mail.code:lower() ~= Payment.Code(view, kill):lower() then
		Bus:Emit("NEWS", "otherKill", view, mail.sender)
		return
	end
	local from
	for _, payer in ipairs(view.payers) do
		-- Resolve the person before comparing the amount. A smaller debt
		-- or an earlier receipt cannot tell us which namesake sent mail.
		if isSender(payer.name, mail.sender) then
			if from then
				-- Two payers with this first name.
				Bus:Emit("NEWS", "wasItPaid", view, mail.sender)
				return
			end
			from = payer
		end
	end
	if from and not from.settled and mail.money >= from.owes and Contracts:RecordReceived(mail.id, from.name, from.owes, "m") then
		Bus:Emit("NEWS", "gotPaid", Ledger:View(mail.id))
	end
end

function Payment:Start()
	Bus:OnEvent("TRADE_SHOW", startTrade)
	Bus:OnEvent("TRADE_MONEY_CHANGED", readTrade)
	Bus:OnEvent("PLAYER_TRADE_MONEY", readTrade)
	Bus:OnEvent("TRADE_ACCEPT_UPDATE", function(mine, theirs)
		readTrade()
		if not trade then
			return
		end
		-- The game may set the gold to zero before it says "complete", so the sums are kept
		-- from the first yes on. Any change takes them back.
		if mine == 1 or theirs == 1 then
			trade.final = { trade.mine, trade.theirs }
			trade.sale = hasItems(GetTradePlayerItemInfo) or hasItems(GetTradeTargetItemInfo)
		elseif trade.mine > 0 or trade.theirs > 0 then
			trade.final = nil
		end
	end)
	Bus:OnEvent("UI_INFO_MESSAGE", function(_, text)
		if trade and not Compat.IsSecret(text) and text == ERR_TRADE_COMPLETE then
			finishTrade()
		end
	end)
	-- The message about a finished trade can come just after the window closed.
	Bus:OnEvent("TRADE_CLOSED", function()
		local closing = trade
		Bus:After(2, function()
			if trade == closing then
				trade = nil
			end
		end)
	end)
	hookMail()
	Bus:OnEvent("MAIL_SEND_SUCCESS", mailSent)
	purse = GetMoney()
	Bus:OnEvent("PLAYER_MONEY", moneyChanged)
	Bus:OnEvent("SECURE_TRANSFER_CANCEL", function()
		incoming = nil
	end)
	-- With an item it is about one that did not fit into the bags, not about gold.
	Bus:OnEvent("MAIL_FAILED", function(item)
		if not item then
			incoming, outgoing = nil, nil
		end
	end)
	-- Many close the mailbox right after the button. What they sent is on its way and only
	-- "sent" can follow. What they took arrives in a moment, or it was something else.
	local function closed()
		if incoming and not incoming.till then
			incoming.till = GetTime() + AFTER_CLOSE
		end
	end
	-- The first may never come on a client with the newer window manager.
	Bus:OnEvent("MAIL_CLOSED", closed)
	Bus:OnEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(kind)
		if kind == Enum.PlayerInteractionType.MailInfo then
			closed()
		end
	end)
end
