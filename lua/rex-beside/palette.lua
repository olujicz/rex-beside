-- rex-beside: In the command palette: the actions ask for what the command line would
-- pass, with rex.ui.input and rex.ui.pick.
local core = require("rex-beside.core")
local I = core.I
local call = core.call

function I.interactive(ctx) return ctx and (ctx.origin == "palette" or ctx.origin == "key") end

-- A short label for a command typed in the palette: its program's name.
function I.label_for(command)
    local first = command:match("%S+") or ""
    local label = (first:match("([^/]+)/*$") or first):gsub("[^%w._-]", "")
    if label == "" then label = "cmd" end
    return label:sub(1, 24)
end

-- Picker items for side panes: label, what it's doing, and its state.
function I.pane_items(panes)
    local items = {}
    for _, p in ipairs(panes) do
        items[#items + 1] = {
            id = p.id,
            title = p.label,
            subtitle = p.detail ~= "" and p.detail or nil,
            detail = p.state,
            icon = p.label == "markdown" and "document" or "terminal",
        }
    end
    return items
end

-- What a rex.ui call returned, or nil when cancelled; other failures raise.
function I.picked(value, reason, detail)
    if value then return value end
    if reason and reason ~= "cancelled" then error(detail or reason, 0) end
end

-- Asks for a command and runs it beside the caller.
function I.run_prompt(ctx)
    I.require_pane(ctx)
    local command = I.picked(rex.ui.input({
        title = "Run beside",
        placeholder = "npm run dev",
        confirm = "Run beside",
    }))
    if not command or not command:match("%S") then return nil end
    return I.open_beside(ctx, {
        label = I.label_for(command),
        argv = { "/bin/sh", "-c", command },
        wrap = true,
    })
end

-- Lists the tab's side panes with their state and focuses the chosen one.
function I.panes_menu(ctx)
    local panes = I.pane_list(ctx)
    if #panes == 0 then error("No side panes in this tab", 0) end
    local id = I.picked(rex.ui.pick({ title = "Side panes", items = I.pane_items(panes) }))
    if not id then return nil end
    call("session.focus_block", { session_id = ctx.session_id, block_id = id })
    return id
end
