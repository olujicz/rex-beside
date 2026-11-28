-- rex-beside: Layouts: where side panes go, keeping their sizes even, and arranging
-- open panes into another layout.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local call, terminal, places = core.call, core.terminal, core.places

I.layouts = { auto = true, column = true, row = true, mixed = true, split = true }

-- The layout auto picks for a caller of cols x rows cells: room for a
-- readable column (about 70 columns at 45%) or row (about 12 rows at 40%).
function I.auto_layout(cols, rows)
    if not (cols and rows) then return "column" end
    if cols >= 200 and rows >= 45 then return "mixed" end
    if cols >= 156 then return "column" end
    if rows >= 30 then return "row" end
    return "column"
end

local beside = { right = true, left = true }

-- The group a pane joins under layout: its name, where the group sits
-- relative to the caller, and whether it spans the caller's other side
-- panes too (mixed's Markdown column runs the full height). place is the
-- -p the caller asked for, if any.
-- Panes you read or edit, not commands: Markdown and editors.
function I.is_document_label(label)
    return label == "markdown" or label == "editor" or (label or ""):sub(1, 5) == "edit:"
end

function I.group_for(layout, label, place)
    if layout == "mixed" then
        if I.is_document_label(label) then return "docs", "right", true end
        return "commands", "below"
    elseif layout == "row" then
        return "side", (place and not beside[place]) and place or "below"
    end
    return "side", (place and beside[place]) and place or "right"
end

-- How a group stacks: a column beside the caller grows downwards (a
-- vertical split), a row above or below grows to the right.
function I.stack_direction(place) return beside[place] and "vertical" or "horizontal" end

-- Block ID -> rect ({ x, y, w, h } as fractions of the window) for every
-- leaf under a layout node.
function I.leaf_rects(node, out)
    out = out or {}
    if node.block_id then
        out[node.block_id] = node.rect
    elseif node.split then
        I.leaf_rects(node.split.before, out)
        I.leaf_rects(node.split.after, out)
    end
    return out
end

-- The ID of the smallest split that holds every block in ids, or nil.
function I.enclosing_split(node, ids)
    local split = node.split
    if not split then return nil end
    for _, side in ipairs({ split.before, split.after }) do
        local found = I.enclosing_split(side, ids)
        if found then return found end
    end
    local leaves = I.leaf_rects(node)
    for _, id in ipairs(ids) do
        if not leaves[id] then return nil end
    end
    return split.split_id
end

-- The resizes that give ordered (block IDs along the stack) equal shares:
-- for each neighbouring pair, the innermost split of direction with one on
-- each side gets the share of the group's panes on its before side.
function I.balance_steps(tree, ordered, direction)
    local member = {}
    for _, id in ipairs(ordered) do
        member[id] = true
    end
    local function count(node)
        local n = 0
        for id in pairs(I.leaf_rects(node)) do
            if member[id] then n = n + 1 end
        end
        return n
    end
    local function innermost(node, a, b)
        local split = node.split
        if not split then return nil end
        local found = innermost(split.before, a, b) or innermost(split.after, a, b)
        if found then return found end
        if split.direction == direction then
            local before, after = I.leaf_rects(split.before), I.leaf_rects(split.after)
            if before[a] and after[b] then return split end
        end
    end
    local steps = {}
    for i = 1, #ordered - 1 do
        local split = innermost(tree, ordered[i], ordered[i + 1])
        if split then
            local nb, na = count(split.before), count(split.after)
            steps[#steps + 1] = {
                before = ordered[i],
                after = ordered[i + 1],
                ratio = nb / (nb + na),
            }
        end
    end
    return steps
end

-- The caller's tiled layout tree and its leaf rects.
function I.window_layout(ctx)
    local view = call("session.view", { session_id = ctx.session_id })
    for _, w in ipairs(view.windows or {}) do
        for _, layer in ipairs(w.layers or {}) do
            if layer.layout then
                local rects = I.leaf_rects(layer.layout)
                if rects[ctx.block_id] then return layer.layout, rects end
            end
        end
    end
    return nil, {}
end

-- The tab's panes in group, ordered along its stack.
function I.group_members(st, group, rects)
    local ids, place = {}, nil
    for id, e in pairs(st.tab) do
        if e.group == group and rects[id] then
            ids[#ids + 1] = id
            place = e.place
        end
    end
    local axis = I.stack_direction(place or "right") == "vertical" and 2 or 1
    table.sort(ids, function(a, b) return rects[a][axis] < rects[b][axis] end)
    return ids, place
end

-- Evens out every group in the caller's tab.
function I.balance(ctx, st)
    local tree, rects = I.window_layout(ctx)
    if not tree then return end
    local seen = {}
    for _, e in pairs(st.tab) do
        if e.group and not seen[e.group] then
            seen[e.group] = true
            local ids, place = I.group_members(st, e.group, rects)
            local direction = I.stack_direction(place or "right")
            for _, step in ipairs(I.balance_steps(tree, ids, direction)) do
                rex.call("session.resize_pane", {
                    session_id = ctx.session_id,
                    direction = direction,
                    before_block_id = step.before,
                    after_block_id = step.after,
                    ratio = step.ratio,
                })
            end
        end
    end
end

-- The layout an arrange (or a tab's first pane) resolves to: layout, else
-- the configured one, with auto decided from the caller's size.
function I.resolve_layout(ctx, layout)
    layout = layout or (M.config or {}).layout or "auto"
    if not I.layouts[layout] then error("layout must be auto, column, row, mixed or split", 0) end
    if layout == "auto" then layout = I.auto_layout(I.caller_size(ctx)) end
    return layout
end

-- The layout for a new pane: the tab's, if it has side panes already;
-- otherwise what was asked for (an explicit -p picks column or row), else
-- the configured one, with auto decided from the caller's size.
function I.choose_layout(ctx, st, opts)
    for _, e in pairs(st.tab) do
        if e.layout then return e.layout end
    end
    local layout = opts.layout
    if not layout and opts.place then layout = beside[opts.place] and "column" or "row" end
    return I.resolve_layout(ctx, layout)
end

-- Moves the tab's side panes into layout (nil: the configured one, so auto
-- is decided afresh for the caller's current size). Programs keep running:
-- the panes are detached and placed again, spanning groups first, each
-- group in its current order. Returns the layout and how many panes moved.
function I.arrange(ctx, layout)
    local config = M.config or {}
    local st = I.tab_state(ctx)
    layout = I.resolve_layout(ctx, layout)
    if layout == "split" then error("arrange into column, row, mixed or auto", 0) end
    local _, rects = I.window_layout(ctx)
    local ids = {}
    for id in pairs(st.tab) do
        if rects[id] then ids[#ids + 1] = id end
    end
    if #ids == 0 then return layout, 0 end
    table.sort(ids, function(a, b)
        local ra, rb = rects[a], rects[b]
        if ra[2] ~= rb[2] then return ra[2] < rb[2] end
        return ra[1] < rb[1]
    end)

    -- Groups in placing order: ones that span the others first.
    local groups, order = {}, {}
    for _, id in ipairs(ids) do
        local group, place, span = I.group_for(layout, st.blocks[id].label)
        if not groups[group] then
            groups[group] = { place = place, span = span, ids = {} }
            order[#order + 1] = group
        end
        table.insert(groups[group].ids, id)
        local e = st.tab[id]
        e.layout, e.group, e.place = layout, group, place
    end
    table.sort(
        order,
        function(a, b) return (groups[a].span and 1 or 0) > (groups[b].span and 1 or 0) end
    )

    for _, id in ipairs(ids) do
        call("session.detach_block", { session_id = ctx.session_id, block_id = id })
    end
    local placed = {}
    local ok, err = pcall(function()
        for _, name in ipairs(order) do
            local g = groups[name]
            for i, id in ipairs(g.ids) do
                local params
                if i == 1 then
                    local split = I.split_params(g.place, config.ratio or 45)
                    params = {
                        anchor_block_id = ctx.block_id,
                        direction = split.direction,
                        side = split.side,
                        ratio = split.ratio,
                    }
                else
                    params = {
                        anchor_block_id = g.ids[i - 1],
                        direction = I.stack_direction(g.place),
                        side = "after",
                        ratio = 0.5,
                    }
                end
                params.session_id, params.block_id = ctx.session_id, id
                call("session.move_block", params)
                placed[id] = true
            end
        end
    end)
    if not ok then
        -- Never leave a pane running out of sight.
        for _, id in ipairs(ids) do
            if not placed[id] then
                rex.call("session.move_block", {
                    session_id = ctx.session_id,
                    block_id = id,
                    anchor_block_id = ctx.block_id,
                })
            end
        end
        error(err, 0)
    end
    I.write_state(st.entries)
    I.balance(ctx, st)
    return layout, #ids
end
