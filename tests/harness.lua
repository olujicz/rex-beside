-- Loads rex-beside from this checkout so tests can run its actions with
--   rex do tests/harness.lua --action NAME k=v
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
local repo = here:gsub("/tests$", "")
package.path = repo .. "/lua/?.lua;" .. package.path
require("rex-beside").setup({})
