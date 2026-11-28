-- Rex config fixture: loads rex-beside from this checkout.
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
package.path = here:gsub("/tests/fixtures$", "")
    .. "/lua/?.lua;"
    .. here:gsub("/tests/fixtures$", "")
    .. "/lua/?/init.lua;"
    .. package.path
require("rex-beside").setup({
    keys = { pick_markdown = "ctrl+cmd+m", close_side_panes = "ctrl+cmd+x" },
})
