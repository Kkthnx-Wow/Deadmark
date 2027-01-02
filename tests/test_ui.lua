-- Deadmark: tests/test_ui.lua
-- Author: Josh "Kkthnx" Russell
--
-- Every page and form opens, reacts to clicks and shows the right words.
local h = require("harness")
local eq, GOLD = h.equal, 10000
local TARGET, TGUID = "Vex Nightfall", "Player-9-VEX"

local w = h.world()
local a, b = w:client("Mira Stormhold"), w:client("Hunt Er", { faction = "Horde" })
for _, x in ipairs({ a, b }) do
	x.load(nil)
	x.players[TGUID] = TARGET
end
eq(#a.prints, 1, "one line after an install")
w:advance(60)

local function detail(x)
	for _, f in ipairs(x.frames) do
		if rawget(f, "page") and f.page.top then return f.page end
	end
end
local function button(x, text)
	for _, f in ipairs(detail(x).buttons) do
		if f:IsShown() and f:GetText() == text then return f end
	end
end
local function press(x, text)
	local f = button(x, text)
	assert(f, "no button " .. text)
	f:Click()
	x.check()
end
local function yes(x)
	x.G.StaticPopupDialogs[x.popup.which].OnAccept(nil, x.popup.data)
	x.check()
end
local function lines(x)
	local out = {}
	for _, row in ipairs(detail(x).rows) do
		if row.label:IsShown() then out[#out + 1] = row.label:GetText() .. ": " .. row.value:GetText() end
	end
	return table.concat(out, "\n")
end

-- Post through the form, with the enemy that is targeted.
a.units.target = { name = TARGET, guid = TGUID, faction = "Alliance", player = true }
a.G.SlashCmdList.DEADMARK("post")
a.check()
local go
for _, f in ipairs(a.frames) do
	if f:GetText() == "Post bounty" then go = f end
end
go:Click()
eq(next(a.ns.Ledger.contracts), nil, "no reward, no bounty")
a.G.DeadmarkMoney.amount = 5 * GOLD
go:Click()
local id = next(a.ns.Ledger.contracts)
assert(id)
eq(a.ns.Ledger:Contract(id).ghash, a.ns.Compat.GuidHash(TGUID))
eq(detail(a).top.name:GetText(), TARGET)
assert(button(a, "Cancel bounty") and button(a, "Add gold"))
assert(not button(a, "Claim the hunt"))
w:advance(5)

-- The other player claims, all pages draw, the report by hand asks first.
b.G.Deadmark_Toggle()
b.ns.UI:Select(id)
press(b, "Claim the hunt")
eq(b.ns.Ledger:View(id).state, "claimed")
w:advance(1)
eq(b.G.DeadmarkTracker:IsShown(), true)
for page = 1, 5 do b.ns.UI:ShowPage(page) a.ns.UI:ShowPage(page) end
w:advance(5)
eq(a.toasts, 1, "hunt started")
press(b, "I got the kill")
eq(b.ns.Ledger:View(id).state, "claimed")
yes(b)
eq(b.ns.Ledger:View(id).state, "killed")
w:advance(5)
eq(a.toasts, 2)
assert(lines(a):find("Only the hunter's word", 1, true))
assert(button(a, "Doubt the kill"))

-- The list of the sort button: opens, picks, closes.
local sorter = b.ns.UI.pages[1].sorter
sorter:Click()
eq(b.G.DeadmarkChoices:IsShown(), true)
b.G.DeadmarkChoices.rows[2]:Click()
eq(b.G.DeadmarkChoices:IsShown(), false)
eq(sorter.label:GetText(), "Newest")
eq(b.ns.UI.pages[1].sort, "new")
b.check()

-- Paid by hand, confirmed by hand.
press(a, "Fill in mail")
yes(a)
assert(detail(a).problem:GetText():find("mailbox"))
a.mailOpen = true
press(a, "Fill in mail")
yes(a)
assert(detail(a).problem:GetText():find("filled in"))
press(a, "I have paid")
yes(a)
assert(not detail(a).problem:GetText():find("filled in"), "said about a step that is over")
w:advance(5)
press(b, "I was paid")
yes(b)
w:advance(5)
eq(a.ns.Ledger:View(id).state, "paid")
press(a, "Receipt")
assert(a.G.DeadmarkReceipt.box:GetText():find("5g, paid", 1, true))
eq(b.G.DeadmarkTracker:IsShown(), false, "nothing left to track")

-- A player's record, the commands, the tooltip.
b.ns.UI:ShowPage(5)
b.ns.UI.Detail:ShowPlayer("mira stormhold")
b.ns.UI:Refresh()
assert(lines(b):find("Paid out: |W5g|w", 1, true))
local before = #b.prints
for _, text in ipairs({ "options", "status", "ignore", "ignore Bad Guy", "ignore", "unignore Bad Guy", "nonsense", "post Some Body", "" }) do
	b.G.SlashCmdList.DEADMARK(text)
	b.check()
end
eq(#b.prints - before, 10)

-- A new bounty is posted from any page, and stands in the list afterwards.
b.ns.UI:ShowPage(4)
b.G.SlashCmdList.DEADMARK("post Some Body")
b.G.DeadmarkMoney.amount = GOLD
for _, f in ipairs(b.frames) do
	if f:GetText() == "Post bounty" then f:Click() end
end
b.check()
eq(b.ns.UI.page, 1)

a.ns.Contracts:Post(TARGET, GOLD, 24, 0)
local tip = a.G.GameTooltip
local added
rawset(tip, "AddLine", function(_, text) added = text end)
a.units.mouseover = a.units.target
a.tooltip(tip)
eq(added, "Wanted: |W1g|w")
added = nil
a.units.mouseover = { name = a.secret, guid = a.secret, faction = a.secret, player = true }
a.tooltip(tip)
eq(added, nil)

-- The right-click menu: for enemies only, with the name of the one it was opened on.
do
	local function open(which, context)
		-- The game leaves headings in a queue that show once something follows.
		local menu = { list = {}, queue = { "Other Options" } }
		function menu:QueueDivider(clear) if clear then self.queue = {} end self.queue[#self.queue + 1] = "-" end
		function menu:QueueTitle(text) self.queue[#self.queue + 1] = text end
		function menu:CreateButton(text, fn)
			for _, queued in ipairs(self.queue) do self.list[#self.list + 1] = queued end
			self.queue = {}
			self.list[#self.list + 1] = text
			self[text] = fn
		end
		a.menus["MENU_UNIT_" .. which]({}, menu, context)
		a.check()
		return menu, table.concat(menu.list, ",")
	end
	a.units.focus = { name = "Fresh Foe", guid = "Player-9-F", faction = "Alliance", player = true }
	local menu, all = open("FOCUS", { unit = "focus" })
	eq(all, "-,Deadmark,Post a bounty")
	a.units.focus = { name = "Other Foe", guid = "Player-9-O", faction = "Alliance", player = true }
	local got
	local post = a.ns.UI.Detail.ShowPost
	a.ns.UI.Detail.ShowPost = function(self, name) got = name return post(self, name) end
	menu["Post a bounty"]()
	a.check()
	eq(got, "Fresh Foe")
	assert(a.G.DeadmarkWindow:IsShown())
	a.ns.UI.Detail.ShowPost = post
	for _, which in ipairs({ "ENEMY_PLAYER", "PLAYER" }) do
		menu, all = open(which, { unit = "target" })
		eq(all, "-,Deadmark,Show the bounty: |W1g|w", "one's own bounty is there already")
	end
	menu["Show the bounty: |W1g|w"]()
	a.check()
	eq(a.ns.Ledger:View(a.ns.UI.Detail.id).target, TARGET)
	a.units.focus = { name = "Shared Foe", guid = "Player-9-S", faction = "Alliance", player = true }
	w:advance(2)
	assert(b.ns.Contracts:Post("Shared Foe", 3 * GOLD, 24, 0))
	w:advance(10)
	menu, all = open("FOCUS", { unit = "focus" })
	eq(all, "-,Deadmark,Post a bounty,Show the bounty: |W3g|w")
	assert(a.ns.Contracts:Post("Shared Foe", 2 * GOLD, 24, 0))
	menu, all = open("FOCUS", { unit = "focus" })
	eq(all, "-,Deadmark,Show the bounty: |W2g|w", "one's own, not the sum")
	a.units.friend = { name = "Old Pal", guid = "Player-9-P", faction = "Horde", player = true }
	a.units.wolf = { name = "Wolf", guid = "Creature-1", faction = "Alliance" }
	for _, context in ipairs({ { unit = "friend" }, { unit = "wolf" }, { unit = "mouseover" }, { unit = a.secret }, { name = "From Chat" }, a.secret, 5 }) do
		local _, none = open("PLAYER", context)
		eq(none, "")
	end
end

-- A server that never sends the "what's new" screen leaves the game's toasts off
-- for good. Then ours show by themselves: two at once, the others one by one.
b.alertsOff, b.toasts = true, 0
local function shownToasts()
	local list = {}
	for _, f in ipairs(b.frames) do
		if f.template == "DeadmarkToastTemplate" and f:IsShown() then list[#list + 1] = f end
	end
	return list
end
for i = 1, 4 do b.ns.Bus:Emit("NEWS", "youOwe", nil, GOLD * i, "Name " .. i) end
b.check()
eq(#shownToasts(), 2)
eq(b.toasts, 2)
for i = 3, 4 do
	shownToasts()[1]:Hide()
	w:advance(1)
	eq(#shownToasts(), 2)
	eq(b.toasts, i)
end
for _, f in ipairs(shownToasts()) do f:Hide() end
w:advance(1)
eq(#shownToasts(), 0)
b.check()
-- A click on one of ours. The game's own click code would look for its stack.
do
	local id = next(b.ns.Ledger.contracts)
	local inGame = b.G.AlertFrame_OnClick
	b.G.AlertFrame_OnClick = function() error("no stack") end
	for _, button in ipairs({ "RightButton", "LeftButton" }) do
		b.ns.UI.Detail:ShowNothing()
		b.ns.Bus:Emit("NEWS", "gotPaid", b.ns.Ledger:View(id))
		local frame = shownToasts()[1]
		assert(frame.Paid:IsShown() and not frame.Dead, "the stamp")
		local played = b.played or 0
		w:advance(0.1)
		eq(b.stuck, nil)
		eq(b.played, played + 1)
		frame.scripts.OnClick(frame, button)
		eq(frame:IsShown(), false)
		eq(b.ns.UI.Detail.id, button == "LeftButton" and id or nil)
	end
	b.G.AlertFrame_OnClick = inGame
	b.check()
end

-- Nothing the others did wrote to the chat.
eq(#a.prints, 1)
w:advance(4000)
a.check() b.check()

-- Every picture the code names is there, in a form the game can load. The game
-- shows a missing or odd one as a green square, without an error.
do
	local source = {}
	for _, path in ipairs({ "UI/Skin.lua", "UI/Lists.lua", "UI/Detail.lua", "UI/Form.lua", "UI/World.lua", "UI/Window.lua", "Deadmark.toc" }) do
		local file = assert(io.open(path, "rb"))
		source[#source + 1] = file:read("*a")
		file:close()
	end
	source = table.concat(source)
	local power = { [32] = true, [64] = true, [128] = true, [256] = true, [512] = true }
	for _, name in ipairs({ "Icon", "Unknown", "UnknownSmall", "Wanted", "Dead", "Paid", "Mark", "Gold", "Silver", "Bronze", "Empty", "Crest" }) do
		assert(source:find('"' .. name .. '"', 1, true), name .. " is not used")
		local file = assert(io.open("Art/" .. name .. ".tga", "rb"), name .. " is missing")
		local head = file:read(18)
		file:close()
		assert(head:byte(3) == 2 and head:byte(17) == 32, name .. ": plain, with 32 bits")
		assert(power[head:byte(13) + head:byte(14) * 256] and power[head:byte(15) + head:byte(16) * 256], name .. ": sides")
	end
	for name in source:gmatch('UI%.Drawing%([^"]*"%u+", "(%a+)"') do
		assert(io.open("Art/" .. name .. ".tga", "rb"), name):close()
	end
end

assert(io.open("UI/Toast.xml"):read("*a"):find("Art\\Toast\"", 1, true) and io.open("Art/Toast.tga", "rb"), "the alert's own picture")

-- What the sheet answered to a click goes when the contract has moved on.
do
	local world = h.world()
	local poster, hunter = world:client("Mira Stormhold"), world:client("Hunt Er")
	for _, x in ipairs({ poster, hunter }) do
		x.players[TGUID] = TARGET
		x.load(nil)
	end
	world:advance(60)
	local _, _, bounty = poster.ns.Contracts:Post(TARGET, GOLD, 24, 0)
	world:advance(5)
	hunter.ns.UI:Open(bounty)
	-- A sighting that arrives must not move the buttons under the mouse.
	local function places()
		local list = {}
		for i, b in ipairs(detail(hunter).buttons) do
			local at = b:IsShown() and b.points[#b.points]
			list[i] = at and at[4] .. "," .. at[5] or "-"
		end
		return table.concat(list, " ")
	end
	local before = places()
	eq(button(hunter, "Not seen yet").enabled, false)
	hunter.ns.Sightings.Of = function() return { map = 1434, x = 0.3, y = 0.4, at = hunter.G.GetServerTime() } end
	hunter.ns.UI:Refresh()
	eq(button(hunter, "Pin on map").enabled, true)
	eq(places(), before)
	press(hunter, "Claim the hunt")
	world:advance(2)
	assert(detail(hunter).problem:GetText():find("yours for 2 h", 1, true))
	hunter.fire("PARTY_KILL", hunter.guid, TGUID)
	world:advance(2)
	eq(hunter.ns.Ledger:View(bounty).state, "killed")
	assert(not detail(hunter).problem:GetText():find("yours for 2 h", 1, true), "a stale answer")
	hunter.check()
end

-- One picture for a kill the game recorded, however many bounties it fills.
-- None for a report by hand, or when switched off.
do
	local function kill(setting, how)
		local world = h.world()
		local x1, x2, hunter = world:client("Mira Stormhold"), world:client("Brann Ironfoot"), world:client("Hunt Er")
		for _, x in ipairs({ x1, x2, hunter }) do
			x.players[TGUID] = TARGET
			x.load(nil)
		end
		world:advance(60)
		hunter.ns.settings:Set("killShots", setting)
		local _, _, bounty = x1.ns.Contracts:Post(TARGET, GOLD, 24, 0)
		x2.ns.Contracts:Post(TARGET, GOLD, 24, 0)
		world:advance(5)
		if how == "hand" then
			hunter.ns.Proof:SubmitByHand(bounty)
		else
			hunter.fire("PARTY_KILL", hunter.guid, TGUID)
			eq(hunter.shots, 0, "before the toast is there")
		end
		world:advance(3)
		hunter.check()
		return hunter.shots
	end
	eq(kill(true), 1, "two bounties, one picture")
	eq(kill(false), 0)
	eq(kill(true, "hand"), 0)
end

-- A lost record says when it would take something back.
do
	local world = h.world()
	local mira, evil = world:client("Mira Stormhold"), world:client("Ev Il")
	mira.load(nil)
	evil.load(nil)
	world:advance(60)
	mira.ns.Contracts:Post(TARGET, 5 * GOLD, 48, 0)
	world:advance(5)
	local bounty, copy = next(mira.ns.Ledger.contracts), {}
	for k, v in pairs(mira.ns.Ledger:Contract(bounty)) do copy[k] = v end
	copy.rev, copy.off, copy.direct = 2, 1, nil
	world:deliver(evil, "Deadmark", "1R;1;" .. evil.ns.Codec.Encode(copy), "WHISPER", mira.name)
	world:advance(1)
	assert(mira.ns.Ledger:Lost(bounty))
	mira.ns.UI:Open(bounty)
	mira.check()
	assert(lines(mira):find("Your bounty.*taken back"), lines(mira))
end
