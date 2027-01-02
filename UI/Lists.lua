-- Deadmark: UI/Lists.lua
-- Author: Josh "Kkthnx" Russell
--
-- The pages: posters on wood, and plain lists.
local _, ns = ...
local L, Ledger, Contracts, Compat, Faces, UI = ns.L, ns.Ledger, ns.Contracts, ns.Compat, ns.Faces, ns.UI

local function scrollBox(body, view)
	local bar = CreateFrame("EventFrame", nil, body, "MinimalScrollBar")
	bar:SetPoint("TOPRIGHT", -4, -4)
	bar:SetPoint("BOTTOMRIGHT", -4, 4)
	bar:SetHideIfUnscrollable(true)
	local box = CreateFrame("Frame", nil, body, "WowScrollBoxList")
	box:SetPoint("TOPLEFT")
	box:SetPoint("BOTTOMRIGHT", -20, 0)
	ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
	return box
end

-- A new provider makes the game take every row down and put it up again, and a click
-- or a tooltip in that moment is lost. So the same rows in the same order are only
-- drawn anew.
local function fill(box, list, draw)
	local old = box.rows
	local same = old ~= nil and #old == #list
	for i = 1, same and #list or 0 do
		same = same and old[i].id == list[i].id and old[i].player == list[i].player and old[i].grudge == list[i].grudge
	end
	if not same then
		box.rows = list
		box:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)
		return
	end
	for i, data in ipairs(list) do
		-- The frames hold on to the tables they were made with.
		if old[i] ~= data then
			wipe(old[i])
			for field, value in pairs(data) do
				old[i][field] = value
			end
		end
	end
	box:ForEachFrame(draw)
end

-- Another order or search: the best match is at the top, so that is where to look.
local function fromTop(page)
	UI:Refresh()
	if page.box then
		page.box:ScrollToBegin()
	end
end

-- Posters

local POSTER_W, POSTER_H = 178, 258

local function selectOnClick(self)
	if ns.Links.Insert(self.id) then
		return
	elseif self.id then
		UI:Select(self.id)
	else
		UI.Detail:ShowPost()
	end
end

-- The full name, as a long one is cut on the poster, and the terms.
function UI.BountyTip(owner, view, anchor)
	local lines = { UI.Look(Faces:Show(view.target)), L["Reward: %s, posted by %s"]:format(UI.Money(view.total), view.poster) }
	lines[#lines + 1] = view.active and L["Ends in %s"]:format(UI.Duration(view.contract.expires - Compat.Now())) or (UI.State(view))
	if view.contract.note ~= "" then
		lines[#lines + 1] = '"' .. view.contract.note .. '"'
	end
	local seen = ns.Sightings:Of(view.target)
	if seen then
		lines[#lines + 1] = L["Seen in %s, %s"]:format(UI.Place(seen.map, seen.x, seen.y) or L["unknown place"], UI.Ago(seen.at))
	end
	if anchor then
		lines[#lines + 1] = L["Click to open it on the board."]
	elseif not view.hearsay then
		lines[#lines + 1] = L["Shift-click while typing to link it in chat."]
	end
	UI.Tip(owner, view.target, table.concat(lines, "\n"), anchor)
end

local function buildPoster(poster)
	poster.built = true
	poster:SetSize(POSTER_W, POSTER_H)
	local paper = UI.Art(poster, "BACKGROUND", "warboard-parchment")
	paper:SetPoint("TOPLEFT", 2, -8)
	paper:SetPoint("BOTTOMRIGHT", -2, 2)
	poster.paper = paper
	local nail = UI.Art(poster, "OVERLAY", "warboard-parchment-nail")
	nail:SetSize(20, 20)
	nail:SetPoint("TOP", 0, -4)

	-- A gold frame around the poster that is open on the right.
	poster.chosen = UI.Art(poster, "OVERLAY", "shop-card-small-frame-selected")
	poster.chosen:SetPoint("TOPLEFT", paper, -14, 14)
	poster.chosen:SetPoint("BOTTOMRIGHT", paper, 14, -14)
	local light = UI.Art(poster, "HIGHLIGHT", "warboard-parchment")
	light:SetAllPoints(paper)
	light:SetBlendMode("ADD")
	light:SetAlpha(0.18)

	local title
	if L["WANTED"] == "WANTED" then
		title = UI.Drawing(poster, "ARTWORK", "Wanted", 112)
		title:SetPoint("TOP", 0, -23)
	else
		-- The picture is English only.
		title = UI.Text(poster, "QuestFont_Huge", UI.BLOOD, "CENTER")
		title:SetPoint("TOP", 0, -25)
		title:SetText(L["WANTED"])
	end
	poster.picture = UI.Picture(poster, 72)
	poster.picture:SetPoint("TOP", 0, -53)
	-- The faction's seal on a poster somebody has taken off to hunt.
	poster.seal = UI.Art(poster.picture, "OVERLAY", UnitFactionGroup("player") == "Alliance" and "Quest-Alliance-WaxSeal" or "Quest-Horde-WaxSeal", 3)
	poster.seal:SetSize(43, 40)
	poster.seal:SetPoint("CENTER", poster.picture, "BOTTOMLEFT", 0, 6)
	poster.name = UI.Text(poster, "QuestFont_Large", UI.INK, "CENTER")
	poster.name:SetPoint("TOP", 0, -134)
	poster.name:SetSize(POSTER_W - 30, 38)
	poster.name:SetJustifyV("MIDDLE")
	poster.name:SetMaxLines(2)
	poster.look = UI.OneLine(UI.Text(poster, "QuestFontNormalSmall", UI.DUSK, "CENTER"))
	poster.look:SetPoint("TOP", 0, -175)
	poster.look:SetWidth(POSTER_W - 30)
	poster.reward = UI.OneLine(UI.Text(poster, "QuestFont_Huge", UI.INK, "CENTER"))
	poster.reward:SetPoint("TOP", 0, -194)
	poster.reward:SetWidth(POSTER_W - 30)
	poster.state = UI.OneLine(UI.Text(poster, "QuestFontNormalSmall", UI.INK, "CENTER"))
	poster.state:SetPoint("TOP", 0, -223)
	poster.state:SetWidth(POSTER_W - 30)

	-- The empty sheet at the end of the board, for the next bounty.
	poster.parts = { nail, title, poster.picture, poster.name, poster.look, poster.reward, poster.state }
	poster.blank = UI.Text(poster, "QuestFont_Large", UI.CREAM, "CENTER")
	poster.blank:SetPoint("CENTER")
	poster.blank:SetWidth(POSTER_W - 40)
	poster.blank:SetText(L["Post a bounty"])
	poster:SetScript("OnClick", selectOnClick)
	poster:SetScript("OnEnter", function(self)
		local view = self.id and Ledger:View(self.id)
		if view then
			UI.BountyTip(self, view)
		end
	end)
	poster:SetScript("OnLeave", UI.HideTip)
end

local function drawPoster(poster, data)
	if not poster.built then
		buildPoster(poster)
	end
	local view = data.id and Ledger:View(data.id)
	poster.id = data.id
	for _, part in ipairs(poster.parts) do
		part:SetShown(data.id ~= nil)
	end
	poster.blank:SetShown(data.id == nil)
	poster.paper:SetAlpha(data.id and 1 or 0.22)
	if not data.id then
		poster.chosen:Hide()
	end
	if not view then
		return
	end
	local face = Faces:Show(view.target)
	poster.picture:SetFace(face, Faces:UnitOf(view.target))
	poster.seal:SetShown(view.claim ~= nil)
	poster.name:SetText(view.target)
	poster.look:SetText(UI.Look(face))
	poster.reward:SetText(UI.Money(view.total))
	UI.Fit(poster.reward, UI.INK)
	local seen = ns.Sightings:Of(view.target)
	if view.claim then
		poster.state:SetText(Contracts.IsMe(view.claim.author) and L["Your hunt"] or L["Being hunted"])
		UI.Color(poster.state, UI.INK)
	elseif seen then
		poster.state:SetText(L["Seen %s"]:format(UI.Ago(seen.at)))
		UI.Color(poster.state, UI.BLOOD)
	else
		poster.state:SetText(L["%s left"]:format(UI.Duration(view.contract.expires - Compat.Now())))
		UI.Color(poster.state, UI.DUSK)
	end
	poster.chosen:SetShown(UI.Detail.id == data.id)
	-- Taken posters step back.
	local taken = view.claim ~= nil and not Contracts.IsMe(view.claim.author)
	poster.paper:SetVertexColor(taken and 0.85 or 1, taken and 0.82 or 1, taken and 0.76 or 1)
end

local Board = { title = L["Board"], sort = "reward", class = 0, search = "" }
UI.pages[1] = Board

local SORTS = {
	{ "reward", L["Top reward"] },
	{ "new", L["Newest"] },
	{ "ends", L["Ending soon"] },
	{ "seen", L["Last seen"] },
}

-- Only classes that somebody on the board has.
local function classes()
	local out, done = {}, {}
	for _, view in ipairs(Ledger:Views()) do
		local face = view.active and Faces:Show(view.target)
		local info = face and Compat.ClassInfo(face.class)
		if info and not done[face.class] then
			done[face.class] = true
			out[#out + 1] = { face.class, info.className }
		end
	end
	table.sort(out, function(a, b)
		return a[2] < b[2]
	end)
	table.insert(out, 1, { 0, L["All classes"] })
	return out
end

local compare = {
	reward = function(a, b)
		return a.total > b.total
	end,
	new = function(a, b)
		return a.contract.created > b.contract.created
	end,
	ends = function(a, b)
		return a.contract.expires < b.contract.expires
	end,
}

local function sortViews(list, how)
	if how == "seen" then
		local at = {}
		for _, view in ipairs(list) do
			local seen = ns.Sightings:Of(view.target)
			at[view] = seen and seen.at or 0
		end
		table.sort(list, function(a, b)
			if at[a] ~= at[b] then
				return at[a] > at[b]
			end
			return a.id < b.id
		end)
		return
	end
	local before = compare[how]
	table.sort(list, function(a, b)
		if before(a, b) then
			return true
		elseif before(b, a) then
			return false
		end
		return a.id < b.id
	end)
end

local function searchBox(page, bar, width)
	page.search = ""
	local search = CreateFrame("EditBox", nil, bar, "SearchBoxTemplate")
	-- The box art stands 5 out at the left.
	search:SetPoint("LEFT", 5, 0)
	search:SetSize(width, UI.ROW)
	search:SetMaxLetters(60)
	search:HookScript("OnTextChanged", function(box)
		local search = Compat.Key(strtrim(box:GetText()))
		if search ~= page.search then
			page.search = search
			fromTop(page)
		end
	end)
	return search
end

function Board:Build(body, bar)
	local view = CreateScrollBoxListGridView(3, 2, 2, 13, 0, 6, 6)
	view:SetElementSize(POSTER_W, POSTER_H)
	view:SetElementInitializer("Button", drawPoster)
	self.box = scrollBox(body, view)

	local search = searchBox(self, bar, 134)

	self.sorter = UI.Chooser(bar, 128, SORTS, function()
		return self.sort
	end, function(value)
		self.sort = value
		fromTop(self)
	end)
	self.sorter:SetPoint("LEFT", search, "RIGHT", 8, 0)
	self.classes = UI.Chooser(bar, 112, classes, function()
		return self.class
	end, function(value)
		self.class = value
		fromTop(self)
	end)
	self.classes:SetPoint("LEFT", self.sorter, "RIGHT", 8, 0)
end

function Board:Refresh()
	local open, list = 0, {}
	for _, view in ipairs(Ledger:Views()) do
		if view.active then
			open = open + 1
			local face = self.class ~= 0 and Faces:Show(view.target)
			local class = self.class == 0 or face and face.class == self.class
			if class and (self.search == "" or Compat.Key(view.target):find(self.search, 1, true) or Compat.Key(view.poster):find(self.search, 1, true)) then
				list[#list + 1] = view
			end
		end
	end
	sortViews(list, self.sort)
	local rows = {}
	for i, view in ipairs(list) do
		rows[i] = { id = view.id }
	end
	if self.search == "" and self.class == 0 and open > 0 then
		rows[#rows + 1] = {}
	end
	fill(self.box, rows, drawPoster)
	if open == 0 then
		return L["Nobody is wanted right now. Post the first bounty. After a login it can take a minute until those of other players arrive."]
	elseif #list == 0 then
		return L["No bounty matches. Try another name or class."], true
	end
end

-- Lists

local function buildRow(row)
	row.built = true
	local back = UI.Art(row, "BACKGROUND", "common-button-list-mid")
	back:SetAllPoints()
	row.chosen = UI.Art(row, "BORDER", "common-button-list-mid-selected")
	row.chosen:SetAllPoints()
	row.chosen:SetAlpha(0.55)
	local light = UI.Art(row, "HIGHLIGHT", "common-button-list-mid-hover")
	light:SetAllPoints()
	light:SetBlendMode("ADD")
	row.picture = UI.Picture(row, 38)
	row.picture:SetPoint("LEFT", 12, 1)

	row.medal = row.picture:CreateTexture(nil, "OVERLAY", nil, 4)
	row.medal:SetSize(23, 29)
	row.medal:SetPoint("CENTER", row.picture, "TOPLEFT", 0, -8)

	row.right = UI.OneLine(UI.Text(row, "GameFontHighlight", UI.CREAM, "RIGHT"))
	row.right:SetPoint("TOPRIGHT", -16, -10)
	row.rightSmall = UI.OneLine(UI.Text(row, "GameFontHighlightSmall", UI.SAND, "RIGHT"))
	row.rightSmall:SetPoint("BOTTOMRIGHT", -16, 13)
	row.name = UI.OneLine(UI.Text(row, "GameFontNormalMed3", UI.CREAM))
	row.name:SetPoint("TOPLEFT", 64, -10)
	row.name:SetPoint("RIGHT", row.right, "LEFT", -8, 0)
	row.info = UI.OneLine(UI.Text(row, "GameFontHighlightSmall", UI.SAND))
	row.info:SetPoint("BOTTOMLEFT", 64, 13)
	row.info:SetPoint("RIGHT", row.rightSmall, "LEFT", -8, 0)
	row:SetScript("OnClick", function(self)
		if ns.Links.Insert(self.id) then
			return
		elseif self.id then
			UI:Select(self.id)
		else
			if self.grudge then
				UI.Detail:ShowGrudge(self.grudge)
			else
				UI.Detail:ShowPlayer(self.player)
			end
			UI:Refresh()
		end
	end)
	row:SetScript("OnEnter", function(self)
		if UI.IsCut(self.name) or UI.IsCut(self.info) then
			UI.Tip(self, self.name:GetText(), self.info:GetText())
		end
	end)
	row:SetScript("OnLeave", UI.HideTip)
end

-- As wide as its text, so that the left side gets the rest of the row.
local function setRight(text, words, most)
	text:SetText(words)
	text:SetWidth(math.min(most, math.ceil(text:GetUnboundedStringWidth()) + 1))
end

local TONE = { good = UI.LEAF, bad = UI.EMBER, none = UI.SAND }

local function drawRow(row, data)
	if not row.built then
		buildRow(row)
	end
	row.id, row.player, row.grudge = data.id, data.player, data.grudge
	local face = data.face or Faces:Show(data.name)
	row.medal:SetShown(data.medal ~= nil)
	if data.medal then
		UI.SetMedal(row.medal, data.medal)
	end
	row.picture:SetFace(face)
	row.name:SetText(data.name)
	UI.Color(row.name, UI.NameColor(face))
	setRight(row.right, data.right, 150)
	setRight(row.rightSmall, data.small, 210)
	row.info:SetText(data.info)
	UI.Color(row.rightSmall, TONE[data.tone or "none"])
	local chosen = data.id and UI.Detail.id == data.id or data.player and UI.Detail.player == data.player or data.grudge and UI.Detail.grudge == data.grudge
	row.chosen:SetShown(chosen and true or false)
end

-- The search box, and a sort list where a page has more than one order.
local function buildTools(page, bar)
	local search = searchBox(page, bar, 170)
	if page.sorts then
		page.sorter = UI.Chooser(bar, 140, page.sorts, function()
			return page.sort
		end, function(value)
			page.sort = value
			fromTop(page)
		end)
		page.sorter:SetPoint("LEFT", search, "RIGHT", 8, 0)
	end
end

-- The rows that fit the search. Second value: false when none of them did.
local function sift(page, rows)
	if page.search == "" or #rows == 0 then
		return rows, true
	end
	local out = {}
	for _, row in ipairs(rows) do
		if Compat.Key(row.find or row.name):find(page.search, 1, true) then
			out[#out + 1] = row
		end
	end
	return out, #out > 0
end

-- Fills a page and says why it is empty, if it is.
local function show(page, rows, empty)
	local left, match = sift(page, rows)
	fill(page.box, left, drawRow)
	page.count = #left
	if not match then
		return L["Nothing matches. Try another name."], true
	end
	return #rows == 0 and empty or nil
end

local function buildList(page, body, bar)
	buildTools(page, bar)
	local view = CreateScrollBoxListLinearView(0, 4, 2, 2, 2)
	view:SetElementExtent(56)
	view:SetElementInitializer("Button", drawRow)
	page.box = scrollBox(body, view)
end

local function roleText(view)
	local role = Contracts:Role(view)
	if view.state == "paid" then
		return Contracts.IsMe(view.hunter) and L["You killed, %s paid"]:format(view.poster) or L["%s killed, %s paid"]:format(view.hunter, role.poster and L["you"] or view.poster)
	elseif role.kill and role.kill == view.kill then
		return L["You killed, %s pays"]:format(view.poster)
	elseif role.holdsClaim then
		return L["You hunt, %s pays"]:format(view.poster)
	elseif role.kill then
		return (role.kill.rejected and L["%s turned your kill down"] or L["You killed, %s decides"]):format(view.poster)
	elseif role.poster and view.active and view.rivals then
		return L["Your bounty, %s reported a kill"]:format(view.rivals[1].rec.author)
	elseif role.poster then
		return view.hunter and L["Your bounty, killed by %s"]:format(view.hunter) or L["Your bounty"]
	elseif role.payer then
		return L["You pledged %s"]:format(UI.Money(role.payer.owes))
	end
	return view.hunter and L["%s for %s"]:format(view.hunter, view.poster) or view.poster
end

-- When a contract came to its end, as well as the records tell.
local function endOf(view)
	return view.kill and view.kill.rec.at or view.state == "expired" and view.contract.expires or view.contract.ts
end

-- A kill to decide on, gold to pay, gold to get, a hunt, the rest.
local function urgency(view)
	local role = Contracts:Role(view)
	if role.poster and view.active and view.rivals then
		return 1
	elseif view.kill and role.owes then
		return 2
	elseif view.kill and role.kill == view.kill and view.paid < view.total then
		return 3
	end
	return role.holdsClaim and 4 or 5
end

local function contractRows(keep, sort, dated)
	local list, rows = {}, {}
	for _, view in ipairs(Ledger:Views()) do
		if keep(view) then
			list[#list + 1] = view
		end
	end
	sortViews(list, sort or "new")
	if dated and sort == "new" then
		table.sort(list, function(a, b)
			local x, y = endOf(a), endOf(b)
			if x ~= y then
				return x > y
			end
			return a.id < b.id
		end)
	elseif not dated then
		-- What waits for the player comes first.
		local rank, place = {}, {}
		for i, view in ipairs(list) do
			rank[view], place[view] = urgency(view), i
		end
		table.sort(list, function(a, b)
			if rank[a] ~= rank[b] then
				return rank[a] < rank[b]
			end
			return place[a] < place[b]
		end)
	end
	for i, view in ipairs(list) do
		local state, tone = UI.State(view)
		local owes = Contracts:Role(view).owes
		if view.kill and not view.closed and owes then
			state, tone = L["You owe %s"]:format(UI.Money(owes)), "bad"
		end
		rows[i] = { id = view.id, name = view.target, find = table.concat({ view.target, view.poster, view.hunter or "" }, ";"), right = UI.Money(view.total), info = roleText(view), small = dated and ("%s, %s"):format(state, UI.Ago(endOf(view))) or state, tone = tone }
	end
	return rows
end

local Mine = { title = L["My contracts"], Build = buildList }
UI.pages[2] = Mine
function Mine:Refresh()
	local rows = contractRows(function(view)
		return not view.closed and Contracts:Involved(view)
	end)
	for id in pairs(Ledger.lost) do
		local lost = Ledger:Lost(id)
		if lost then
			local contract = lost.C or Ledger:Contract(id)
			table.insert(rows, 1, { id = id, name = contract and contract.target or L["Unknown"], right = L["Lost?"], info = L["Others have records of yours that you miss"], small = L["Look at it"], tone = "bad" })
		end
	end
	return show(self, rows, L["Nothing open. Bounties you post, pay for or hunt show up here."])
end

-- Who killed the player.
local Grudge = { title = L["Grudges"], about = L["Only you see this list. Click a name to see the score and post a bounty."], Build = buildList, isGrudges = true }
UI.pages[3] = Grudge
function Grudge:Refresh()
	local rows = {}
	for i, grudge in ipairs(ns.Grudges:All()) do
		local ids = Ledger:BountiesOn(grudge.name)
		local face = Faces:Show(grudge.name)
		local info = ("%s, %s"):format(UI.Look(face), Compat.MapName(grudge.map) or L["unknown place"])
		rows[i] = {
			grudge = grudge.name, name = grudge.name, find = grudge.name .. ";" .. info, face = face, right = L["Killed you: %d"]:format(grudge.times),
			info = info,
			small = grudge.evened and L["You killed them: %d"]:format(grudge.evened) or ids and L["Wanted"] or UI.Ago(grudge.at),
			tone = grudge.evened and grudge.evened >= grudge.times and "good" or ids and "bad" or "none",
		}
	end
	return show(self, rows, L["Nobody has killed you yet. Enemy players who do are listed here, and you can put a bounty on them."])
end

local History = { title = L["History"], about = L["Every bounty with a kill, and your own that were cancelled or ran out."], Build = buildList, sort = "new", sorts = { { "new", L["Newest"] }, { "reward", L["Top reward"] } } }
UI.pages[4] = History
function History:Refresh()
	-- By far the longest list, and what it says changes with the board or the
	-- minute, not with every sighting.
	local key = ("%d;%s;%d"):format(Ledger.version, self.sort, Compat.Now() / 60)
	if self.key ~= key then
		self.key = key
		self.rows = contractRows(function(view)
			return view.kill ~= nil or view.closed and Contracts:Involved(view)
		end, self.sort, true)
	end
	return show(self, self.rows, L["Nothing finished yet. Kills and ended contracts show up here."])
end

function UI.PayText(rep)
	local rate = ns.Reputation.PayRate(rep)
	if not rate then
		return L["new, no payments yet"], "none"
	end
	return L["Paid %d of %d"]:format(rep.paidDeals, rep.paidDeals + rep.late), rate >= 0.9 and "good" or rate < 0.6 and "bad" or "none"
end

local People = { title = L["Reputation"], Build = buildList, sort = "best", sorts = {
	{ "best", L["Best overall"] }, { "kills", L["Most kills"] }, { "earned", L["Most earned"] }, { "paid", L["Most paid out"] },
} }
local WEIGHT = {
	best = function(rep)
		return rep.kills + rep.paidDeals * 2 + rep.posted * 0.1
	end,
	kills = function(rep)
		return rep.kills
	end,
	earned = function(rep)
		return rep.earned
	end,
	paid = function(rep)
		return rep.paidCopper
	end,
}
local MEDALS = { "Gold", "Silver", "Bronze" }
UI.pages[5] = People
function People:Refresh()
	local rows = {}
	for key, rep in pairs(ns.Reputation:All()) do
		local small, tone = UI.PayText(rep)
		rows[#rows + 1] = {
			player = key,
			name = rep.name,
			right = self.sort == "earned" and UI.Money(rep.earned) or self.sort == "paid" and UI.Money(rep.paidCopper) or L["Kills: %d"]:format(rep.kills),
			info = L["Posted: %d, paid to hunters: %d"]:format(rep.posted, rep.paidDeals),
			small = small,
			tone = tone,
			weight = WEIGHT[self.sort](rep), done = rep.kills > 0 or rep.paidDeals > 0,
		}
	end
	table.sort(rows, function(a, b)
		if a.weight ~= b.weight then
			return a.weight > b.weight
		end
		return a.player < b.player
	end)
	for i, medal in ipairs(MEDALS) do
		-- Only for something done; posting alone earns none.
		if rows[i] and rows[i].done and rows[i].weight > 0 then
			rows[i].medal = medal
		end
	end
	return show(self, rows, L["Nobody has a record yet. It grows with every kill and payment on your board."])
end
