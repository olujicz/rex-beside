-- rex-beside: Opening, listing and closing side panes, with their commands wrapped in
-- run.sh to report their state to Rex.
local core = require("rex-beside.core")
local M = core.M
local Panes = core.module("panes")
local Config = core.module("config")
local Cowork = core.module("cowork")
local Editor = core.module("editor")
local Layout = core.module("layout")
local State = core.module("state")
local call, terminal = core.call, core.terminal

-- argv wrapped in run.sh, which reports its state to Rex, with message
-- as what it shows while it runs, when given. With path (the caller's
-- PATH), run.sh and the command find programs where the caller does.
function Panes.wrap_command(label, argv, message, path)
    local wrapped = {}
    if path and path ~= "" then wrapped = { "/usr/bin/env", "PATH=" .. path } end
    for _, arg in ipairs({ "/bin/sh", core.run_script, label, message or "" }) do
        wrapped[#wrapped + 1] = arg
    end
    for _, arg in ipairs(argv) do
        wrapped[#wrapped + 1] = arg
    end
    return wrapped
end

-- argv run again and again by watch.sh, and what its pane reports while it
-- runs. opts: every and timeout (whole seconds, at least 1; default 5 and
-- 1800), until_check, fail_check and progress_check (sh commands, or
-- empty), bar (truthy for the compact view).
function Panes.watch_argv(label, argv, opts)
    local function seconds(name, default)
        local v = opts[name]
        if v == nil or v == "" then return default end
        if not tostring(v):match("^%d+$") or tonumber(v) < 1 then
            error(name .. " must be a whole number of seconds, at least 1", 0)
        end
        return tonumber(v)
    end
    local every, timeout = seconds("every", 5), seconds("timeout", 1800)
    local watched = {
        "/bin/sh",
        core.watch_script,
        label,
        tostring(every),
        tostring(timeout),
        opts.until_check or "",
        opts.fail_check or "",
        opts.progress_check or "",
        core.truthy(opts.bar) and "1" or "",
        "--",
    }
    for _, arg in ipairs(argv) do
        watched[#watched + 1] = arg
    end
    return watched, "Watching " .. table.concat(argv, " ")
end

-- A progress bar's height: the bar, the times, and the output's last
-- line or the closing line. Rex may make it a row or so taller; watch.sh
-- fills what it gets.
Panes.bar_rows = 4

-- True while a command pane rex-beside opened still runs its command:
-- run.sh reports working. Viewers, editors and reviews aren't commands.
function Panes.command_running(ctx, block_id, entry)
    if not entry or entry.editor or entry.review then return false end
    return core.program_state(ctx.session_id, block_id) == "working"
end

-- Raises when the pane labelled label still runs its command and force
-- isn't given: replacing or closing it would stop the command halfway.
function Panes.check_not_running(ctx, st, block_id, label, force)
    if force or not Panes.command_running(ctx, block_id, st.tab[block_id]) then return end
    error(
        ("the %s pane's command is still running; wait for it with beside wait %s,"):format(
            label,
            label
        ) .. " or pass --force to stop it",
        0
    )
end

-- The panes a new pane labelled label replaces: only ones rex-beside
-- opened, never one the user labelled, the pane the caller runs in, or an
-- editor (it may hold unsaved changes), or a review unless review (only a
-- new review replaces one: its comments are unsent). Raises when there is
-- such a pane.
function Panes.replace_ids(st, label, review)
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
            if st.tab[block.block_id].review and not review then
                error(
                    ("the %s pane is a review, which only a new review replaces; use another label"):format(
                        label
                    ),
                    0
                )
            end
            if st.tab[block.block_id].agent then
                error(
                    ("the %s pane holds an agent conversation, which rex-beside never replaces;"):format(
                        label
                    ) .. " close it first",
                    0
                )
            end
            if st.tab[block.block_id].cowork then
                error(
                    ("the %s pane is the shared shell, which rex-beside never replaces; use another label"):format(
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

-- Run under the state file's lock when a new pane (block_id, labelled
-- label in window) is saved: another call may have opened a pane with the
-- same label after this one looked (two beside run LABEL at once). The
-- new pane replaces it, as it would have had it come second, with the same
-- checks; when one fails, this raises and nothing is saved. Returns the
-- set of block IDs it closed, for save_state to leave out.
function Panes.settle_label(ctx, window, label, block_id, force, review, entries, blocks)
    local other = { blocks = {}, tab = {}, window = window, entries = {}, removed = {} }
    for _, e in ipairs(entries) do
        local block = blocks[e.block_id]
        if
            e.session_id == ctx.session_id
            and e.block_id ~= block_id
            and e.block_id ~= ctx.block_id
            and block
            and block.window_id == window
            and block.label == label
        then
            other.blocks[e.block_id], other.tab[e.block_id] = block, e
            other.entries[#other.entries + 1] = e
        end
    end
    local ids = Panes.replace_ids(other, label, review)
    for _, id in ipairs(ids) do
        Panes.check_not_running(ctx, other, id, label, force)
    end
    local _, still_open = State.close_blocks(ctx, other, ids)
    if #still_open > 0 then
        error(("Rex couldn't close the other %s pane opened meanwhile"):format(label), 0)
    end
    return other.removed
end

-- Opens argv in a new pane beside the caller and returns its block ID.
-- opts: label, argv (list), place? (right or below), keep? (boolean),
-- wrap? (report status), message? (what it reports while it runs), path?
-- (the caller's PATH, with wrap), force? (replace a pane whose command
-- still runs), cwd?, focus? (move focus to it), detail?, fields?
-- (merged into its state entry), ratio? (percent of the caller a new
-- stack takes, instead of setup's ratio), bar_rows? (a progress bar: a
-- pane this many rows high right below the caller, outside the stacks).
-- Returns the block ID and, when the pane
-- went elsewhere for lack of room, a note saying so.
function Panes.open_beside(ctx, opts)
    local config = M.config or {}
    local st = State.tab_state(ctx)
    local review = opts.fields ~= nil and opts.fields.review ~= nil
    local replace = Panes.replace_ids(st, opts.label, review)
    for _, id in ipairs(replace) do
        Panes.check_not_running(ctx, st, id, opts.label, opts.force)
    end

    -- Which stack: the one asked for, else the replaced pane's, else the
    -- one the tab used last, else the one that suits the caller's size.
    -- A replaced progress bar is no stack: the new pane picks its own.
    local replaced = replace[1] and st.tab[replace[1]]
    local replaced_place = replaced
        and not replaced.bar
        and Layout.valid_place(replaced.place or "right")
    local _, rects, zoomed = Layout.window_layout(ctx)
    local caller = rects[ctx.block_id]
    -- The window in cells: the caller's cells over its share of the window,
    -- or its own cells while it is zoomed to fill the window. From that,
    -- the caller's cells in the layout, which decide its shape.
    local cols, rows, cw, ch = core.caller_size(ctx)
    local win
    if cols and caller then
        win = zoomed and { cols, rows } or { cols / caller[3], rows / caller[4] }
        cols, rows = caller[3] * win[1], caller[4] * win[2]
    end
    local wanted = opts.bar_rows and "below"
        or opts.place
        or replaced_place
        or Layout.tab_place(st)
        or Layout.side_place(cols, rows, cw, ch)
    if not Layout.valid_place(wanted) then error("place must be right or below", 0) end
    local pct = opts.ratio or config.ratio or Config.default_ratio
    local in_place = replaced_place == wanted and not opts.bar_rows
    local shell, shell_rect = Layout.cowork_beside(st, rects, ctx.block_id)
    -- A new pane goes in the other place when there is no room for a
    -- readable one where it was wanted.
    local place, note = wanted, nil
    if not in_place and win and not opts.bar_rows then
        place = Layout.roomy_place(wanted, function(p)
            local members = {}
            for _, id in ipairs(Layout.stack_members(st, rects, p)) do
                members[#members + 1] = rects[id]
            end
            return Layout.new_pane_size(p, win, caller, members, pct, shell_rect)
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
    -- pane, or (to start the stack) beside the caller, or on the right
    -- after the cowork shell, so the shell stays next to the caller.
    -- A progress bar always goes right below the caller, at its own height.
    local members = Layout.stack_members(st, rects, place)
    local anchor, split = ctx.block_id, nil
    if in_place then anchor = replace[1] end
    if anchor == ctx.block_id and members[1] and not opts.bar_rows then
        anchor = members[#members]
    end
    if opts.bar_rows then
        split = Layout.bar_split(rows, opts.bar_rows)
    elseif anchor == ctx.block_id and place == "right" and shell then
        anchor = shell
        split = { direction = "horizontal", side = "after", ratio = 0.5 }
    elseif anchor ~= ctx.block_id then
        split = { direction = Layout.stack_direction(place), side = "after", ratio = 0.5 }
    else
        split = core.split_params(place, pct)
    end

    local argv = opts.argv
    if opts.wrap then argv = Panes.wrap_command(opts.label, opts.argv, opts.message, opts.path) end
    local options = { command = argv, cwd = opts.cwd or core.caller_cwd(ctx) }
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
    -- The new pane isn't recorded yet: if anything below fails before it
    -- is, it is closed again, so it never stays open unrecorded.
    local listed, closed_or_err, still_open = pcall(State.close_blocks, ctx, st, replace)
    if not listed then
        rex.call("block.close", { session_id = ctx.session_id, block_id = block_id })
        error(closed_or_err, 0)
    end
    if #still_open > 0 then
        -- Two panes with one label would be ambiguous; keep the old one.
        rex.call("block.close", { session_id = ctx.session_id, block_id = block_id })
        pcall(State.save_state, ctx, st)
        error(
            ("Rex couldn't close the %s pane to replace it; it is still open"):format(opts.label),
            0
        )
    end

    local entry = {
        session_id = ctx.session_id,
        block_id = block_id,
        place = place,
        window_id = st.window,
        detail = opts.detail,
        bar = opts.bar_rows and true or nil,
    }
    for k, v in pairs(opts.fields or {}) do
        entry[k] = v
    end
    st.entries[#st.entries + 1] = entry
    st.tab[block_id] = entry
    -- A pane missing from the state file is one rex-beside would never
    -- touch again, so it doesn't stay open when it can't be recorded.
    local saved, err = pcall(
        State.save_state,
        ctx,
        st,
        { entry },
        function(entries, blocks)
            return Panes.settle_label(
                ctx,
                st.window,
                opts.label,
                block_id,
                opts.force,
                review,
                entries,
                blocks
            )
        end
    )
    if not saved then
        rex.call("block.close", { session_id = ctx.session_id, block_id = block_id })
        error(err, 0)
    end
    Layout.balance(ctx, st)
    return block_id, note
end

-- One pane's state: from the status its wrapper reported, else from its
-- process (running, or the exit status of a pane kept open). Returns the
-- state and a detail line.
function Panes.pane_state(ctx, block_id, entry)
    if entry and entry.editor then return "editing", Editor.editor_detail(entry) end
    if entry and entry.cowork then return Cowork.cowork_state(ctx, block_id) end
    local state, msg = core.program_state(ctx.session_id, block_id)
    if state then return state, msg end
    local process = core.terminal_call("process", ctx.session_id, block_id)
    if process and process.child then return "running", entry and entry.detail or "" end
    -- Rex reports last_exit as { exit_code, error }; a process killed by a
    -- signal has only error.
    local exit = process and process.last_exit
    if type(exit) == "table" then
        if exit.exit_code ~= nil then return "exited", "exit " .. tostring(exit.exit_code) end
        return "exited", tostring(exit.error or "")
    end
    if exit ~= nil then return "exited", "exit " .. tostring(exit) end
    return "unknown", ""
end

-- The side panes in the caller's tab, labelled label when it is given, in
-- reading order, as { label, state, detail, id } tables.
function Panes.pane_list(ctx, label)
    local st = State.tab_state(ctx)
    local _, rects = Layout.window_layout(ctx)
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
        local state, detail = Panes.pane_state(ctx, id, st.tab[id])
        panes[#panes + 1] =
            { label = st.blocks[id].label or "", state = state, detail = detail, id = id }
    end
    return panes
end

-- The same as lines of "label TAB state TAB detail TAB block ID".
function Panes.status(ctx, label)
    local lines = {}
    for _, p in ipairs(Panes.pane_list(ctx, label)) do
        -- A tab or newline in a detail (a file name, a program's status)
        -- would move the fields bin/beside cuts out of each line.
        local cells = {}
        for i, v in ipairs({ p.label, p.state, p.detail, p.id }) do
            cells[i] = core.printable(tostring(v or ""))
        end
        lines[#lines + 1] = table.concat(cells, "\t")
    end
    return table.concat(lines, "\n")
end

-- Closes the panes rex-beside opened in the caller's window, only those
-- labelled label when it is given (editors, the shared shell and agent
-- conversations only then, and never a Neovim with unsaved changes or
-- another editor, which it can't check), and evens
-- out what is left. Without a label, a pane whose command still runs is
-- left open unless force; naming the label closes it. Returns the count.
function Panes.close_side_panes(ctx, label, force)
    local st = State.tab_state(ctx)
    local ids = {}
    for id, entry in pairs(st.tab) do
        local wanted
        if label then
            wanted = st.blocks[id].label == label
            if wanted and entry.editor then Editor.check_editor_closable(entry) end
        else
            wanted = not entry.editor
                and not entry.cowork
                and not entry.agent
                and (force or not Panes.command_running(ctx, id, entry))
        end
        if wanted then ids[#ids + 1] = id end
    end
    local closed = State.close_blocks(ctx, st, ids)
    State.save_state(ctx, st)
    if closed > 0 then Layout.balance(ctx, st) end
    return closed
end

return Panes
