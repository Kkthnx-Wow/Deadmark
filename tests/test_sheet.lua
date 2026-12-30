-- Deadmark: tests/test_sheet.lua
-- Author: Josh "Kkthnx" Russell
--
-- What the window offers and says in each state of a bounty: no button that is
-- refused, no gold promised that nobody owes.
local A = dofile("tests/scene.lua")
local eq, GOLD, HOUR = A.h.equal, A.GOLD, A.HOUR

local function open(x, id)
	if not x.ns.UI:IsOpen() then x.G.Deadmark_Toggle() end
	x.ns.UI:Select(id) x.ns.UI:Refresh()
	x.check()
end
local function has(x, text)
	for _, f in ipairs(x.frames) do
		if f:IsShown() and f:GetText() == text and f.action then return true end
	end
	return false
end
-- The rows and the line of text on the sheet.
local function says(x, text)
	local page
	for _, f in ipairs(x.frames) do page = f.problem and f.rows and f or page end
	local out = { page.problem:GetText() }
	for _, r in ipairs(page.rows) do
		if r.label:IsShown() then out[#out + 1] = r.label:GetText() .. ": " .. r.value:GetText() end
	end
	return table.concat(out, "\n"):find(text, 1, true) ~= nil
end
local function row(x, page)
	x.ns.UI:ShowPage(page) x.check()
	return x.ns.UI.pages[page].box.drawnRows[1]
end

-- A kill under somebody else's claim.
do
	local w, a, id = A.setup(0)
	local mira, hunt, evil, wit = a[1], a[2], a[3], a[4]
	assert(wit.ns.Contracts:AddGold(id, GOLD)) w:advance(5)
	assert(evil.ns.Contracts:Claim(id)) w:advance(5)
	A.kill(w, hunt) w:advance(20)
	open(hunt, id) open(wit, id) open(mira, id)
	assert(not has(hunt, "Pledge gold") and not has(hunt, "Claim the hunt"))
	assert(says(hunt, "Reported by") and not says(hunt, "Also reported by"))
	assert(says(hunt, "Your kill counts only if Mira Stormhold pays for it."))
	eq(row(hunt, 2).info:GetText(), "You killed, Mira Stormhold decides")
	assert(not has(wit, "Take back pledge"), "it would be refused")
	assert(says(wit, "Pay once the poster has picked the hunter."))
	assert(has(mira, "I have paid") and #mira.ns.Contracts:Payable(mira.ns.Ledger:View(id)) > 0)
end

-- Two kills: only the poster can pay, and only the poster is told to.
do
	local w, a, id = A.setup(0)
	local mira, hunt, evil, wit = a[1], a[2], a[3], a[4]
	assert(wit.ns.Contracts:AddGold(id, GOLD)) w:advance(5)
	A.kill(w, hunt) w:advance(60)
	local function owes(x) return x.ns.Contracts:Role(x.ns.Ledger:View(id)).owes end
	eq(owes(wit), GOLD)
	A.kill(w, evil) w:advance(60)
	eq(owes(wit), nil) eq(owes(mira), 5 * GOLD)
	assert(mira.ns.Contracts:RecordPaid(id, evil.name, 5 * GOLD, "h")) w:advance(20)
	eq(owes(wit), GOLD)
end

-- A kill the poster turned down, and all kills of a hunter.
do
	local w, a, id = A.setup(0)
	local mira, hunt = a[1], a[2]
	A.kill(w, hunt) w:advance(5)
	assert(mira.ns.Contracts:Dispute(id)) w:advance(20)
	open(hunt, id)
	assert(says(hunt, "The poster turned your kill down."))
	eq(row(hunt, 2).info:GetText(), "Mira Stormhold turned your kill down")
	A.kill(w, hunt) w:advance(5)
	assert(mira.ns.Contracts:Dispute(id)) w:advance(20)
	local news = {}
	hunt.ns.Bus:On("NEWS", function(kind) news[#news + 1] = kind end)
	A.kill(w, hunt) w:advance(20)
	eq(table.concat(news, ","):find("second"), nil, "nobody was first")
	hunt.check()
end

-- Somebody finds a bounty on themselves.
do
	local w, a = A.setup(0)
	local mira, hunt = a[1], a[2]
	local _, _, id = mira.ns.Contracts:Post(hunt.name, GOLD, 24, 0)
	w:advance(20)
	open(hunt, id)
	assert(not has(hunt, "Claim the hunt") and not has(hunt, "Pledge gold"))
end

-- Ignoring takes a full name, however it is typed.
do
	local w, a = A.setup(0)
	local slash = a[1].G.SlashCmdList.DEADMARK
	slash("ignore Evil") eq(next(a[1].ns.Ledger.ignored), nil)
	slash("ignore \195\169va \195\182st") assert(a[1].ns.Ledger.ignored["\195\137va \195\150st"])
	slash("unignore \195\169va \195\182st") eq(next(a[1].ns.Ledger.ignored), nil)
	a[1].check()
end
