-- Deadmark: tests/run.lua
-- Author: Josh "Kkthnx" Russell
--
-- luajit tests/run.lua, from the addon's folder. Exit 1 when anything fails.
package.path = "tests/?.lua;" .. package.path
local h = require("harness")
local failed = 0
local function fail(text)
	failed = failed + 1
	print("  FAIL " .. text)
end
for _, path in ipairs(h.readTOC("Deadmark.toc")) do
	local file = io.open(path, "rb")
	if not file then
		fail("missing " .. path)
	else
		local text = file:read("*a")
		file:close()
		if path:find("%.lua$") then
			local ok, err = loadstring(text, "@" .. path)
			if not ok then fail(err) end
			if text:gsub("%-%-[^\n]*", ""):find("%f[%w_]goto%f[^%w_]") then fail(path .. " uses goto") end
		end
	end
end
for _, name in ipairs({ "libs", "ledger", "contracts", "everyday", "hostile", "exploits", "word", "tricks", "net", "transport", "world", "faces", "grudges", "links", "ui", "sheet", "honest", "forever" }) do
	local path = "tests/test_" .. name .. ".lua"
	local ok, err = pcall(dofile, path)
	if ok then print("  ok   " .. path) else fail(path .. ": " .. tostring(err)) end
end
print(failed == 0 and "all passed" or failed .. " failed")
os.exit(failed == 0 and 0 or 1)
