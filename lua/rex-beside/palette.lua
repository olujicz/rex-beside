-- rex-beside: the actions in the command palette, where they ask for what
-- the command line would pass, with rex.ui.input and rex.ui.pick.
local core = require("rex-beside.core")
local Palette = core.module("palette")
local Agents = core.module("agents")
local Editor = core.module("editor")
local Layout = core.module("layout")
local Panes = core.module("panes")
local Reader = core.module("reader")
local Review = core.module("review")
local State = core.module("state")
local Threads = core.module("threads")
local Viewer = core.module("viewer")

function Palette.interactive(ctx) return ctx and (ctx.origin == "palette" or ctx.origin == "key") end

-- A short label for a command typed in the palette: its program's name.
function Palette.label_for(command)
    local first = command:match("%S+") or ""
    local label = (first:match("([^/]+)/*$") or first):gsub("[^%w._-]", "")
    if label == "" then label = "cmd" end
    return label:sub(1, 24)
end

-- Picker icons for side panes by label; commands get "terminal".
local pane_icons = { markdown = "document", editor = "code" }

-- Picker items for side panes: label, what it's doing, and its state.
function Palette.pane_items(panes)
    local items = {}
    for _, p in ipairs(panes) do
        items[#items + 1] = {
            id = p.id,
            title = p.label,
            subtitle = p.ports and p.ports .. "  " .. p.detail
                or p.detail ~= "" and p.detail
                or nil,
            detail = p.state,
            icon = pane_icons[p.label] or "terminal",
        }
    end
    return items
end

-- What can be done to a side pane from the Side Panes menu. Closing a
-- command that still runs stops it, so that choice says so.
function Palette.pane_action_items(pane)
    local close = "Close"
    if pane.state == "working" or (pane.state == "running" and pane.label ~= "markdown") then
        close = "Stop and close"
    end
    return {
        { id = "focus", title = "Focus", subtitle = "Move the cursor to " .. pane.label },
        { id = "zoom", title = "Zoom", subtitle = "Fill the tab with it; zoom again to undo" },
        {
            id = "close",
            title = close,
            subtitle = "Close " .. pane.label .. " and even out the rest",
        },
    }
end

-- The find command for files up to three folders down from cwd, leaving
-- out hidden files and folders below cwd (cwd itself may be hidden, or
-- inside a hidden folder such as ~/.config), named like glob if given.
function Palette.find_argv(cwd, glob)
    local argv = { "/usr/bin/find", cwd, "-mindepth", "1", "-maxdepth", "3" }
    for _, a in ipairs({ "-name", ".*", "-prune", "-o", "-type", "f" }) do
        argv[#argv + 1] = a
    end
    if glob then
        argv[#argv + 1] = "-name"
        argv[#argv + 1] = glob
    end
    argv[#argv + 1] = "-print"
    return argv
end

-- path (found under cwd) relative to cwd, which may be / or end in a slash.
function Palette.relative(cwd, path)
    local prefix = cwd:sub(-1) == "/" and cwd or cwd .. "/"
    if path:sub(1, #prefix) == prefix then return path:sub(#prefix + 1) end
    return path
end

-- Files under the caller's Git root (tracked and untracked, not ignored)
-- or, outside Git, up to three folders down from cwd, leaving out hidden
-- ones. glob (such as "*.md") limits them by name; git comes from
-- search_path. With ctx, on its session's host. Returns the root and the
-- paths relative to it, by name.
function Palette.project_files(cwd, glob, search_path, ctx)
    local root = cwd
    local git = Viewer.git(search_path, ctx)
    -- A remote program's output comes through a terminal, which drops NULs:
    -- one name per line then, without those Git has to quote.
    local remote = ctx and ctx.server
    local in_repo, repo = core.host_exec_ok(ctx, { git, "-C", cwd, "rev-parse", "--show-toplevel" })
    local files = {}
    if in_repo then
        root = repo.stdout:gsub("\n$", "")
        local argv = {
            git,
            "-C",
            root,
            "-c",
            "core.quotePath=false",
            "ls-files",
            "--cached",
            "--others",
            "--exclude-standard",
        }
        if not remote then argv[#argv + 1] = "-z" end
        if glob then
            argv[#argv + 1] = "--"
            argv[#argv + 1] = glob
        end
        local listed_ok, listed = core.host_exec_ok(ctx, argv)
        local seen = {}
        for name in (listed_ok and listed.stdout or ""):gmatch(remote and "[^\n]+" or "[^%z]+") do
            -- A file with unmerged changes is listed once per stage.
            if not seen[name] and not (remote and name:sub(1, 1) == '"') then
                seen[name] = true
                files[#files + 1] = name
            end
        end
    else
        local found_ok, found = core.host_exec_ok(ctx, Palette.find_argv(cwd, glob))
        for line in (found_ok and found.stdout or ""):gmatch("[^\n]+") do
            files[#files + 1] = Palette.relative(cwd, line)
        end
    end
    table.sort(files)
    return root, files
end

-- How many files, and bytes of their names, one stat call gets: well
-- under the system's limit on a command's arguments (ARG_MAX, 256 KiB on
-- macOS, less the environment).
Palette.stat_batch = { files = 1000, bytes = 64 * 1024 }

-- When each of files (relative to root) last changed, in seconds since
-- the epoch, by path, from stat calls on batches of them: GNU's flags,
-- else BSD's. Files that are gone have no time; so has every file when
-- stat fails. With ctx, on its session's host.
function Palette.file_times(root, files, ctx)
    local times = {}
    local batches, batch, bytes = {}, {}, 0
    for _, f in ipairs(files) do
        if #batch >= Palette.stat_batch.files or bytes + #f + 1 > Palette.stat_batch.bytes then
            batches[#batches + 1], batch, bytes = batch, {}, 0
        end
        batch[#batch + 1], bytes = f, bytes + #f + 1
    end
    if #batch > 0 then batches[#batches + 1] = batch end
    local formats = { { "-c", "%Y %n" }, { "-f", "%m %N" } }
    for _, names in ipairs(batches) do
        -- Once one format has worked, the others are not tried again.
        for i, format in ipairs(formats) do
            local argv = { "/usr/bin/stat", format[1], format[2], "--" }
            for _, f in ipairs(names) do
                argv[#argv + 1] = f
            end
            local result = core.host_exec(ctx, argv, { cwd = root })
            local found = false
            for line in (result and result.stdout or ""):gmatch("[^\n]+") do
                local t, name = line:match("^(%d+) (.+)$")
                if t then
                    times[name], found = tonumber(t), true
                end
            end
            if found then
                formats = { formats[i] }
                break
            end
        end
    end
    return times
end

-- files, the most recently changed first (then by name), without the ones
-- that are gone, and their times (see file_times).
function Palette.recent_first(root, files, ctx)
    local times = Palette.file_times(root, files, ctx)
    if not next(times) then return files, times end
    local present = {}
    for _, f in ipairs(files) do
        if times[f] then present[#present + 1] = f end
    end
    table.sort(present, function(a, b)
        if times[a] ~= times[b] then return times[a] > times[b] end
        return a < b
    end)
    return present, times
end

-- How long ago seconds is, in a few characters, such as "5 min ago".
function Palette.ago(seconds)
    if seconds < 60 then return "just now" end
    local steps = {
        { 3600, 60, "min" },
        { 86400, 3600, "h" },
        { 86400 * 60, 86400, "d" },
        { 86400 * 730, 86400 * 30, "mo" },
    }
    for _, step in ipairs(steps) do
        if seconds < step[1] then return ("%d %s ago"):format(seconds / step[2], step[3]) end
    end
    return ("%d y ago"):format(seconds / (86400 * 365))
end

-- rex.ui.pick shows at most this many items.
Palette.pick_limit = 2000

-- Picker items for files: the name as title, its folder as subtitle and,
-- with times and now, how long ago it changed; cut to the picker's limit.
function Palette.pick_items(root, files, times, now)
    local items = {}
    for i, rel in ipairs(files) do
        if i > Palette.pick_limit then break end
        local dir, name = rel:match("^(.*)/([^/]+)$")
        local t = times and times[rel]
        items[#items + 1] = {
            id = root .. "/" .. rel,
            title = name or rel,
            subtitle = dir,
            detail = t and now and Palette.ago(math.max(0, now - t)) or nil,
            icon = "document",
        }
    end
    return items
end

-- What a rex.ui call returned, or nil when cancelled; other failures raise.
function Palette.picked(value, reason, detail)
    if value then return value end
    if reason and reason ~= "cancelled" then error(detail or reason, 0) end
end

-- Asks for a command and runs it beside the caller.
function Palette.run_prompt(ctx)
    core.require_pane(ctx)
    local command = Palette.picked(rex.ui.input({
        title = "Run beside",
        placeholder = "npm run dev",
        confirm = "Run beside",
    }))
    if not command or not command:match("%S") then return nil end
    local block_id, note = Panes.open_beside(ctx, {
        label = Palette.label_for(command),
        argv = { "/bin/sh", "-c", command },
        wrap = true,
    })
    return { block_id = block_id, note = note }
end

-- Asks what to play: a file (absolute or from ~/), a link or words.
function Palette.play_prompt(ctx, args)
    core.require_pane(ctx)
    local target = Palette.picked(rex.ui.input({
        title = "Play beside",
        placeholder = "a song, an artist, a link or ~/Music/song.mp3",
        confirm = "Play",
    }))
    if not target or not target:match("%S") then return nil end
    target = target:match("^%s*(.-)%s*$")
    local home = os.getenv("HOME")
    if home and target:sub(1, 2) == "~/" then target = home .. target:sub(2) end
    return Reader.play(ctx, { target = target, search_path = args.search_path })
end

-- Lists the tab's side panes with their state and focuses the chosen one.
function Palette.panes_menu(ctx)
    local panes = Panes.pane_list(ctx)
    if #panes == 0 then error("No side panes in this tab", 0) end
    local id =
        Palette.picked(rex.ui.pick({ title = "Side panes", items = Palette.pane_items(panes) }))
    if not id then return nil end
    local pane
    for _, p in ipairs(panes) do
        if p.id == id then pane = p end
    end
    local action = Palette.picked(rex.ui.pick({
        title = pane.label .. " (" .. pane.state .. ")",
        items = Palette.pane_action_items(pane),
    }))
    if action == "focus" then
        core.focus_block(ctx, id)
    elseif action == "zoom" then
        core.call("session.zoom_block", { session_id = ctx.session_id, block_id = id })
    elseif action == "close" then
        Panes.close_side_panes(ctx, pane.label, true)
    else
        return nil
    end
    return { block_id = id, action = action }
end

-- Picks a file under the caller's repository, the most recently changed
-- first, and opens it in the editor beside the caller. args: the
-- beside_edit action's, without targets.
function Palette.edit_pick(ctx, args)
    core.require_pane(ctx)
    core.require_host(ctx)
    local cwd = args.cwd or core.caller_cwd(ctx)
    local root, files = Palette.project_files(cwd, nil, args.search_path, ctx)
    if #files == 0 then error("No files under " .. root, 0) end
    local times
    files, times = Palette.recent_first(root, files, ctx)
    local path = Palette.picked(rex.ui.pick({
        title = "Edit File Beside",
        confirm = "Edit",
        items = Palette.pick_items(root, files, times, os.time()),
    }))
    if not path then return nil end
    return Editor.edit(ctx, {
        targets = { path },
        cwd = cwd,
        search_path = args.search_path,
        focus = true,
        -- This machine's editor says nothing about a remote host's.
        visual = args.visual or (not ctx.server and os.getenv("VISUAL") or nil),
        editor = args.editor or (not ctx.server and os.getenv("EDITOR") or nil),
        place = args.place,
    })
end

-- Picker items for other agents: the program, where it works, and how its
-- checkout relates to the caller's (else its state).
function Palette.agent_items(agents)
    local items = {}
    for _, a in ipairs(agents) do
        local where = a.folder
        if a.branch ~= "" then where = where .. " (" .. a.branch .. ")" end
        items[#items + 1] = {
            id = a.block_id,
            title = a.program,
            subtitle = where ~= "" and where or nil,
            detail = a.relation ~= "" and a.relation:lower() or a.state,
            icon = "person",
        }
    end
    return items
end

-- Lists the other agents and focuses the chosen one's pane.
function Palette.agents_menu(ctx, cwd)
    local agents = Agents.agent_list(ctx, cwd)
    if #agents == 0 then error("No other agents in Rex", 0) end
    local id =
        Palette.picked(rex.ui.pick({ title = "Other Agents", items = Palette.agent_items(agents) }))
    if not id then return nil end
    for _, a in ipairs(agents) do
        if a.block_id == id then
            core.call("session.focus_block", { session_id = a.session_id, block_id = id })
            return { block_id = id, program = a.program }
        end
    end
end

-- Picker items for threads: title, then agent, folder and day.
function Palette.thread_items(threads)
    local items = {}
    for i, t in ipairs(threads) do
        items[i] = {
            id = t.atuin_id,
            title = Threads.thread_title(t),
            subtitle = Threads.thread_subtitle(t),
            icon = "bubble.left.and.bubble.right",
        }
    end
    return items
end

-- Asks which earlier conversation to open beside the caller, this
-- folder's first, and opens it in its own agent.
function Palette.resume_pick(ctx)
    core.require_pane(ctx)
    local threads = Threads.recent_for_picker(ctx, nil, 300)
    if #threads == 0 then error("atuin has no agent threads yet", 0) end
    local id = Palette.picked(
        rex.ui.pick({ title = "Resume Conversation", items = Palette.thread_items(threads) })
    )
    if not id then return nil end
    return Threads.resume_thread(ctx, { thread = id })
end

-- Asks which agent should continue the caller's conversation.
function Palette.handoff_menu(ctx)
    core.require_pane(ctx)
    local process = core.terminal_call("process", ctx.session_id, ctx.block_id)
    local mine = Threads.harness_for(Agents.pane_agent(process, ctx))
    local items = {}
    for _, h in ipairs(Threads.harnesses) do
        if h.harness ~= mine or Threads.can_fork(mine) then
            local verb = h.harness == mine and "Fork in " or "Continue in "
            items[#items + 1] =
                { id = h.name, title = verb .. h.title, icon = "arrow.right.circle" }
        end
    end
    local to = Palette.picked(rex.ui.pick({ title = "Hand Off Conversation", items = items }))
    if not to then return nil end
    return Threads.handoff(ctx, { to = to })
end

-- Picker items for the tab's panes that sit in a floating layer: block
-- ID, label and state. A pane whose float came into view after a failure
-- is still in its float and is listed too.
function Palette.hidden_items(ctx)
    -- By Rex's layers, not the state file, which lags when recording a
    -- move failed.
    local floats = Layout.float_layers(ctx)
    local items = {}
    for _, p in ipairs(Panes.pane_list(ctx)) do
        if floats[p.id] then
            items[#items + 1] = { id = p.id, title = p.label, subtitle = p.state }
        end
    end
    return items
end

-- Asks which hidden pane to show and brings its float into view with
-- the cursor. Returns { block_id }.
function Palette.hidden_menu(ctx)
    local items = Palette.hidden_items(ctx)
    if #items == 0 then error("no hidden panes in this tab", 0) end
    local id = Palette.picked(rex.ui.pick({ title = "Show Hidden Pane", items = items }))
    if not id then return nil end
    -- The pane may have closed while the menu was open.
    local layer_id = Layout.float_layers(ctx)[id]
    if not (State.tab_state(ctx).tab[id] and layer_id) then
        error("that hidden pane has closed", 0)
    end
    core.call(
        "session.set_layer_state",
        { session_id = ctx.session_id, layer_id = layer_id, state = "normal", focus = true }
    )
    return { block_id = id }
end

-- The Close Side Panes choices: the finished panes, all of them, or one.
function Palette.close_items(panes)
    local items = {
        {
            id = "finished",
            title = "Close finished panes",
            subtitle = "Keeps editors, agents, the shared shell, open reviews and running commands",
        },
        {
            id = "all",
            title = "Close all, including running",
            subtitle = "Stops running commands and reviews; keeps editors, agents and the shared shell",
        },
    }
    for _, item in ipairs(Palette.pane_items(panes)) do
        item.id = "pane:" .. item.title
        items[#items + 1] = item
    end
    return items
end

-- Asks which side panes to close and closes them. Returns { closed, note? }.
function Palette.close_menu(ctx)
    local panes = Panes.pane_list(ctx)
    if #panes == 0 then error("No side panes in this tab", 0) end
    local choice = Palette.picked(rex.ui.pick({
        title = "Close Side Panes",
        confirm = "Close",
        items = Palette.close_items(panes),
    }))
    if not choice then return nil end
    local closed, note =
        Panes.close_side_panes(ctx, choice:match("^pane:(.*)"), choice ~= "finished")
    return { closed = closed, note = note }
end

-- The branch the caller's branch is compared with: main, else master,
-- whichever exists, unless the caller is on it. Returns it and the
-- current branch, or nil. git comes from search_path.
function Palette.review_base(cwd, search_path)
    local program = Viewer.git(search_path)
    local function git(...)
        local ok, result = core.exec_ok({ program, "-C", cwd, ... })
        return ok and (result.stdout:gsub("\n$", "")) or nil
    end
    local current = git("rev-parse", "--abbrev-ref", "HEAD")
    for _, base in ipairs({ "main", "master" }) do
        if git("rev-parse", "--verify", "--quiet", "refs/heads/" .. base) then
            if base == current then return nil end
            return base, current
        end
    end
end

-- Review choices: uncommitted changes, staged ones when the tool can
-- review them, and the branch against base when there is one: with its
-- uncommitted changes when the tool can, else its commits. turn: whether
-- the caller's last prompt was noted, to offer what changed since.
function Palette.review_scope_items(tool, base, current, turn)
    local items = {
        {
            id = "worktree",
            title = "Uncommitted changes",
            subtitle = "Staged and unstaged",
            icon = "document",
        },
    }
    if turn and tool.scopes.commits then
        items[#items + 1] = {
            id = "turn",
            title = "Last turn",
            subtitle = "Since your last prompt in this pane",
            icon = "document",
        }
    end
    if tool.scopes.staged then
        items[#items + 1] = { id = "staged", title = "Staged changes", icon = "document" }
    end
    if base and tool.scopes.base then
        items[#items + 1] = {
            id = "branch",
            title = "This branch vs " .. base,
            subtitle = "Uncommitted changes too, against the merge base",
            icon = "branch",
        }
    elseif base and tool.scopes.commits then
        items[#items + 1] = {
            id = "commits",
            title = "This branch vs " .. base,
            subtitle = (current or "HEAD") .. ": " .. base .. "..HEAD",
            icon = "branch",
        }
    end
    return items
end

-- Asks what to review, then opens the review. args: beside_review's,
-- without scope or revset.
function Palette.review_menu(ctx, args)
    core.require_pane(ctx)
    core.require_local(ctx)
    local cwd = args.cwd or core.caller_cwd(ctx)
    local tool = Review.resolve_review_tool(
        (core.M.config or {}).review_tool,
        function(name) return Viewer.find_executable(name, args.search_path) end
    )
    local base, current = Palette.review_base(cwd, args.search_path)
    local scope = Palette.picked(rex.ui.pick({
        title = "Review Changes Beside",
        confirm = "Review",
        items = Palette.review_scope_items(
            tool,
            base,
            current,
            Review.turn_start(ctx.block_id, cwd, args.search_path) ~= nil
        ),
    }))
    if not scope then return nil end
    local chosen = {}
    for k, v in pairs(args) do
        chosen[k] = v
    end
    chosen.cwd, chosen.scope = cwd, scope
    if scope == "commits" then chosen.revset = base .. "..HEAD" end
    if scope == "branch" and base then chosen.base = base end
    return Review.open_review(ctx, chosen)
end

return Palette
