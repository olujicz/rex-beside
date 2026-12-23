-- rex-beside: opening, listing and closing side panes, with their commands
-- wrapped in run.sh to report their state to Rex.
local core = require("rex-beside.core")
local M = core.M
local Panes = core.module("panes")
local Config = core.module("config")
local Cowork = core.module("cowork")
local Editor = core.module("editor")
local Layout = core.module("layout")
local News = core.module("news")
local State = core.module("state")
local terminal = core.terminal

-- argv wrapped in run.sh, which reports its state to Rex, with message
-- as what it shows while it runs, when given. With path (the caller's
-- PATH), run.sh and the command find programs where the caller does. env:
-- more NAME=VALUE words for run.sh's environment, after PATH. ctx is the
-- caller's, for a pane on a remote host.
function Panes.wrap_command(label, argv, message, path, env, ctx)
    local command = core.script_argv(ctx, core.run_script)
    command[#command + 1] = label
    command[#command + 1] = message or ""
    for _, arg in ipairs(argv) do
        command[#command + 1] = arg
    end
    return core.with_env(command, path, env)
end

-- argv run again and again by watch.sh, and what its pane reports while it
-- runs. opts: every and timeout (whole seconds, at least 1; default 5 and
-- 1800), until_check, fail_check and progress_check (sh commands, or
-- empty), bar (truthy for the compact view). ctx is as for wrap_command.
function Panes.watch_argv(label, argv, opts, ctx)
    local function seconds(name, default)
        local v = opts[name]
        if v == nil or v == "" then return default end
        if not tostring(v):match("^%d+$") or tonumber(v) < 1 then
            error(name .. " must be a whole number of seconds, at least 1", 0)
        end
        return tonumber(v)
    end
    local every, timeout = seconds("every", 5), seconds("timeout", 1800)
    local watched = core.script_argv(ctx, core.watch_script)
    local words = {
        label,
        tostring(every),
        tostring(timeout),
        opts.until_check or "",
        opts.fail_check or "",
        opts.progress_check or "",
        core.truthy(opts.bar) and "1" or "",
        "--",
    }
    for _, list in ipairs({ words, argv }) do
        for _, arg in ipairs(list) do
            watched[#watched + 1] = arg
        end
    end
    return watched, "Watching " .. table.concat(argv, " ")
end

-- A progress bar's height: the bar, the times, and the output's last
-- line or the closing line. Rex may make it a row or so taller; watch.sh
-- fills what it gets.
Panes.bar_rows = 4

-- The app run.sh and watch.sh report as (see status.sh).
local own_app = "beside"

-- Whether the pane's own process still runs, or nil when Rex doesn't say
-- (a call that timed out, or a pane that is gone).
function Panes.process_runs(ctx, block_id)
    local process = core.terminal_call("process", ctx.session_id, block_id)
    if not process then return nil end
    return process.child ~= nil
end

-- The shells Rex can start again in a restored pane.
local shells = {}
for name in ("ash bash dash fish ksh mksh nu oksh pdksh sh yash zsh"):gmatch("%S+") do
    shells[name] = true
end

-- Whether the Rex server restarted since the pane was opened and left only
-- a shell at its prompt in it: Rex restores a pane with its block ID and
-- label, but not its command. A shell in which something runs again (the
-- user's command, an editor or agent Rex resumed) doesn't count.
function Panes.left_at_shell(ctx, block_id, entry)
    if not (entry and entry.instance) then return false end
    local instance = core.server_instance()
    if not instance or instance == entry.instance then return false end
    local process = core.terminal_call("process", ctx.session_id, block_id)
    local fg = process and process.foreground
    return fg ~= nil and shells[fg.name or ""] == true and Cowork.shell_idle(process)
end

-- Whether a restart ended the pane's command, so the pane may be closed or
-- replaced. Agents, which Rex may resume, and the shared shell, which works
-- on as it is, never count.
function Panes.restarted(ctx, block_id, entry)
    if entry and (entry.agent or entry.cowork) then return false end
    return Panes.left_at_shell(ctx, block_id, entry)
end

-- True while a command pane rex-beside opened still runs its command:
-- run.sh reports working, or blocked for one that asks the user. A command
-- Rex says nothing about counts as running, so it is never stopped by
-- mistake; then "unknown" comes second. Viewers, editors and reviews
-- aren't commands.
function Panes.command_running(ctx, block_id, entry)
    if not entry or entry.editor or entry.review then return false end
    local state, _, _, app = core.program_state(ctx.session_id, block_id)
    if not entry.wrapped or app == own_app then return state == "working" or state == "blocked" end
    -- run.sh hasn't reported yet (a busy machine, or it only just
    -- started), or the command replaced its report with one of its own
    -- (blocked at a question, done with a step): its command runs while
    -- run.sh does. A restart of the Rex server ended both.
    local runs = Panes.process_runs(ctx, block_id)
    if runs and Panes.restarted(ctx, block_id, entry) then return false end
    return runs ~= false, runs == nil and "unknown" or nil
end

-- True while the pane holds work that ending it would lose: a command that
-- runs, or a review still open (its comments are unsent). Such a pane isn't
-- finished.
function Panes.unfinished(ctx, block_id, entry)
    if entry and entry.review then
        return Panes.process_runs(ctx, block_id) ~= false
            and not Panes.restarted(ctx, block_id, entry)
    end
    return (Panes.command_running(ctx, block_id, entry))
end

-- Raises when the pane labelled label still runs its command and force
-- isn't given: replacing or closing it would stop the command halfway.
function Panes.check_not_running(ctx, st, block_id, label, force)
    if force then return end
    local running, unknown = Panes.command_running(ctx, block_id, st.tab[block_id])
    if not running then return end
    if unknown then
        error(
            ("Rex didn't say whether the %s pane's command still runs; try again,"):format(label)
                .. " or pass --force to stop it",
            0
        )
    end
    error(
        ("the %s pane's command is still running; wait for it with beside wait %s,"):format(
            label,
            label
        ) .. " or pass --force to stop it",
        0
    )
end

-- The kinds of pane rex-beside opened that a new pane never replaces, in
-- the order they are checked: the field its state entry has, and why.
-- A review is replaced by a new review only (its comments are unsent).
local kept = {
    {
        field = "editor",
        why = "the %s pane is an editor, which rex-beside never replaces; use another label",
    },
    {
        field = "review",
        why = "the %s pane is a review, which only a new review replaces; use another label",
        unless_review = true,
    },
    {
        field = "agent",
        why = "the %s pane holds an agent conversation, which rex-beside never replaces; close it first",
    },
    {
        field = "cowork",
        why = "the %s pane is the shared shell, which rex-beside never replaces; use another label",
    },
}

-- The panes a new pane labelled label replaces: only ones rex-beside
-- opened, never one the user labelled, the pane the caller runs in, or one
-- of the kinds above (an editor may hold unsaved changes), unless a restart
-- of the Rex server ended what it held. Raises when there is such a pane.
function Panes.replace_ids(ctx, st, label, review)
    local replace = {}
    for _, block in pairs(st.blocks) do
        if block.window_id == st.window and block.label == label then
            local entry = st.tab[block.block_id]
            if not entry then
                error(
                    ("a pane labelled %q that rex-beside can't replace is already in this tab"):format(
                        label
                    )
                        .. " (one it didn't open, or the one you're running in); use another label",
                    0
                )
            end
            for _, kind in ipairs(kept) do
                if
                    entry[kind.field]
                    and not (kind.unless_review and review)
                    and not Panes.restarted(ctx, block.block_id, entry)
                then
                    error(kind.why:format(label), 0)
                end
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
    local ids = Panes.replace_ids(ctx, other, label, review)
    for _, id in ipairs(ids) do
        Panes.check_not_running(ctx, other, id, label, force)
    end
    local _, still_open = State.close_blocks(ctx, other, ids)
    if #still_open > 0 then
        error(("Rex couldn't close the other %s pane opened meanwhile"):format(label), 0)
    end
    return other.removed
end

-- The caller's size in cells in the tab's layout and its cells' size, with
-- win, the tab's own size, when Rex gives both: the caller's cells over its
-- share of the tab, or its own cells while it is zoomed to fill the tab.
local function measure_caller(ctx, caller, zoomed)
    local cols, rows, cell_w, cell_h = core.caller_size(ctx)
    local win
    if cols and caller then
        win = zoomed and { cols, rows } or { cols / caller[3], rows / caller[4] }
        cols, rows = caller[3] * win[1], caller[4] * win[2]
    end
    return { cols = cols, rows = rows, cell_w = cell_w, cell_h = cell_h, win = win }
end

-- The stack a new pane should go in: where a progress bar or fixed column
-- belongs, the one asked for, else the replaced pane's, else the one the
-- tab used last, else the one that suits the caller's size.
local function wanted_place(st, opts, size, replaced_place)
    local wanted = opts.bar_rows and "below"
        or opts.bar_cols and "right"
        or opts.place
        or replaced_place
        or Layout.tab_place(st)
        or Layout.side_place(size.cols, size.rows, size.cell_w, size.cell_h)
    if not Layout.valid_place(wanted) then error("place must be right or below", 0) end
    return wanted
end

-- wanted, or the other place when only that has room for a readable pane;
-- then a note saying so comes second.
local function place_with_room(ctx, st, opts, rects, win, wanted, pct)
    local _, shell_rect = Layout.cowork_beside(st, rects, ctx.block_id)
    local place = Layout.roomy_place(wanted, function(p)
        local members = {}
        for _, id in ipairs(Layout.stack_members(st, rects, p)) do
            members[#members + 1] = rects[id]
        end
        return Layout.new_pane_size(p, win, rects[ctx.block_id], members, pct, shell_rect)
    end)
    if place == wanted then return place end
    local where = { right = "on the right", below = "below" }
    return place,
        ("not enough room %s; opened %s %s"):format(where[wanted], opts.label, where[place])
end

-- The pane to split for a new pane in place's stack, and how. in_place: the
-- pane whose place it takes, or nil.
local function stack_split(ctx, st, rects, place, pct, in_place)
    -- In place of the replaced pane, else after the stack's last pane.
    local members = Layout.stack_members(st, rects, place)
    local anchor = in_place or members[#members]
    if anchor and anchor ~= ctx.block_id then
        return anchor, { direction = Layout.stack_direction(place), side = "after", ratio = 0.5 }
    end
    -- The stack starts beside the caller, or on the right after the cowork
    -- shell, so the shell stays next to the caller.
    local shell = Layout.cowork_beside(st, rects, ctx.block_id)
    if place == "right" and shell then
        return shell, { direction = "horizontal", side = "after", ratio = 0.5 }
    end
    return ctx.block_id, core.split_params(place, pct)
end

-- The same for a progress bar, right below the caller at its own height, or
-- a fixed column, right beside it at its own width. replaced: the state
-- entry of the pane it replaces, or nil.
local function fixed_split(ctx, opts, size, place, replaced)
    if replaced and replaced.bar and replaced.place == place then
        -- In the slot of the bar or column it replaces, which closes after:
        -- the new one takes all of it, so it keeps that size.
        return replaced.block_id, core.split_params(place, 95)
    end
    if opts.bar_rows then return ctx.block_id, Layout.bar_split(size.rows, opts.bar_rows) end
    return ctx.block_id, Layout.column_split(size.cols, opts.bar_cols)
end

-- Where a new pane goes. replace: the panes it replaces (see
-- replace_ids). Returns a plan: place (right or below), note (why it went
-- elsewhere, or nil), anchor (the pane to split) and split (direction,
-- side, ratio).
function Panes.plan_split(ctx, st, opts, replace)
    local config = M.config or {}
    local replaced = replace[1] and st.tab[replace[1]]
    -- A replaced progress bar is no stack: the new pane picks its own.
    local replaced_place = replaced
        and not replaced.bar
        and Layout.valid_place(replaced.place or "right")
    local _, rects, zoomed = Layout.window_layout(ctx)
    local size = measure_caller(ctx, rects[ctx.block_id], zoomed)
    local place, note = wanted_place(st, opts, size, replaced_place), nil
    local anchor, split
    if opts.bar_rows or opts.bar_cols then
        anchor, split = fixed_split(ctx, opts, size, place, replaced)
    else
        local pct = opts.ratio or config.ratio or Config.default_ratio
        local in_place = replaced_place == place and replace[1] or nil
        if not in_place and size.win then
            place, note = place_with_room(ctx, st, opts, rects, size.win, place, pct)
        end
        anchor, split = stack_split(ctx, st, rects, place, pct, in_place)
    end
    return { place = place, note = note, anchor = anchor, split = split }
end

-- env with what run.sh needs for opts and the caller's news added.
local function run_env(ctx, opts, env)
    if opts.asks then env[#env + 1] = "BESIDE_ASKS=1" end
    env[#env + 1] = News.env(ctx)
    return env
end

-- Where a hidden pane's float sits when it comes into view, as [x, y, w,
-- h] fractions of the tab: centred, 60% by 60%.
Panes.hidden_bounds = { 0.2, 0.15, 0.6, 0.6 }

-- Opens opts.argv (wrapped in run.sh) in a new floating layer of the
-- caller's tab, minimized at once, without taking focus. Rex keeps the
-- pane when its command exits; run.sh closes it after a success (unless
-- opts.hidden_keep) and brings it into view after a failure. Returns its
-- block ID and layer ID. When it can't be minimized, closes the layer
-- again and raises.
function Panes.open_hidden(ctx, st, opts)
    local env = run_env(ctx, opts, {
        "BESIDE_HIDDEN=1",
        "BESIDE_KEEP=" .. (opts.hidden_keep and "1" or ""),
        "BESIDE_SESSION=" .. ctx.session_id,
        -- A remote host has no reveal.lua: its text goes along.
        ctx.server and "BESIDE_REVEAL_TEXT=" .. core.script_text(core.reveal_script)
            or "BESIDE_REVEAL=" .. core.reveal_script,
    })
    local created, why = rex.call("session.new_layer", {
        session_id = ctx.session_id,
        window_id = st.window,
        bounds = Panes.hidden_bounds,
        focus = false,
        layout = rex.layout.block({
            flavor = terminal .. ".shell",
            label = opts.label,
            options = {
                command = Panes.wrap_command(
                    opts.label,
                    opts.argv,
                    opts.message,
                    opts.path,
                    env,
                    ctx
                ),
                cwd = opts.cwd or core.caller_cwd(ctx),
                exit = { on_completion = false },
            },
        }),
    })
    if not created then
        why = tostring(why)
        -- A Rex from before floating layers has no such method.
        if why:find("method_not_found", 1, true) or why:find("unknown method", 1, true) then
            error(
                "hidden panes need a newer Rex, one with floating layers; update Rex or use -p right or -p below",
                0
            )
        end
        error("session.new_layer: " .. why, 0)
    end
    local block_id, layer_id = created.block_ids and created.block_ids[1], created.layer_id
    if not (block_id and layer_id) then
        if layer_id then
            rex.call("session.close_layer", { session_id = ctx.session_id, layer_id = layer_id })
        end
        error("Rex created no pane", 0)
    end
    local ok, err = pcall(core.call, "session.set_layer_state", {
        session_id = ctx.session_id,
        layer_id = layer_id,
        state = "minimized",
    })
    if not ok then
        rex.call("session.close_layer", { session_id = ctx.session_id, layer_id = layer_id })
        error(err, 0)
    end
    return block_id, layer_id
end

-- Records changed entries once a change has taken place: a failure then
-- is a warning (the next save drops what is gone anyway), not an error
-- that says the change didn't happen. Returns the warning, or nil.
function Panes.save_after(ctx, st, changed)
    local ok, err = pcall(State.save_state, ctx, st, changed)
    if ok then return nil end
    local why = "couldn't record the change: " .. tostring(err)
    rex.log("warn", "beside: " .. why)
    return why
end

-- The pane labelled label in the caller's tab: its block ID and state
-- entry. Raises when there is none, or it wasn't started hidden.
local function movable_pane(st, label)
    local block_id, entry
    for id, e in pairs(st.tab) do
        if st.blocks[id].label == label then
            block_id, entry = id, e
        end
    end
    if not entry then
        error(("no pane labelled %s that rex-beside opened in this tab"):format(label), 0)
    end
    -- Rex fixes at creation whether a pane closes when its command ends: a
    -- visible pane hidden later would vanish without trace on a failure.
    if not entry.hidden then error("only panes started with -p hidden can be moved", 0) end
    return block_id, entry
end

-- Puts in entry where the pane is now, by Rex: the state file lags when
-- recording an earlier move failed.
local function locate(ctx, block_id, entry)
    local layer = Layout.float_layers(ctx)[block_id]
    if layer then
        entry.place, entry.layer_id = "hidden", layer
    elseif entry.place == "hidden" then
        local _, rects = Layout.window_layout(ctx)
        local r, c = rects[block_id], rects[ctx.block_id]
        if r and c then
            entry.place = r[1] >= c[1] + c[3] - 0.01 and "right" or "below"
            entry.layer_id = nil
        end
    end
end

-- Puts the float layer_id in a state (minimized or normal, without focus),
-- through call: rex.call, which returns nil on failure, or core.call.
local function set_layer(call, ctx, layer_id, state)
    return call("session.set_layer_state", {
        session_id = ctx.session_id,
        layer_id = layer_id,
        state = state,
        focus = state == "normal" and false or nil,
    })
end

-- Minimizes the pane's float. One Rex didn't minimize is a note, which this
-- returns, not a failure: the pane is where it was asked to go.
local function minimize(ctx, layer_id, label)
    if set_layer(rex.call, ctx, layer_id, "minimized") then return nil end
    return ("Rex couldn't minimize the %s pane; it floats in view"):format(label)
end

-- Moves a pane in view into a minimized float. Returns a note, if any.
local function hide_pane(ctx, st, block_id, entry, label)
    local floated = core.call("session.float_block", {
        session_id = ctx.session_id,
        block_id = block_id,
        bounds = Panes.hidden_bounds,
    })
    entry.place, entry.layer_id = "hidden", floated.layer_id
    -- Recorded first: a float that stays in view is still a float.
    local warning = Panes.save_after(ctx, st, { entry })
    Layout.balance(ctx, st)
    return core.join_notes(minimize(ctx, floated.layer_id, label), warning)
end

-- Where a pane moves to for place: a plan as plan_split's, made without the
-- pane itself, which leaves its place: else it could be the pane to split
-- beside.
local function plan_move(ctx, st, block_id, label, place)
    local others = {}
    for id, e in pairs(st.tab) do
        if id ~= block_id then others[id] = e end
    end
    local without = setmetatable({ tab = others }, { __index = st })
    return Panes.plan_split(ctx, without, { place = place, label = label }, {})
end

-- Moves the pane into the stack the plan names. Rex moves only a block it
-- shows: a minimized float is restored first, and minimized again when the
-- move fails, which raises. Returns a warning, if any.
local function place_pane(ctx, st, block_id, entry, plan)
    local layer_id = entry.place == "hidden" and entry.layer_id
    if layer_id then set_layer(core.call, ctx, layer_id, "normal") end
    local moved, err = pcall(core.call, "session.move_block", {
        session_id = ctx.session_id,
        block_id = block_id,
        anchor_block_id = plan.anchor,
        direction = plan.split.direction,
        side = plan.split.side,
        ratio = plan.split.ratio,
    })
    if not moved then
        if layer_id then set_layer(rex.call, ctx, layer_id, "minimized") end
        error(err, 0)
    end
    entry.place, entry.layer_id = plan.place, nil
    local warning = Panes.save_after(ctx, st, { entry })
    Layout.balance(ctx, st)
    return warning
end

-- Moves the pane labelled label, which must have been started hidden, to
-- place (right, below or hidden), keeping its process: into view it joins
-- that stack (or the other, with a note, when there is no room), hidden it
-- goes into a minimized float again. Moving to its own place changes
-- nothing, except that a hidden pane whose float came into view (after a
-- failure) is minimized again. Returns the block ID and the note, if any.
function Panes.move_pane(ctx, label, place)
    local st = State.tab_state(ctx)
    if place ~= "hidden" and not Layout.valid_place(place) then
        error("place must be right, below or hidden", 0)
    end
    local block_id, entry = movable_pane(st, label)
    locate(ctx, block_id, entry)
    if entry.place == place then
        -- A hidden pane that failed came into view (reveal.lua leaves the
        -- state file alone): minimize its float again, a no-op otherwise.
        if place == "hidden" and entry.layer_id then
            return block_id, minimize(ctx, entry.layer_id, label)
        end
        return block_id
    end
    if place == "hidden" then return block_id, hide_pane(ctx, st, block_id, entry, label) end
    local plan = plan_move(ctx, st, block_id, label, place)
    if plan.place == entry.place then
        -- No room where it was asked to go, and it is in the other place
        -- already: it stays.
        local where = { right = "on the right", below = "below" }
        return block_id,
            ("not enough room %s; %s stays %s"):format(where[place], label, where[entry.place])
    end
    return block_id, core.join_notes(plan.note, place_pane(ctx, st, block_id, entry, plan))
end

-- Splits the pane the plan names and starts opts.argv in the new pane;
-- returns its block ID.
function Panes.split_pane(ctx, plan, opts)
    local argv = opts.argv
    -- Rex keeps a pane only when its command fails within a quarter of a
    -- second. A pane run.sh reports for is kept always, and run.sh closes
    -- it unless its command failed, so a failure always shows why.
    local closes = opts.wrap and not opts.keep
    if opts.wrap then
        local env = run_env(ctx, opts, closes and { "BESIDE_CLOSE_UNLESS_FAILED=1" } or {})
        argv = Panes.wrap_command(opts.label, opts.argv, opts.message, opts.path, env, ctx)
    end
    local options = { command = argv, cwd = opts.cwd or core.caller_cwd(ctx) }
    if opts.keep or closes then options.exit = { on_completion = false } end
    local created = core.call("session.new_split", {
        session_id = ctx.session_id,
        anchor_id = plan.anchor,
        direction = plan.split.direction,
        side = plan.split.side,
        ratio = plan.split.ratio,
        focus = opts.focus == true,
        layout = rex.layout.block({
            flavor = terminal .. ".shell",
            label = opts.label,
            options = options,
        }),
    })
    local block_id = created.block_ids and created.block_ids[1]
    if not block_id then error("Rex created no pane", 0) end
    return block_id
end

-- Closes the panes the new pane block_id replaces. When that fails, closes
-- the new pane again and raises.
function Panes.close_replaced(ctx, st, replace, block_id, label)
    local listed, closed_or_err, still_open = pcall(State.close_blocks, ctx, st, replace)
    if not listed then core.undo_split(ctx, block_id, closed_or_err) end
    if #still_open > 0 then
        -- Two panes with one label would be ambiguous; keep the old one.
        rex.call("block.close", { session_id = ctx.session_id, block_id = block_id })
        pcall(State.save_state, ctx, st)
        error(("Rex couldn't close the %s pane to replace it; it is still open"):format(label), 0)
    end
end

-- Records the new pane block_id, at place, in the state file. When that
-- fails, closes the pane again and raises.
function Panes.record_pane(ctx, st, block_id, place, opts, review)
    local entry = {
        session_id = ctx.session_id,
        block_id = block_id,
        place = place,
        window_id = st.window,
        owner = ctx.block_id,
        detail = opts.detail,
        bar = (opts.bar_rows or opts.bar_cols) and true or nil,
        -- Its command runs under run.sh, which reports its state.
        wrapped = opts.wrap and true or nil,
        -- This run of the Rex server, to tell when a restart ended it.
        instance = core.server_instance(),
    }
    for k, v in pairs(opts.fields or {}) do
        entry[k] = v
    end
    st.entries[#st.entries + 1] = entry
    st.tab[block_id] = entry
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
    if not saved then core.undo_split(ctx, block_id, err) end
end

-- Opens argv in a new pane beside the caller. Returns its block ID and,
-- when it went elsewhere for lack of room, a note saying so. opts:
--   label, argv (list), cwd?, detail?
--   place?        right, below or hidden; without it, a hideable pane
--                 replacing a hidden one is hidden too
--   ratio?        percent of the caller a new stack takes, instead of
--                 setup's ratio
--   focus?        move focus to it
--   force?        replace a pane whose command still runs
--   fields?       merged into its state entry
--   wrap?         run it under run.sh, which reports its status; such a
--                 pane stays after its command fails, however late
--   keep?         it stays after its command succeeds too
--   message?      what it reports while it runs (with wrap)
--   path?         the caller's PATH (with wrap)
--   asks?         it asks the user: report blocked while it runs
--   bar_rows?     a progress bar: a pane this many rows high right below
--                 the caller, outside the stacks
--   bar_cols?     the same, as a column this many columns wide on its right
--   hideable?     true for run and watch, the only panes that may be
--                 hidden: opened in a minimized float, see open_hidden
--   hidden_keep?  a hidden pane stays after its command succeeds
function Panes.open_beside(ctx, opts)
    local st = State.tab_state(ctx)
    local review = opts.fields ~= nil and opts.fields.review ~= nil
    local replace = Panes.replace_ids(ctx, st, opts.label, review)
    local fixed = opts.bar_rows or opts.bar_cols
    local replaced = replace[1] and st.tab[replace[1]]
    local hidden = opts.place == "hidden"
        or (
            opts.place == nil
            and opts.hideable
            and not fixed
            and replaced ~= nil
            and replaced.place == "hidden"
        )
    if hidden then
        if not opts.hideable then error("only run and watch can be hidden", 0) end
        if fixed then error("a progress bar can't be hidden", 0) end
    end
    for _, id in ipairs(replace) do
        Panes.check_not_running(ctx, st, id, opts.label, opts.force)
    end
    if hidden then
        local block_id, layer_id = Panes.open_hidden(ctx, st, opts)
        -- As below: closed again when it can't be recorded.
        Panes.close_replaced(ctx, st, replace, block_id, opts.label)
        local record = {}
        for k, v in pairs(opts) do
            record[k] = v
        end
        record.fields = { hidden = true, layer_id = layer_id }
        for k, v in pairs(opts.fields or {}) do
            record.fields[k] = v
        end
        Panes.record_pane(ctx, st, block_id, "hidden", record, review)
        -- A float is no stack member, but replacing a visible pane left a gap.
        if replaced and replaced.place ~= "hidden" then Layout.balance(ctx, st) end
        return block_id
    end
    local plan = Panes.plan_split(ctx, st, opts, replace)
    local block_id = Panes.split_pane(ctx, plan, opts)
    -- The new pane isn't recorded yet: if anything below fails before it
    -- is, it is closed again, so it never stays open unrecorded.
    Panes.close_replaced(ctx, st, replace, block_id, opts.label)
    Panes.record_pane(ctx, st, block_id, plan.place, opts, review)
    Layout.balance(ctx, st)
    return block_id, plan.note
end

-- The ports programs in the pane listen on, as "localhost:3000", in order
-- of number and separated by spaces; nil when there are none or Rex doesn't
-- say. An address other than this machine's own is shown as it is, and a
-- port on a remote host as ":3000", since localhost there isn't here.
local own_address = {
    [""] = true,
    ["*"] = true,
    ["0.0.0.0"] = true,
    ["127.0.0.1"] = true,
    ["::"] = true,
    ["::1"] = true,
    localhost = true,
}
function Panes.ports(ctx, block_id)
    local reply = core.terminal_call("ports", ctx.session_id, block_id)
    local found, seen = {}, {}
    for _, p in ipairs(reply and reply.ports or {}) do
        local number = tonumber(p.port)
        if number and p.protocol == "tcp" then
            local host = p.address or ""
            if own_address[host] then
                host = ctx.server and "" or "localhost"
            elseif host:find(":", 1, true) then
                host = "[" .. host .. "]"
            end
            local text = ("%s:%d"):format(host, number)
            if not seen[text] then
                seen[text] = true
                found[#found + 1] = { number = number, text = text }
            end
        end
    end
    if #found == 0 then return nil end
    table.sort(found, function(a, b)
        if a.number ~= b.number then return a.number < b.number end
        return a.text < b.text
    end)
    local texts = {}
    for i, p in ipairs(found) do
        texts[i] = p.text
    end
    return table.concat(texts, " ")
end

-- One pane's state: from the status its wrapper reported, else from its
-- process (running, or the exit status of a pane kept open). Returns the
-- state and a detail line.
local restarted_detail = "Ended when the Rex server restarted"
function Panes.pane_state(ctx, block_id, entry)
    if entry and entry.editor then
        if Panes.restarted(ctx, block_id, entry) then return "restarted", restarted_detail end
        return "editing", Editor.editor_detail(entry, ctx)
    end
    if entry and entry.cowork then return Cowork.cowork_state(ctx, block_id) end
    local state, msg, _, app = core.program_state(ctx.session_id, block_id)
    -- A command's own done, error or idle isn't its end, which run.sh
    -- reports: beside wait would take it for one.
    local ended = state == "done" or state == "error" or state == "idle"
    if
        ended
        and entry
        and entry.wrapped
        and app ~= own_app
        and Panes.process_runs(ctx, block_id) ~= false
    then
        return "running", msg
    end
    if state then return state, msg end
    if Panes.restarted(ctx, block_id, entry) then return "restarted", restarted_detail end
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
-- reading order, as { label, state, detail, id, place, hidden, ports }
-- tables. Only commands and viewers that run are asked for ports.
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
        local entry = st.tab[id]
        local state, detail = Panes.pane_state(ctx, id, entry)
        local serves = (state == "running" or state == "working" or state == "blocked")
            and not (entry.editor or entry.cowork or entry.agent or entry.review)
        panes[#panes + 1] = {
            label = st.blocks[id].label or "",
            state = state,
            detail = detail,
            id = id,
            place = entry.place,
            hidden = entry.hidden,
            ports = serves and Panes.ports(ctx, id) or nil,
        }
    end
    return panes
end

-- The same as lines of "label TAB state TAB detail TAB block ID TAB
-- place TAB started TAB ports", place being right, below, hidden, or empty
-- when not recorded, and started "hidden" for a pane started hidden (wherever it is
-- now), else empty, and ports as Panes.ports gives them, else empty.
function Panes.status(ctx, label)
    local lines = {}
    for _, p in ipairs(Panes.pane_list(ctx, label)) do
        -- A tab or newline in a detail (a file name, a program's status)
        -- would move the fields bin/beside cuts out of each line.
        local cells, values =
            {}, { p.label, p.state, p.detail, p.id, p.place, p.hidden and "hidden" or "", p.ports }
        for i = 1, 7 do
            cells[i] = core.printable(tostring(values[i] or ""))
        end
        lines[#lines + 1] = table.concat(cells, "\t")
    end
    return table.concat(lines, "\n")
end

-- Closes the panes rex-beside opened in the caller's window, only those
-- labelled label when it is given (editors, the shared shell and agent
-- conversations only then, and never a Neovim with unsaved changes or
-- another editor, which it can't check), and evens out what is left. An
-- editor that a restart of the Rex server ended counts as finished.
-- Without a label, a pane whose command still runs and a review still open
-- are left open unless force; naming the label closes them. Returns the
-- count, and a note when Rex refused to close some of them or recording it
-- failed. Raises when Rex refused all of them.
function Panes.close_side_panes(ctx, label, force)
    local st = State.tab_state(ctx)
    local ids = {}
    for id, entry in pairs(st.tab) do
        local wanted
        if label then
            wanted = st.blocks[id].label == label
            if wanted and entry.editor and not Panes.restarted(ctx, id, entry) then
                Editor.check_editor_closable(entry, ctx)
            end
        else
            wanted = (not entry.editor or Panes.restarted(ctx, id, entry))
                and not entry.cowork
                and not entry.agent
                and (force or not Panes.unfinished(ctx, id, entry))
        end
        if wanted then ids[#ids + 1] = id end
    end
    local closed, still_open = State.close_blocks(ctx, st, ids)
    local warning = Panes.save_after(ctx, st)
    if closed > 0 then Layout.balance(ctx, st) end
    if #still_open == 0 then return closed, warning end
    local labels = {}
    for _, id in ipairs(still_open) do
        labels[#labels + 1] = st.blocks[id].label or id
    end
    table.sort(labels)
    local refused = ("Rex couldn't close %s; still open"):format(table.concat(labels, ", "))
    if closed == 0 then error(refused, 0) end
    return closed, core.join_notes(refused, warning)
end

return Panes
