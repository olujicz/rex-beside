-- rex-beside: where side panes go. A tab has up to two stacks: a column on
-- the right and a row below the caller. Panes in a stack share it evenly
-- and the caller keeps its size. Without a place, a pane joins the stack
-- the tab used last, or (for the tab's first) the one that suits the
-- caller's size.
local core = require("rex-beside.core")
local Layout = core.module("layout")

-- Where a tab's first side pane goes, for a caller of cols x rows cells of
-- cw x ch pixels: by the caller's shape on screen, not its cell count, so
-- the same rule holds on any display, scale and font. A pane at least half
-- again as wide as it is tall gets a column on the right, any other a row
-- below. Without the cell size, a cell is taken as twice as tall as wide.
-- (roomy_place then checks that the pane has room in characters.)
function Layout.side_place(cols, rows, cw, ch)
    if not (cols and rows) then return "right" end
    if not (cw and ch and cw > 0 and ch > 0) then
        cw, ch = 1, 2
    end
    if cols * cw >= 1.5 * rows * ch then return "right" end
    return "below"
end

-- How the stack grows: a column on the right grows downwards (a vertical
-- split), a row below grows to the right.
function Layout.stack_direction(place) return place == "below" and "horizontal" or "vertical" end

-- Block ID -> rect ({ x, y, w, h } as fractions of the window) for every
-- leaf under a layout node.
function Layout.leaf_rects(node, out)
    out = out or {}
    if node.block_id then
        out[node.block_id] = node.rect
    elseif node.split then
        Layout.leaf_rects(node.split.before, out)
        Layout.leaf_rects(node.split.after, out)
    end
    return out
end

-- The resizes that give ordered (block IDs along the stack) equal shares:
-- for each neighbouring pair, the innermost split of direction with one on
-- each side gets the share of the stack's panes on its before side.
function Layout.balance_steps(tree, ordered, direction)
    local member = {}
    for _, id in ipairs(ordered) do
        member[id] = true
    end
    local function count(node)
        local n = 0
        for id in pairs(Layout.leaf_rects(node)) do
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
            local before, after = Layout.leaf_rects(split.before), Layout.leaf_rects(split.after)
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

-- The caller's layout tree, its leaf rects, and whether the caller is
-- zoomed to fill the window.
function Layout.window_layout(ctx)
    local view = core.call("session.view", { session_id = ctx.session_id })
    for _, w in ipairs(view.windows or {}) do
        for _, layer in ipairs(w.layers or {}) do
            if layer.layout then
                local rects = Layout.leaf_rects(layer.layout)
                if rects[ctx.block_id] then
                    local zoomed = w.zoomed_block_id == ctx.block_id
                        or w.tiled_zoomed_block_id == ctx.block_id
                    return layer.layout, rects, zoomed
                end
            end
        end
    end
    return nil, {}, false
end

-- The floating layers of the caller's window: block ID -> layer ID, as
-- Rex shows them now (the state file may lag after a failed save).
function Layout.float_layers(ctx)
    local view = core.call("session.view", { session_id = ctx.session_id })
    for _, w in ipairs(view.windows or {}) do
        local mine, floats = false, {}
        for _, layer in ipairs(w.layers or {}) do
            if layer.layout and Layout.leaf_rects(layer.layout)[ctx.block_id] then mine = true end
            if layer.kind == "floating" then
                for _, b in ipairs(layer.blocks or {}) do
                    floats[b.block_id] = layer.layer_id
                end
            end
        end
        if mine then return floats end
    end
    return {}
end

-- place when it is one rex-beside uses now, else nil (older versions saved
-- others, such as left). hidden (a minimized float) is no stack, so it is
-- nil here too: tab_place and plan_split skip hidden panes.
function Layout.valid_place(place)
    if place == "right" or place == "below" then return place end
end

-- The smallest pane worth reading, in cells.
Layout.min_cols, Layout.min_rows = 30, 6

-- The columns and rows a new pane at place would get, in a window of
-- win = { cols, rows }: a share pct of the caller when it starts the stack
-- (members, the stack's rects, is empty), else an equal share of the stack.
-- A right stack starts by halving shell, the cowork shell's rect, if given.
function Layout.new_pane_size(place, win, caller, members, pct, shell)
    if #members == 0 and place == "right" and shell then
        return shell[3] * win[1] / 2, shell[4] * win[2]
    end
    if #members == 0 then
        local cols, rows = caller[3] * win[1], caller[4] * win[2]
        if place == "right" then return cols * pct / 100, rows end
        return cols, rows * pct / 100
    end
    local total = 0
    for _, r in ipairs(members) do
        total = total + (place == "right" and r[4] or r[3])
    end
    local n = #members + 1
    if place == "right" then return members[1][3] * win[1], total * win[2] / n end
    return total * win[1] / n, members[1][4] * win[2]
end

-- wanted, unless a pane there would be too small to read and one in the
-- other place would not. size(place) gives the cells a pane would get.
function Layout.roomy_place(wanted, size)
    local function fits(place)
        local cols, rows = size(place)
        return cols >= Layout.min_cols and rows >= Layout.min_rows
    end
    local other = wanted == "right" and "below" or "right"
    if not fits(wanted) and fits(other) then return other end
    return wanted
end

-- The place of the tab's most recently opened side pane, or nil when it
-- has none. The cowork shell and progress bars are no stack, so they
-- don't count.
function Layout.tab_place(st)
    local place
    for _, e in ipairs(st.entries) do
        if st.tab[e.block_id] and not e.cowork and not e.bar and Layout.valid_place(e.place) then
            place = e.place
        end
    end
    return place
end

-- The tab's cowork shell when it is on screen right of the caller, its
-- block ID and rect, else nil. A right stack starts after it.
function Layout.cowork_beside(st, rects, caller_id)
    local caller = rects[caller_id]
    if not caller then return nil end
    for id, e in pairs(st.tab) do
        local r = e.cowork and rects[id]
        if r and math.abs(r[1] - (caller[1] + caller[3])) < 0.01 then return id, r end
    end
end

-- The tab's side panes on screen in the stack at place, ordered along it.
-- The cowork shell sits on the right too and a progress bar below, but
-- neither is ever part of a stack.
function Layout.stack_members(st, rects, place)
    local ids = {}
    for id, e in pairs(st.tab) do
        if rects[id] and not e.cowork and not e.bar and (e.place or "right") == place then
            ids[#ids + 1] = id
        end
    end
    local axis = place == "below" and 1 or 2
    table.sort(ids, function(a, b) return rects[a][axis] < rects[b][axis] end)
    return ids
end

-- The split for a progress bar of bar_rows rows right below a caller of
-- rows rows: the caller keeps the rest. Without the size, or when the
-- caller is too short for that, the bar takes a fifth.
function Layout.bar_split(rows, bar_rows)
    local ratio = 0.8
    -- Half a row more, as Rex rounds the split down.
    if rows and rows >= bar_rows + Layout.min_rows then ratio = 1 - (bar_rows + 0.5) / rows end
    return { direction = "vertical", side = "after", ratio = ratio }
end

-- The split for a fixed column of bar_cols columns right beside a caller
-- of cols columns: the caller keeps the rest. Without the size, or when
-- the caller is too narrow for that, the column takes a fifth.
function Layout.column_split(cols, bar_cols)
    local ratio = 0.8
    if cols and cols >= bar_cols + Layout.min_cols then ratio = 1 - (bar_cols + 0.5) / cols end
    return { direction = "horizontal", side = "after", ratio = ratio }
end

-- Evens out each of the tab's stacks.
-- Evening out is only for looks: it runs after panes were opened or closed
-- and recorded, so a failure there is logged, never raised to the caller,
-- who would be told an action failed that took place.
function Layout.balance(ctx, st)
    local ok, err = pcall(Layout.balance_now, ctx, st)
    if not ok then rex.log("warn", "beside: couldn't even out the panes: " .. tostring(err)) end
end

function Layout.balance_now(ctx, st)
    local tree, rects = Layout.window_layout(ctx)
    if not tree then return end
    for _, place in ipairs({ "right", "below" }) do
        local direction = Layout.stack_direction(place)
        local members = Layout.stack_members(st, rects, place)
        -- A resize Rex refuses is logged; the others still run.
        for _, step in ipairs(Layout.balance_steps(tree, members, direction)) do
            local ok, err = pcall(core.call, "session.resize_pane", {
                session_id = ctx.session_id,
                direction = direction,
                before_block_id = step.before,
                after_block_id = step.after,
                ratio = step.ratio,
            })
            if not ok then
                rex.log("warn", "beside: couldn't even out the panes: " .. tostring(err))
            end
        end
    end
end

return Layout
