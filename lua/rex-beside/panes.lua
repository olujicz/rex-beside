-- rex-beside: Opening, listing and closing side panes, with their commands wrapped in
-- run.sh to report their state to Rex.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local call, terminal, shell_flavor, places, truthy =
    core.call, core.terminal, core.shell_flavor, core.places, core.truthy

-- Where a command's output is saved when it fails, so it can be read after
-- its pane has closed.
function I.runs_dir() return (I.state_path():gsub("/[^/]+$", "")) .. "/runs" end

-- argv wrapped in run.sh, which reports its state to Rex, or argv itself
-- when status reporting is off.
function I.wrap_command(label, argv)
    if (M.config or {}).status == false then return argv end
    local wrapped = { "/bin/sh", I.run_script, label, I.runs_dir() }
    for _, arg in ipairs(argv) do
        wrapped[#wrapped + 1] = arg
    end
    return wrapped
end

-- Opens argv in a new pane beside the caller and returns its block ID.
-- opts: label, argv (list), ratio?, place?, layout?, keep? (boolean),
-- wrap? (report status), cwd?, focus? (move focus to it), fields? (merged
-- into its state entry)
function I.open_beside(ctx, opts)
    local config = M.config or {}
    if opts.place and not places[opts.place] then
        error("place must be right, below, left or above", 0)
    end
    local st = I.tab_state(ctx)

    -- Replace only panes rex-beside opened; never one the user labelled, nor
    -- the pane the caller runs in.
    local replace = {}
    for _, block in pairs(st.blocks) do
        if block.window_id == st.window and block.label == opts.label then
            if not st.tab[block.block_id] then
                error(
                    ("a pane labelled %q that rex-beside can't replace is already in this tab"):format(
                        opts.label
                    )
                        .. " (one it didn't open, or the one you're running in); use another label",
                    0
                )
            end
            -- An editor may hold unsaved changes: never replace it.
            if st.tab[block.block_id].editor then
                error(
                    ("the %s pane is an editor, which rex-beside never replaces; use another label"):format(
                        opts.label
                    ),
                    0
                )
            end
            replace[#replace + 1] = block.block_id
        end
    end

    local layout = I.choose_layout(ctx, st, opts)
    local group, place, span
    if layout ~= "split" then
        group, place, span = I.group_for(layout, opts.label, opts.place)
    end

    -- Where the new pane goes: in place of the one it replaces, after the
    -- last pane of its group, or (for a group's first pane) beside the
    -- caller with -p and -r.
    local anchor, split = ctx.block_id, nil
    local tree, rects = I.window_layout(ctx)
    local members = group and I.group_members(st, group, rects) or {}
    if group and (replace[1] or members[1]) then
        anchor = replace[1] or members[#members]
        split = { direction = I.stack_direction(place), side = "after", ratio = 0.5 }
    else
        -- A spanning group's first pane splits the region that holds the
        -- caller and the other side panes, not just the caller.
        if span and tree then
            local ids = { ctx.block_id }
            for id in pairs(st.tab) do
                if rects[id] then ids[#ids + 1] = id end
            end
            if #ids > 1 then anchor = I.enclosing_split(tree, ids) or anchor end
        end
        split = I.split_params(
            place or opts.place or config.place or "right",
            opts.ratio or config.ratio or 45
        )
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
        layout = rex.layout.block({ flavor = shell_flavor, label = opts.label, options = options }),
    })
    local block_id = created.block_ids and created.block_ids[1]
    if not block_id then error("Rex created no pane", 0) end
    I.close_blocks(ctx, st, replace)

    local entry = {
        session_id = ctx.session_id,
        block_id = block_id,
        layout = layout,
        group = group,
        place = place,
        detail = opts.detail,
    }
    for k, v in pairs(opts.fields or {}) do
        entry[k] = v
    end
    st.entries[#st.entries + 1] = entry
    st.tab[block_id] = entry
    I.write_state(st.entries)
    if group then I.balance(ctx, st) end
    return block_id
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

-- ---- In the command palette ---------------------------------------------
--
-- Run from the palette or a key, the actions ask for what the command line
-- would have passed, with rex.ui.input and rex.ui.pick.

-- Closes the panes rex-beside opened in the caller's window, only those
-- labelled label when it is given (editors only then, and a Neovim with
-- unsaved changes not at all), and evens out what is left. Returns the
-- count.
function I.close_side_panes(ctx, label)
    local st = I.tab_state(ctx)
    local ids = {}
    for id, entry in pairs(st.tab) do
        if label == nil and not entry.editor or label ~= nil and st.blocks[id].label == label then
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
