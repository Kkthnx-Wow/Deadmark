-- Deadmark: Libs/Codec.lua
-- Author: Josh "Kkthnx" Russell
--
-- Turns records into short text for addon messages and back. What comes in was
-- written by strangers: Decode returns nil for anything that does not fit.
local _, ns = ...

local Codec = {}
ns.Codec = Codec

local floor, byte, char, sub = math.floor, string.byte, string.char, string.sub
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local MAX_NUMBER = 2 ^ 52

function Codec.ToBase36(n)
	assert(n >= 0 and n <= MAX_NUMBER and n == floor(n), "not a whole number")
	local out = ""
	repeat
		local rest = n % 36
		out = sub(DIGITS, rest + 1, rest + 1) .. out
		n = (n - rest) / 36
	until n == 0
	return out
end

function Codec.FromBase36(text)
	if #text == 0 or #text > 10 or text:find("[^0-9a-z]") then
		return nil
	end
	-- tonumber(text, 36) stops at 32 bits.
	local n = 0
	for i = 1, #text do
		local b = byte(text, i)
		n = n * 36 + (b < 58 and b - 48 or b - 87)
	end
	return n
end

-- What four base 36 digits can hold, for short sums.
Codec.FOUR_DIGITS = 36 ^ 4

-- A checksum for finding differences and building short ids. It is not a
-- signature: anybody can work it out.
function Codec.Checksum(text)
	local h = 5381
	for i = 1, #text do
		h = (h * 257 + byte(text, i)) % 4294967291
	end
	return h
end

function Codec.Escape(text)
	return (text:gsub("[%%;,~|%c]", function(c)
		return ("%%%02x"):format(byte(c))
	end))
end

function Codec.Unescape(text)
	return (text:gsub("%%(%x%x)", function(hex)
		return char(tonumber(hex, 16))
	end))
end

function Codec.Split(text)
	local out, from = {}, 1
	while true do
		local at = text:find(";", from, true)
		if not at then
			out[#out + 1] = sub(text, from)
			return out
		end
		out[#out + 1] = sub(text, from, at - 1)
		from = at + 1
	end
end

-- Fields that every record has, then those of its type. "n" is a whole number,
-- "s" a text, "m" map coordinates from 0 to 1 kept to a thousandth.
-- The addon says which: type = { field, kind, field, kind, ... }.
Codec.SCHEMA = {}

local function goodId(id)
	return type(id) == "string" and #id <= 7 and id:find("^%w+$") ~= nil
end

local function whole(n)
	return type(n) == "number" and n >= 0 and n <= MAX_NUMBER and n == floor(n)
end

-- Is this a record as Decode makes them? For saved data, which a crash or a
-- text editor can damage.
function Codec.Fits(rec)
	local schema = type(rec) == "table" and Codec.SCHEMA[rec.t]
	if not schema or not goodId(rec.id) or type(rec.author) ~= "string" or not whole(rec.rev) or not whole(rec.ts) then
		return false
	end
	for i = 1, #schema, 2 do
		local value, kind = rec[schema[i]], schema[i + 1]
		if kind == "s" and type(value) ~= "string" or kind == "n" and not whole(value)
			or kind == "m" and not (type(value) == "number" and value >= 0 and value <= 1) then
			return false
		end
	end
	return true
end

function Codec.Encode(rec)
	local out = { rec.t, rec.id, Codec.Escape(rec.author), Codec.ToBase36(rec.rev), Codec.ToBase36(rec.ts) }
	local schema = Codec.SCHEMA[rec.t]
	for i = 1, #schema, 2 do
		local value, kind = rec[schema[i]], schema[i + 1]
		if kind == "s" then
			out[#out + 1] = Codec.Escape(value)
		elseif kind == "m" then
			out[#out + 1] = Codec.ToBase36(floor(value * 1000 + 0.5))
		else
			out[#out + 1] = Codec.ToBase36(value)
		end
	end
	return table.concat(out, ";")
end

function Codec.Decode(parts, from)
	local t = parts[from]
	local schema = t and Codec.SCHEMA[t]
	if not schema or #parts ~= from + 4 + #schema / 2 then
		return nil
	end
	local rec = {
		t = t,
		id = parts[from + 1],
		author = Codec.Unescape(parts[from + 2]),
		rev = Codec.FromBase36(parts[from + 3]),
		ts = Codec.FromBase36(parts[from + 4]),
	}
	if not goodId(rec.id) or not rec.rev or not rec.ts then
		return nil
	end
	for i = 1, #schema, 2 do
		local text, kind = parts[from + 5 + (i - 1) / 2], schema[i + 1]
		local value
		if kind == "s" then
			value = Codec.Unescape(text)
		else
			value = Codec.FromBase36(text)
			if value and kind == "m" then
				value = value <= 1000 and value / 1000 or nil
			end
		end
		if value == nil then
			return nil
		end
		rec[schema[i]] = value
	end
	return rec
end
