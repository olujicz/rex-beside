-- rex-beside: where side panes go. A tab has up to two stacks: a column on
-- the right and a row below the caller. Panes in a stack share it evenly
-- and the caller keeps its size. Without a place, a pane joins the stack
-- the tab used last, or (for the tab's first) the one that suits the
-- caller's size.
local core = require("rex-beside.core")
local I = core.I
local call = core.call

-- Where a tab's first side pane goes, for a caller of cols x rows cells of
-- cw x ch pixels: by the caller's shape on screen, not its cell count, so
-- the same rule holds on any display, scale and font. A pane at least half
-- again as wide as it is tall gets a column on the right, any other a row
-- below. Without the cell size, a cell is taken as twice as tall as wide.
-- (roomy_place then checks that the pane has room in characters.)
function I.side_place(cols, rows, cw, ch)
    if not (cols and rows) then return "right" end
    if not (cw and ch and cw > 0 and ch > 0) then
        cw, ch = 1, 2
    end
    if cols * cw >= 1.5 * rows * ch then return "right" end
    return "below"
end

-- How the stack grows: a column on the right grows downwards (a vertical
-- split), a row below grows to the right.
function I.stack_direction(place) return place == "below" and "horizontal" or "vertical" end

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

-- The resizes that give ordered (block IDs along the stack) equal shares:
-- for each neighbouring pair, the innermost split of direction with one on
-- each side gets the share of the stack's panes on its before side.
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

-- The caller's layout tree, its leaf rects, and whether the caller is
-- zoomed to fill the window.
function I.window_layout(ctx)
    local view = call("session.view", { session_id = ctx.session_id })
    for _, w in ipairs(view.windows or {}) do
        for _, layer in ipairs(w.layers or {}) do
            if layer.layout then
                local rects = I.leaf_rects(layer.layout)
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

-- place when it is one rex-beside uses now, else nil (older versions saved
-- others, such as left).
function I.valid_place(place)
    if place == "right" or place == "below" then return place end
end

-- The smallest pane worth reading, in cells.
I.min_cols, I.min_rows = 30, 6

-- The columns and rows a new pane at place would get, in a window of
-- win = { cols, rows }: a share pct of the caller when it starts the stack
-- (members, the stack's rects, is empty), else an equal share of the stack.
function I.new_pane_size(place, win, caller, members, pct)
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
function I.roomy_place(wanted, size)
    local function fits(place)
        local cols, rows = size(place)
        return cols >= I.min_cols and rows >= I.min_rows
    end
    local other = wanted == "right" and "below" or "right"
    if not fits(wanted) and fits(other) then return other end
    return wanted
end

-- The place of the tab's most recently opened side pane, or nil when it
-- has none.
function I.tab_place(st)
    local place
    for _, e in ipairs(st.entries) do
        if st.tab[e.block_id] and I.valid_place(e.place) then place = e.place end
    end
    return place
end

-- The tab's side panes on screen in the stack at place, ordered along it.
function I.stack_members(st, rects, place)
    local ids = {}
    for id, e in pairs(st.tab) do
        if rects[id] and (e.place or "right") == place then ids[#ids + 1] = id end
    end
    local axis = place == "below" and 1 or 2
    table.sort(ids, function(a, b) return rects[a][axis] < rects[b][axis] end)
    return ids
end

-- Evens out each of the tab's stacks.
function I.balance(ctx, st)
    local tree, rects = I.window_layout(ctx)
    if not tree then return end
    for _, place in ipairs({ "right", "below" }) do
        local direction = I.stack_direction(place)
        local members = I.stack_members(st, rects, place)
        for _, step in ipairs(I.balance_steps(tree, members, direction)) do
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
