-- Deadmark: tests/test_links.lua
-- Author: Josh "Kkthnx" Russell
--
-- Bounties in chat: plain text on the way, a link for who has the addon.
local h = require("harness")
local eq, GOLD = h.equal, 10000
local TARGET = "Vex Nightfall"

local w = h.world()
local a, b = w:client("Mira Stormhold"), w:client("Hunt Er")
a.load(nil)
w:advance(60)
assert(a.ns.Contracts:Post(TARGET, 5 * GOLD, 48, 0))
w:advance(5)
local id = next(a.ns.Ledger.contracts)
local line = a.ns.UI.Detail.ShareText(a.ns.Ledger:View(id))
assert(line:find("[Deadmark: Vex Nightfall #" .. id .. "]", 1, true) and not line:find("|", 1, true))

local function hear(x, text, sender, event)
	return select(2, x.filters[event or "CHAT_MSG_CHANNEL"](nil, event, text, sender, "third"))
end
local function linkIn(text)
	return text:match("|H(.-)|h")
end
local function click(x, link)
	x.callbacks.SetItemRef(link, link, "LeftButton")
	x.check()
end

-- Everybody sees a link, and the rest of the line stays.
local seen, sender, third = hear(a, line, a.name)
eq(sender, a.name)
eq(third, "third")
assert(seen:find("[Deadmark: Vex Nightfall]", 1, true) and seen:find("Reward 5g", 1, true))
eq(hear(a, "[Linen Cloth] for sale", b.name), nil, "other lines are left alone")

-- A click opens the bounty.
click(a, linkIn(seen))
eq(a.ns.UI.Detail.id, id)

-- Somebody new, whose board has not heard of it, asks who posted the line.
b.load(nil)
local link = linkIn(hear(b, line, a.name))
eq(b.ns.Ledger:Contract(id), nil)
click(b, link)
w:advance(4)
assert(b.ns.Ledger:Contract(id), "it came")
eq(b.ns.UI.Detail.id, id)
eq(#b.prints, 2)

-- An invented one leads nowhere and says so once.
w:advance(30)
click(b, linkIn(hear(b, "[Deadmark: Any One #zzzz]", "Gone Away")))
w:advance(20)
eq(#b.prints, 4)
b.check()

-- A false name on a real number: the link shows who it really is.
assert(hear(b, "[Deadmark: Innocent Bob #" .. id .. "]", "Ev Il"):find("[Deadmark: Vex Nightfall]", 1, true))
-- Rubbish stays text.
for _, bad in ipairs({ "[Deadmark: ", "[Deadmark: A #]", "[Deadmark: A|r #abc]", "[Deadmark: A #abcdefgh]", "[Deadmark: #abc]" }) do
	eq(linkIn(hear(b, bad, "Ev Il")), nil, bad)
end
click(b, "addon:Other:thing")
click(b, "addon:Deadmark:")
click(b, "addon:Deadmark:%%%:x")

-- Hovering shows the terms.
b.callbacks["ChatFrame.OnHyperlinkEnter"](b.G.UIParent, link)
b.callbacks["ChatFrame.OnHyperlinkLeave"]()
b.check()

-- Shift and a click put it into the line that is being written.
b.shift, b.typing = true, "look "
click(b, link)
eq(b.typing, "look [Deadmark: Vex Nightfall #" .. id .. "]")
b.ns.UI.Detail:ShowNothing()
click(b, "addon:Deadmark:abc:Ev Il")
eq(b.ns.UI.Detail.id, nil, "shift never opens or asks")
b.typing = nil
click(b, link)

-- Hidden text during a boss fight.
b.shift = nil
eq(b.filters.CHAT_MSG_SAY(nil, nil, b.secret, b.secret), false)

-- Whom a click asks: not who got our own whisper, and nobody from battle.net.
assert(linkIn(hear(b, line, "Mira Stormhold", "CHAT_MSG_WHISPER_INFORM")):find(b.name:gsub(" ", ".-"), 1))
local text = select(2, b.filters.CHAT_MSG_COMMUNITIES_CHANNEL(nil, "CHAT_MSG_COMMUNITIES_CHANNEL", line, "|Kq1|k", "", "", "", "", 0, 0, "", 0, 1, "", 77))
assert(linkIn(text):find(":$"))
