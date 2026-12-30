-- Deadmark: UI/Links.lua
-- Author: Josh "Kkthnx" Russell
--
-- Bounties in chat. The game sends no links of addons, so what goes out is plain
-- text, [Deadmark: Name #id], and each player with the addon sees a link there.
local _, ns = ...
local L, Codec, Ledger, Compat, Bus, UI = ns.L, ns.Codec, ns.Ledger, ns.Compat, ns.Bus, ns.UI

local Links = {}
ns.Links = Links

local START = "[Deadmark: "
local PATTERN = "%[Deadmark: ([^%[%]|#]+) #(%w+)%]"
local PREFIX = "addon:Deadmark:"
local MAX_ID, MAX_NAME, PATIENCE = 7, 60, 15

-- No battle.net whispers: the sender's name is hidden there.
local CHATS = {
	"SAY", "YELL", "GUILD", "OFFICER", "PARTY", "PARTY_LEADER", "RAID", "RAID_LEADER", "RAID_WARNING",
	"INSTANCE_CHAT", "INSTANCE_CHAT_LEADER", "CHANNEL", "WHISPER", "WHISPER_INFORM", "COMMUNITIES_CHANNEL",
}

function Links.Tag(view)
	return START .. view.target .. " #" .. view.id .. "]"
end

-- The name on a link comes from our own board when we have the bounty, so that
-- nobody can write one name and lead to another.
function Links.Render(text, sender)
	return (text:gsub(PATTERN, function(name, id)
		if #id > MAX_ID or #name > MAX_NAME then
			return nil
		end
		local contract = Ledger:Contract(id)
		return ("|cffe0a040|H%s%s:%s|h[%s]|h|r"):format(PREFIX, id, Codec.Escape(Compat.CleanName(sender)), L["Deadmark: %s"]:format(contract and contract.target or name))
	end))
end

local function filter(_, event, text, sender, ...)
	if Compat.IsSecret(text) or Compat.IsSecret(sender) or type(text) ~= "string" or type(sender) ~= "string" or not text:find(START, 1, true) then
		return false
	end
	-- Whom a click asks. Our own whisper names who got it, and people from
	-- battle.net (arg13) have no name to whisper to.
	local account, from = select(11, ...), sender
	if event == "CHAT_MSG_WHISPER_INFORM" then
		from = ns.me
	elseif Compat.IsSecret(account) or account and account ~= 0 then
		from = ""
	end
	return false, Links.Render(text, from), sender, ...
end

local function read(link)
	if Compat.IsSecret(link) or type(link) ~= "string" or link:sub(1, #PREFIX) ~= PREFIX then
		return nil
	end
	local id, sender = link:sub(#PREFIX + 1):match("^(%w+):(.*)$")
	return id, sender and Codec.Unescape(sender)
end

-- Puts a bounty into the line the player is writing. False when there is none.
function Links.Insert(id)
	local view = id and Ledger:View(id)
	-- Not what the poster has not confirmed: the player would vouch for it.
	if not view or view.hearsay or not IsModifiedClick("CHATLINK") then
		return false
	end
	return ChatFrameUtil.InsertLink(Links.Tag(view)) == true
end

local wanted -- { id, sender }, a bounty we asked for after a click

local function open(id, sender)
	UI:Open(Ledger:Contract(id) and id or nil)
	wanted = nil
	if Ledger:Contract(id) or sender == "" or Ledger.Same(sender, ns.me) then
		if not Ledger:Contract(id) then
			UI.Say(L["This bounty is not on your board any more."])
		end
		return
	end
	local mine = { id = id, sender = sender }
	wanted = mine
	UI.Say(L["Asking %s for this bounty."]:format(sender))
	ns.Net:Fetch(sender, id)
	Bus:After(PATIENCE, function()
		if wanted == mine then
			wanted = nil
			UI.Say(L["%s did not send this bounty. It may be over, or they are offline."]:format(sender))
		end
	end)
end

Bus:On("BOARD_CHANGED", function()
	if wanted and Ledger:Contract(wanted.id) then
		local id = wanted.id
		wanted = nil
		if UI:IsOpen() then
			UI:Open(id)
		end
	end
end)

Bus:On("READY", function()
	for _, chat in ipairs(CHATS) do
		ChatFrameUtil.AddMessageEventFilter("CHAT_MSG_" .. chat, filter)
	end
	EventRegistry:RegisterCallback("SetItemRef", function(_, link)
		local id, sender = read(link)
		if id and IsModifiedClick("CHATLINK") then
			Links.Insert(id)
		elseif id then
			Bus.Run(open, id, sender)
		end
	end, Links)
	local shown
	EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkEnter", function(_, frame, link)
		local id = read(link)
		if not id then
			return
		end
		shown = true
		local view = Ledger:View(id)
		if view then
			UI.BountyTip(frame, view, "ANCHOR_CURSOR")
		else
			UI.Tip(frame, L["Deadmark"], L["Not on your board yet, so the name is only what the sender wrote. Click to ask them for the bounty."], "ANCHOR_CURSOR")
		end
	end, Links)
	EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkLeave", function()
		if shown then
			shown = nil
			UI.HideTip()
		end
	end, Links)
end)
