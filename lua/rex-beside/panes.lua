-- rex-beside: Opening, listing and closing side panes, with their commands wrapped in
-- run.sh to report their state to Rex.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local call, terminal = core.call, core.terminal

-- argv wrapped in run.sh, which reports its state to Rex.
function I.wrap_command(label, argv)
    local wrapped = { "/bin/sh", I.run_script, label }
    for _, arg in ipairs(argv) do
        wrapped[#wrapped + 1] = arg
    end
    return wrapped
end

-- The panes a new pane labelled label replaces: only ones rex-beside
-- opened, never one the user labelled, the pane the caller runs in, or an
-- editor (it may hold unsaved changes). Raises when there is such a pane.
function I.replace_ids(st, label)
    local replace = {}
    for _, block in pairs(st.blocks) do
        if block.window_id == st.window and block.label == label then
            if not st.tab[block.block_id] then
                error(
                    ("a pane labelled %q that rex-beside can't replace is already in this tab"):format(
                        label
                    )
                        .. " (one it didn't open, or the one you're running in); use another label",
                    0
                )
            end
            if st.tab[block.block_id].editor then
                error(
                    ("the %s pane is an editor, which rex-beside never replaces; use another label"):format(
                        label
                    ),
                    0
                )
            end
            replace[#replace + 1] = block.block_id
        end
    end
    return replace
end

-- Opens argv in a new pane beside the caller and returns its block ID.
-- opts: label, argv (list), place? (right or below), keep? (boolean),
-- wrap? (report status), cwd?, focus? (move focus to it), detail?, fields?
-- (merged into its state entry). Returns the block ID and, when the pane
-- went elsewhere for lack of room, a note saying so.
function I.open_beside(ctx, opts)
    local config = M.config or {}
    local st = I.tab_state(ctx)
    I.check_label_free(st, opts.label)

    local replace = I.replace_ids(st, opts.label)

    -- Which stack: the one asked for, else the replaced pane's, else the
    -- one the tab used last, else the one that suits the caller's size.
    local replaced = replace[1] and st.tab[replace[1]]
    local replaced_place = replaced and I.valid_place(replaced.place or "right")
    local _, rects, zoomed = I.window_layout(ctx)
    local caller = rects[ctx.block_id]
    -- The window in cells: the caller's cells over its share of the window,
    -- or its own cells while it is zoomed to fill the window. From that,
    -- the caller's cells in the layout, which decide its shape.
    local cols, rows, cw, ch = I.caller_size(ctx)
    local win
    if cols and caller then
        win = zoomed and { cols, rows } or { cols / caller[3], rows / caller[4] }
        cols, rows = caller[3] * win[1], caller[4] * win[2]
    end
    local wanted = opts.place
        or replaced_place
        or I.tab_place(st)
        or I.side_place(cols, rows, cw, ch)
    if not I.valid_place(wanted) then error("place must be right or below", 0) end
    local pct = config.ratio or 45
    local in_place = replaced_place == wanted
    -- A new pane goes in the other place when there is no room for a
    -- readable one where it was wanted.
    local place, note = wanted, nil
    if not in_place and win then
        place = I.roomy_place(wanted, function(p)
            local members = {}
            for _, id in ipairs(I.stack_members(st, rects, p)) do
                members[#members + 1] = rects[id]
            end
            return I.new_pane_size(p, win, caller, members, pct)
        end)
        if place ~= wanted then
            local where = { right = "on the right", below = "below" }
            note = ("not enough room %s; opened %s %s"):format(
                where[wanted],
                opts.label,
                where[place]
            )
        end
    end
    -- Where in it: in place of the replaced pane, after the stack's last
    -- pane, or (to start the stack) beside the caller.
    local members = I.stack_members(st, rects, place)
    local anchor, split = ctx.block_id, nil
    if in_place then anchor = replace[1] end
    if anchor == ctx.block_id and members[1] then anchor = members[#members] end
    if anchor ~= ctx.block_id then
        split = { direction = I.stack_direction(place), side = "after", ratio = 0.5 }
    else
        split = I.split_params(place, pct)
    end

    local argv = opts.argv
    if opts.wrap then argv = I.wrap_command(opts.label, opts.argv) end
    local options = { command = argv, cwd = opts.cwd or I.caller_cwd(ctx) }
    if opts.keep then options.exit = { on_completion = false } end
    local created = call("session.new_split", {
        session_id = ctx.session_id,
        anchor_id = anchor,
        direction = split.direction,
        side = split.side,
        ratio = split.ratio,
        focus = opts.focus == true,
        layout = rex.layout.block({
            flavor = terminal .. ".shell",
            label = opts.label,
            options = options,
        }),
    })
    local block_id = created.block_ids and created.block_ids[1]
    if not block_id then error("Rex created no pane", 0) end
    I.close_blocks(ctx, st, replace)

    local entry = {
        session_id = ctx.session_id,
        block_id = block_id,
        place = place,
        window_id = st.window,
        detail = opts.detail,
    }
    for k, v in pairs(opts.fields or {}) do
        entry[k] = v
    end
    st.entries[#st.entries + 1] = entry
    st.tab[block_id] = entry
    I.write_state(st.entries)
    I.balance(ctx, st)
    return block_id, note
end

-- One pane's state: from the status its wrapper reported, else from its
-- process (running, or the exit status of a pane kept open). Returns the
-- state and a detail line.
function I.pane_state(ctx, block_id, entry)
    if entry and entry.editor then return "editing", I.editor_detail(entry) end
    local args = { session_id = ctx.session_id, block_id = block_id, args = {} }
    local status = rex.call(terminal .. ".program_status", args)
    for _, record in ipairs(status and status.records or {}) do
        if record.id == nil and record.state then return record.state, record.msg or "" end
    end
    local process = rex.call(terminal .. ".process", args)
    if process and process.child then return "running", entry and entry.detail or "" end
    if process and process.last_exit ~= nil then
        local code = type(process.last_exit) == "table" and process.last_exit.code
            or process.last_exit
        return "exited", "exit " .. tostring(code)
    end
    return "unknown", ""
end

-- The side panes in the caller's tab, labelled label when it is given, in
-- reading order, as { label, state, detail, id } tables.
function I.pane_list(ctx, label)
    local st = I.tab_state(ctx)
    local _, rects = I.window_layout(ctx)
    local ids = {}
    for id in pairs(st.tab) do
        if label == nil or st.blocks[id].label == label then ids[#ids + 1] = id end
    end
    table.sort(ids, function(a, b)
        local ra, rb = rects[a] or { 0, 0 }, rects[b] or { 0, 0 }
        if ra[2] ~= rb[2] then return ra[2] < rb[2] end
        return ra[1] < rb[1]
    end)
    local panes = {}
    for _, id in ipairs(ids) do
        local state, detail = I.pane_state(ctx, id, st.tab[id])
        panes[#panes + 1] =
            { label = st.blocks[id].label or "", state = state, detail = detail, id = id }
    end
    -- Jobs whose pane is closed.
    for _, entry in ipairs(st.jobs) do
        if label == nil or entry.label == label then
            local state, detail = I.job_pane_state(entry)
            panes[#panes + 1] =
                { label = entry.label or "", state = state, detail = detail, id = "-" }
        end
    end
    return panes
end

-- The same as lines of "label TAB state TAB detail TAB block ID".
function I.status(ctx, label)
    local lines = {}
    for _, p in ipairs(I.pane_list(ctx, label)) do
        lines[#lines + 1] = table.concat({ p.label, p.state, p.detail, p.id }, "\t")
    end
    return table.concat(lines, "\n")
end

-- Closes the panes rex-beside opened in the caller's window, only those
-- labelled label when it is given (editors only then, and never a Neovim
-- with unsaved changes or another editor, which it can't check), and evens
-- out what is left. Returns the
-- count.
function I.close_side_panes(ctx, label)
    local st = I.tab_state(ctx)
    if label then I.check_label_free(st, label) end
    local ids = {}
    for id, entry in pairs(st.tab) do
        if
            label == nil and not entry.editor and not I.job_running(entry)
            or label ~= nil and st.blocks[id].label == label
        then
            if label and entry.editor == "plain" then
                error(
                    "the editor pane runs an editor rex-beside can't check for unsaved changes;"
                        .. " save and quit in it, or close its pane yourself",
                    0
                )
            end
            if label and entry.editor == "nvim" then
                local modified = I.nvim_modified(entry.socket, entry.nvim)
                if not modified then
                    error(
                        "the editor isn't answering, so rex-beside can't check it for unsaved changes;"
                            .. " save and quit in it, or close its pane yourself",
                        0
                    )
                end
                if modified[1] then
                    error(
                        "the editor has unsaved changes in: "
                            .. table.concat(modified, ", ")
                            .. "; save or close them first",
                        0
                    )
                end
            end
            ids[#ids + 1] = id
        end
    end
    local closed = I.close_blocks(ctx, st, ids)
    I.write_state(st.entries)
    if closed > 0 then I.balance(ctx, st) end
    return closed
end
