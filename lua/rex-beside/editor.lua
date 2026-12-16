-- rex-beside: editing files in a pane beside the caller. Neovim is shared:
-- one pane per tab, later files open in it over its socket. Other editors
-- get one pane, opened once with every file.
local core = require("rex-beside.core")
local Editor = core.module("editor")
local Panes = core.module("panes")
local State = core.module("state")
local Viewer = core.module("viewer")

-- path made absolute against cwd, with "." and ".." resolved (as names,
-- without following links), so one file always has one spelling.
local function normalize(path, cwd)
    if path:sub(1, 1) ~= "/" then path = cwd .. "/" .. path end
    local parts = {}
    for part in path:gmatch("[^/]+") do
        if part == ".." then
            parts[#parts] = nil
        elseif part ~= "." then
            parts[#parts + 1] = part
        end
    end
    return "/" .. table.concat(parts, "/")
end

-- A target as typed: FILE, FILE:LINE or FILE:LINE:COL, relative to cwd.
-- A name that exists as given wins over reading a line from it.
-- exists(path) says whether a file is there.
function Editor.parse_target(spec, cwd, exists)
    local function absolute(p) return normalize(p, cwd) end
    if exists(absolute(spec)) then return { path = absolute(spec) } end
    local file, line, col = spec:match("^(.+):(%d+):(%d+)$")
    if not file then
        file, line = spec:match("^(.+):(%d+)$")
    end
    if not file then return { path = absolute(spec) } end
    return { path = absolute(file), line = tonumber(line), col = col and tonumber(col) or nil }
end

-- Picks the editor: the caller's VISUAL, then EDITOR, then nvim if
-- installed, else vi. find(name) returns a path or nil. Neovim when the
-- program is named nvim.
function Editor.resolve_editor(env, find)
    local argv = core.words(env.visual)
        or core.words(env.editor)
        or (find("nvim") and { "nvim" })
        or { "vi" }
    local path = argv[1]:find("/", 1, true) and argv[1] or find(argv[1])
    if not path then error("editor not found: " .. argv[1], 0) end
    local resolved = Viewer.with_path(argv, path)
    return { argv = resolved, nvim = path:match("[^/]+$") == "nvim" }
end

-- The Vim command that puts the cursor at target's column, or nil.
local function cursor_cmd(target)
    return target.col and ("call cursor(%d, %d)"):format(target.line or 1, target.col) or nil
end

-- editor_argv, then extra, then +pos when pos is given, then every target.
local function editor_cmd(editor_argv, extra, pos, targets)
    local out = {}
    for _, list in ipairs({ editor_argv, extra }) do
        for _, a in ipairs(list) do
            out[#out + 1] = a
        end
    end
    if pos then out[#out + 1] = "+" .. pos end
    for _, t in ipairs(targets) do
        out[#out + 1] = t.path
    end
    return out
end

-- Starts Neovim listening on socket, at the first target's line and
-- column, with every target open.
function Editor.nvim_start_argv(editor_argv, socket, targets)
    local first = targets[1]
    return editor_cmd(editor_argv, { "--listen", socket }, cursor_cmd(first) or first.line, targets)
end

-- Editors that don't take +LINE: those that read FILE:LINE[:COL] after
-- -g, and those that read it as is. Any other editor gets +LINE, which
-- would open them a file named +LINE.
local goto_flag =
    { code = true, ["code-insiders"] = true, codium = true, cursor = true, windsurf = true }
local line_suffix = { zed = true, subl = true }

-- Opens every target in any other editor, at the first one's line: the
-- common +LINE form, or FILE:LINE for editors that read that instead.
function Editor.plain_editor_argv(editor_argv, targets)
    local name = editor_argv[1]:match("[^/]+$")
    local first = targets[1]
    if first.line and (goto_flag[name] or line_suffix[name]) then
        local at = first.path .. ":" .. first.line .. (first.col and (":" .. first.col) or "")
        local rest = { { path = at } }
        for i = 2, #targets do
            rest[#rest + 1] = targets[i]
        end
        return editor_cmd(editor_argv, goto_flag[name] and { "-g" } or {}, nil, rest)
    end
    return editor_cmd(editor_argv, {}, first.line, targets)
end

-- The --remote-expr that opens target in a running Neovim. :drop switches
-- to the file if it's open, else opens it, and never closes other buffers.
function Editor.nvim_open_expr(target)
    local quoted = "'" .. target.path:gsub("'", "''") .. "'"
    local expr = ("execute('drop %s' . fnameescape(%s))"):format(
        target.line and ("+" .. target.line .. " ") or "",
        quoted
    )
    local cursor = cursor_cmd(target)
    if cursor then expr = expr .. (" . execute('%s')"):format(cursor) end
    return expr
end

-- ---- Opening files --------------------------------------------------------

-- nvim_expr on a remote host. Programs there run in a terminal, in which
-- Neovim draws its screen and its answer is lost, so it gets none. The last
-- line shows that the answer came through: an empty one means no unsaved
-- changes. A host that can't be reached is no answer, not an error.
local function remote_expr(ctx, argv)
    local script = 'o=$("$@" </dev/null 2>/dev/null) || exit; printf "%s\\nbeside-end\\n" "$o"'
    local command = { "/bin/sh", "-c", script, "sh" }
    for _, arg in ipairs(argv) do
        command[#command + 1] = arg
    end
    local ran, ok, result = pcall(core.host_exec_ok, ctx, command, { timeout = 2 })
    local out = ran and ok and result.stdout:match("^(.*)\nbeside%-end\n*$")
    return out ~= nil and out ~= false, out or nil
end

-- Sends a --remote-expr to the Neovim on socket, on the host of ctx's
-- session (here without ctx). Returns ok and its output.
function Editor.nvim_expr(nvim, socket, expr, ctx)
    local argv = { nvim, "--server", socket, "--remote-expr", expr }
    if ctx and ctx.server then return remote_expr(ctx, argv) end
    local ok, result = core.exec_ok(argv, { timeout = 2 })
    return ok, ok and (result.stdout:gsub("\n$", "")) or nil
end

local function answers(nvim, socket, ctx) return (Editor.nvim_expr(nvim, socket, "1", ctx)) end

-- Opens targets in the running Neovim, last first, so the first ends up
-- current, each at its line.
local function nvim_open_all(nvim, socket, targets, ctx)
    for i = #targets, 1, -1 do
        local ok = Editor.nvim_expr(nvim, socket, Editor.nvim_open_expr(targets[i]), ctx)
        if not ok then error("Neovim didn't open " .. targets[i].path, 0) end
    end
end

-- A new socket path in rex-beside's state folder, or the temp folder when
-- that path would be too long for a socket (about 100 bytes). On a remote
-- host, in a new folder there that only its user can enter.
local function new_socket(ctx)
    local name = ("nvim-%d-%d.sock"):format(os.time(), math.random(100000, 999999))
    if ctx.server then
        local made, result =
            core.host_exec_ok(ctx, { "/usr/bin/env", "mktemp", "-d", "/tmp/beside-nvim.XXXXXX" })
        local dir = made and result.stdout:match("^(/[^\n]*)")
        if not dir then error("couldn't create a folder for Neovim's socket", 0) end
        return dir .. "/" .. name
    end
    local dir = State.state_path():gsub("/[^/]+$", "")
    if #dir + #name > 100 then dir = (os.getenv("TMPDIR") or "/tmp"):gsub("/$", "") end
    rex.exec({ "/bin/mkdir", "-p", dir })
    return dir .. "/" .. name
end

-- The sockets in dir (its file names, names) that rex-beside made, that
-- no entry uses and that don't answer (alive(path) is false): ones Neovim
-- left behind when its pane closed. Another tab's editor that isn't
-- recorded yet answers once its socket is there.
function Editor.stale_sockets(dir, names, entries, alive)
    local used = {}
    for _, entry in ipairs(entries) do
        if entry.socket then used[entry.socket] = true end
    end
    local stale = {}
    for _, name in ipairs(names) do
        local path = dir .. "/" .. name
        if name:match("^nvim%-%d+%-%d+%.sock$") and not used[path] and not alive(path) then
            stale[#stale + 1] = path
        end
    end
    return stale
end

local function short_name(path) return path:match("[^/]+$") or path end

-- Removes the sockets in dir of editors that are gone (Neovim leaves them
-- behind when its pane is closed), checked against the state file as it is
-- now, not an earlier read, and once more after asking them, as another
-- tab may have started an editor since.
local function remove_stale_sockets(ctx, nvim, dir)
    local ok, listing = core.exec_ok({ "/bin/ls", dir })
    local names = {}
    for name in (ok and listing.stdout or ""):gmatch("[^\n]+") do
        names[#names + 1] = name
    end
    for pass = 1, 2 do
        local recorded, unreadable = State.read_state()
        if unreadable then
            names = {}
            break
        end
        -- This session's entries count while their pane is open.
        local live, entries = {}, {}
        for _, block in ipairs(core.list_blocks(ctx.session_id)) do
            live[block.block_id] = true
        end
        for _, e in ipairs(recorded) do
            if e.session_id ~= ctx.session_id or live[e.block_id] then entries[#entries + 1] = e end
        end
        local stale = Editor.stale_sockets(
            dir,
            names,
            entries,
            function(path) return pass == 1 and answers(nvim, path) end
        )
        names = {}
        for _, path in ipairs(stale) do
            names[#names + 1] = path:match("[^/]+$")
        end
    end
    for _, name in ipairs(names) do
        os.remove(dir .. "/" .. name)
    end
end

-- Opens files in the tab's shared Neovim, starting it beside the caller
-- when there is none (or it no longer answers).
local function edit_nvim(ctx, editor, targets, focus, place, cwd)
    local nvim = editor.argv[1]
    local st = State.tab_state(ctx)
    -- Another editor's pane can't be reached and isn't replaced.
    for id, entry in pairs(st.tab) do
        if entry.editor and entry.editor ~= "nvim" and not Panes.restarted(ctx, id, entry) then
            error("the editor pane is open; finish there and quit it, then try again", 0)
        end
    end
    -- A live editor pane is used, never replaced, even when it doesn't
    -- answer (busy, or its socket file was deleted): it may hold unsaved
    -- changes. A new one starts only when the pane is gone, or a restart
    -- of the Rex server left a shell in it.
    for id, entry in pairs(st.tab) do
        if entry.editor == "nvim" and entry.socket then
            if answers(nvim, entry.socket, ctx) then
                nvim_open_all(nvim, entry.socket, targets, ctx)
                if focus then core.focus_block(ctx, id) end
                return { id }
            end
            if not Panes.restarted(ctx, id, entry) then
                error(
                    "the editor pane isn't answering (busy, or its socket is gone); try again"
                        .. " when it's free, or quit it to start a new one",
                    0
                )
            end
        end
    end
    local socket = new_socket(ctx)
    if not ctx.server then
        remove_stale_sockets(ctx, nvim, (socket:match("^(.*)/[^/]+$")))
        os.remove(socket)
    end
    local block_id, note = Panes.open_beside(ctx, {
        label = "editor",
        argv = Editor.nvim_start_argv(editor.argv, socket, { targets[1] }),
        wrap = false,
        focus = focus,
        place = place,
        cwd = cwd,
        detail = "Editing " .. short_name(targets[1].path),
        fields = { editor = "nvim", socket = socket, nvim = nvim },
    })
    if #targets > 1 then
        local started = false
        for _ = 1, 30 do
            if answers(nvim, socket, ctx) then
                started = true
                break
            end
            rex.exec({ "/bin/sleep", "0.1" })
        end
        -- The pane is open and recorded: say what went wrong in a note,
        -- not an error that would hide it.
        if not started then
            local why = "Neovim started but doesn't answer on "
                .. socket
                .. ", so only the first file is open"
            return { block_id }, note and (note .. "; " .. why) or why
        end
        local opened, err = pcall(nvim_open_all, nvim, socket, targets, ctx)
        if not opened then
            local why = tostring(err)
            return { block_id }, note and (note .. "; " .. why) or why
        end
    end
    return { block_id }, note
end

-- Any other editor: one pane labelled editor, opened with every file. It
-- can't be reached once it runs, so while it is open beside refuses.
local function edit_plain(ctx, editor, targets, focus, place, cwd)
    for id, entry in pairs(State.tab_state(ctx).tab) do
        if entry.editor and not Panes.restarted(ctx, id, entry) then
            error("the editor pane is open; finish there and quit it, then try again", 0)
        end
    end
    local block_id, note = Panes.open_beside(ctx, {
        label = "editor",
        argv = Editor.plain_editor_argv(editor.argv, targets),
        wrap = false,
        focus = focus,
        place = place,
        cwd = cwd,
        detail = "Editing " .. short_name(targets[1].path),
        fields = { editor = "plain", file = targets[1].path },
    })
    return { block_id }, note
end

-- Opens targets (as typed) in the user's editor beside the caller.
-- args: targets (list), cwd, search_path?, focus (boolean), place?, and the
-- caller's VISUAL and EDITOR as visual, editor. Returns { block_ids,
-- editor = "nvim" | "plain", note? (see open_beside) }.
function Editor.edit(ctx, args)
    core.require_host(ctx)
    if not args.targets or not args.targets[1] then error("name a file to edit", 0) end
    local cwd = args.cwd or core.caller_cwd(ctx)
    local targets = {}
    for i, spec in ipairs(args.targets) do
        targets[i] = Editor.parse_target(
            spec,
            cwd,
            function(path) return core.file_exists(path, ctx) end
        )
    end
    local editor = Editor.resolve_editor(args, (Viewer.lookups(ctx, args.search_path)))
    local edit, name = edit_plain, "plain"
    if editor.nvim then
        edit, name = edit_nvim, "nvim"
    end
    -- The editor starts in the caller's folder, so its relative names and
    -- :e work from where you are.
    local ids, note = edit(ctx, editor, targets, args.focus, args.place, cwd)
    return { block_ids = ids, editor = name, note = note }
end

-- Raises unless the editor pane entry can be closed without losing work:
-- Neovim must answer and have no unsaved changes; any other editor can't
-- be checked. ctx is the caller's, for an editor on a remote host.
function Editor.check_editor_closable(entry, ctx)
    if entry.editor == "plain" then
        error(
            "the editor pane runs an editor rex-beside can't check for unsaved changes;"
                .. " save and quit in it, or close its pane yourself",
            0
        )
    end
    if entry.editor == "nvim" then
        local modified = Editor.nvim_modified(entry.socket, entry.nvim, ctx)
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
end

-- The files with unsaved changes in the Neovim on socket, or nil when it
-- doesn't answer.
function Editor.nvim_modified(socket, nvim, ctx)
    local ok, out = Editor.nvim_expr(
        nvim or "nvim",
        socket,
        [[join(map(getbufinfo({'bufmodified': 1}), {_, b -> empty(b.name) ? '[No Name]' : fnamemodify(b.name, ':~:.')}), "\n")]],
        ctx
    )
    if not ok or not out then return nil end
    local names = {}
    for name in out:gmatch("[^\n]+") do
        names[#names + 1] = name
    end
    return names
end

-- What an editor pane shows, for beside status: Neovim's current file (asked
-- over its socket), or the first file another editor opened.
function Editor.editor_detail(entry, ctx)
    if entry.editor == "nvim" then
        local ok, out =
            Editor.nvim_expr(entry.nvim or "nvim", entry.socket, [[expand('%:~:.')]], ctx)
        if ok then return out end
        return entry.detail or ""
    end
    return short_name(entry.file or "")
end

return Editor
