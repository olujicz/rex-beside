-- rex-beside: In the command palette: the actions ask for what the command line would
-- pass, with rex.ui.input and rex.ui.pick.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local call = core.call

function I.interactive(ctx) return ctx and (ctx.origin == "palette" or ctx.origin == "key") end

-- Commands that take a subcommand or target, so the label comes from that
-- instead ("npm run dev" is "dev", "cargo test" is "test").
local runners = {
    npm = true,
    pnpm = true,
    yarn = true,
    bun = true,
    npx = true,
    make = true,
    just = true,
    cargo = true,
    go = true,
    python = true,
    python3 = true,
    uv = true,
    mise = true,
    docker = true,
    poetry = true,
    bundle = true,
    rails = true,
    mix = true,
}

-- A short label for a command typed in the palette.
function I.label_for(command)
    local words = {}
    for word in command:gmatch("%S+") do
        words[#words + 1] = word
    end
    local function base(word) return word:match("([^/]+)/*$") or word end
    local pick = base(words[1] or "cmd")
    if runners[pick] then
        for i = 2, #words do
            if not words[i]:match("^%-") and words[i] ~= "run" and words[i] ~= "exec" then
                pick = base(words[i])
                break
            end
        end
    end
    pick = pick:gsub("[^%w._-]", "")
    if pick == "" then pick = "cmd" end
    return pick:sub(1, 24)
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

local layout_notes = {
    { "column", "A column beside your pane, even heights" },
    { "row", "A row below your pane, even widths" },
    { "mixed", "Markdown on the right, commands in a row below" },
    { "auto", "Pick for this pane's size" },
}

-- Picker items for the layouts, marking the tab's current one and what
-- auto would pick.
function I.layout_items(current, auto_pick)
    local items = {}
    for _, note in ipairs(layout_notes) do
        local name, text = note[1], note[2]
        if name == "auto" and auto_pick then text = text .. " (now " .. auto_pick .. ")" end
        items[#items + 1] = {
            id = name,
            title = name,
            subtitle = text,
            detail = name == current and "current" or nil,
            icon = "gear",
        }
    end
    return items
end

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

-- Lists the tab's side panes with their state; the chosen one can be
-- focused, zoomed or closed.
function I.panes_menu(ctx)
    local panes = I.pane_list(ctx)
    if #panes == 0 then error("No side panes in this tab", 0) end
    local id = I.picked(rex.ui.pick({ title = "Side panes", items = I.pane_items(panes) }))
    if not id then return nil end
    local label
    for _, p in ipairs(panes) do
        if p.id == id then label = p.label end
    end
    local what = I.picked(rex.ui.pick({
        title = label,
        items = {
            { id = "focus", title = "Focus", subtitle = "Move to the pane" },
            {
                id = "zoom",
                title = "Zoom",
                subtitle = "Fill the tab with it; zoom again to restore",
            },
            { id = "close", title = "Close", subtitle = "Stop its command and close it" },
        },
    }))
    if what == "focus" then
        call("session.focus_block", { session_id = ctx.session_id, block_id = id })
    elseif what == "zoom" then
        call("session.zoom_block", { session_id = ctx.session_id, block_id = id })
    elseif what == "close" then
        I.close_side_panes(ctx, label)
    end
    return what
end

-- Asks which layout to arrange the tab's side panes into.
function I.arrange_menu(ctx)
    local current
    for _, p in ipairs(I.pane_list(ctx)) do
        current = current or (I.tab_state(ctx).tab[p.id] or {}).layout
    end
    local layout = I.picked(rex.ui.pick({
        title = "Arrange side panes",
        items = I.layout_items(current, I.auto_layout(I.caller_size(ctx))),
    }))
    if not layout then return nil end
    return I.arrange(ctx, layout)
end
