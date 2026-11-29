-- Runs rex-beside's command palette flows with scripted answers in place of
-- rex.ui. Run: rex do tests/palette.lua session=ID block=ID tmp=DIR
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
package.path = here:gsub("/tests$", "")
    .. "/lua/?.lua;"
    .. here:gsub("/tests$", "")
    .. "/lua/?/init.lua;"
    .. package.path
local M = require("rex-beside")
M.setup({ markdown_viewer = { "sh", "-c", "sleep 60", "viewer" } })
local I = M._internal
local ctx = { session_id = rex.args.session, block_id = rex.args.block, origin = "palette" }

-- Each rex.ui call takes the next scripted answer; the asked titles are kept.
local answers, asked = {}, {}
local function answer(spec)
    asked[#asked + 1] = spec.title
    local a = table.remove(answers, 1)
    if type(a) == "function" then a = a(spec) end
    if a == nil then return nil, "cancelled" end
    return a
end
rex.ui = { input = answer, pick = answer }
local function check(ok, what)
    if not ok then error(what .. " (asked: " .. table.concat(asked, ", ") .. ")", 0) end
end
local function labels()
    local out = {}
    for _, p in ipairs(I.pane_list(ctx)) do
        out[#out + 1] = p.label
    end
    table.sort(out)
    return table.concat(out, ",")
end

-- Run Command Beside…: the typed command runs, labelled from its words.
answers = { "sleep 60" }
I.run_prompt(ctx)
check(labels():find("sleep", 1, true) ~= nil, "no pane from the prompt: " .. labels())

-- Cancelling the prompt opens nothing.
local before = labels()
answers = { nil }
check(I.run_prompt(ctx) == nil and labels() == before, "a cancelled prompt opened a pane")

-- Side Panes…: choosing a pane focuses it.
local chosen
answers = {
    function(spec)
        for _, item in ipairs(spec.items) do
            if item.title == "sleep" then chosen = item.id end
        end
        return chosen
    end,
}
local returned = I.panes_menu(ctx)
check(chosen ~= nil and returned == chosen, "panes menu chose nothing")
local view = rex.call("session.view", { session_id = ctx.session_id }) or {}
local focused
for _, w in ipairs(view.windows or {}) do
    focused = focused or w.focused_block_id
end
check(focused == chosen, "panes menu did not focus the pane")

-- Show Markdown Beside… without a file opens the picker.
answers = { function(spec) return spec.items[1].id end }
local shown = I.show_markdown_pick(ctx)
check(shown and shown.block_id, "markdown picker opened nothing")
return "ok"
