-- Rex config fixture: rex-beside with a misspelled option and a bad place.
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
package.path = here:gsub("/tests/fixtures$", "")
    .. "/lua/?.lua;"
    .. here:gsub("/tests/fixtures$", "")
    .. "/lua/?/init.lua;"
    .. package.path
require("rex-beside").setup({ place = "rigth", markdown_veiwer = { "glow" } })
