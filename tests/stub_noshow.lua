-- rex-beside from this checkout, except that beside_job_show fails, as when
-- Rex can't open the pane after the job has started.
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
local repo = here:gsub("/tests$", "")
package.path = repo .. "/lua/?.lua;" .. repo .. "/lua/?/init.lua;" .. package.path
require("rex-beside").setup({})
require("rex-beside.core").I.job_show = function() error("no room for a pane", 0) end
