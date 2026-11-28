-- rex-beside: editing files in a pane beside the caller. Neovim is shared:
-- one pane per tab, later files open in it over its socket. Other editors
-- get one pane per file.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local call, exec_ok = core.call, core.exec_ok

-- A target as typed: FILE, FILE:LINE or FILE:LINE:COL, relative to cwd.
-- A name that exists as given wins over reading a line from it.
-- exists(path) says whether a file is there.
function I.parse_target(spec, cwd, exists)
    local function absolute(p) return p:sub(1, 1) == "/" and p or (cwd .. "/" .. p) end
    if exists(absolute(spec)) then return { path = absolute(spec) } end
    local file, line, col = spec:match("^(.+):(%d+):(%d+)$")
    if not file then
        file, line = spec:match("^(.+):(%d+)$")
    end
    if not file then return { path = absolute(spec) } end
    return { path = absolute(file), line = tonumber(line), col = col and tonumber(col) or nil }
end

local function words(s)
    if type(s) ~= "string" or not s:find("%S") then return nil end
    return I.parse_command(s)
end

-- Picks the editor: REX_BESIDE_EDITOR, setup's editor, VISUAL, EDITOR,
-- then nvim if installed, else vi. layers = { env, config, visual, editor };
-- find(name) returns a path or nil. Neovim when the program is named nvim.
function I.resolve_editor(layers, find)
    local argv = words(layers.env)
        or (layers.config and layers.config[1] and layers.config)
        or words(layers.visual)
        or words(layers.editor)
        or (find("nvim") and { "nvim" })
        or { "vi" }
    local path = argv[1]:find("/", 1, true) and argv[1] or find(argv[1])
    if not path then error("editor not found: " .. argv[1], 0) end
    local resolved = I.with_path(argv, path)
    return { argv = resolved, nvim = path:match("[^/]+$") == "nvim" }
end

local function line_arg(target) return target.line and ("+" .. target.line) or nil end

-- Starts Neovim listening on socket, at the first target's line, with
-- every target open.
function I.nvim_start_argv(editor_argv, socket, targets)
    local out = {}
    for _, a in ipairs(editor_argv) do
        out[#out + 1] = a
    end
    out[#out + 1] = "--listen"
    out[#out + 1] = socket
    out[#out + 1] = line_arg(targets[1])
    for _, t in ipairs(targets) do
        out[#out + 1] = t.path
    end
    return out
end

-- Opens one file in any other editor, at its line (the common +LINE form).
function I.plain_editor_argv(editor_argv, target)
    local out = {}
    for _, a in ipairs(editor_argv) do
        out[#out + 1] = a
    end
    out[#out + 1] = line_arg(target)
    out[#out + 1] = target.path
    return out
end

-- The --remote-expr that opens target in a running Neovim. :drop switches
-- to the file if it's open, else opens it, and never closes other buffers.
function I.nvim_open_expr(target)
    local quoted = "'" .. target.path:gsub("'", "''") .. "'"
    local expr = ("execute('drop %s' . fnameescape(%s))"):format(
        target.line and ("+" .. target.line .. " ") or "",
        quoted
    )
    if target.col then
        expr = expr .. (" . execute('call cursor(%d, %d)')"):format(target.line or 1, target.col)
    end
    return expr
end

-- The label of a per-file pane: edit:NAME, or edit:NAME~FOLDER when
-- another file with that name already has one.
function I.edit_label(path, taken)
    local name = path:match("[^/]+$") or path
    local label = "edit:" .. name
    if not taken[label] then return label end
    local folder = path:match("([^/]+)/[^/]+$") or ""
    label = label .. "~" .. folder
    local n, candidate = 2, label
    while taken[candidate] do
        candidate = label .. n
        n = n + 1
    end
    return candidate
end

-- ---- Opening files --------------------------------------------------------

local function file_exists(path)
    local file = io.open(path, "r")
    if file then file:close() end
    return file ~= nil
end

-- Sends a --remote-expr to the Neovim on socket. Returns ok and its output.
function I.nvim_expr(nvim, socket, expr)
    local ok, result = exec_ok({ nvim, "--server", socket, "--remote-expr", expr }, { timeout = 2 })
    return ok, ok and (result.stdout:gsub("\n$", "")) or nil
end

local function answers(nvim, socket) return (I.nvim_expr(nvim, socket, "1")) end

-- Opens targets in the running Neovim, last first, so the first ends up
-- current, each at its line.
local function nvim_open_all(nvim, socket, targets)
    for i = #targets, 1, -1 do
        local ok = I.nvim_expr(nvim, socket, I.nvim_open_expr(targets[i]))
        if not ok then error("Neovim didn't open " .. targets[i].path, 0) end
    end
end

-- A new socket path in rex-beside's state folder, or the temp folder when
-- that path would be too long for a socket (about 100 bytes).
local function new_socket()
    local dir = I.state_path():gsub("/[^/]+$", "")
    local name = ("nvim-%d-%d.sock"):format(os.time(), math.random(100000, 999999))
    if #dir + #name > 100 then dir = (os.getenv("TMPDIR") or "/tmp"):gsub("/$", "") end
    rex.exec({ "/bin/mkdir", "-p", dir })
    return dir .. "/" .. name
end

local function focus_block(ctx, block_id)
    call("session.focus_block", { session_id = ctx.session_id, block_id = block_id })
end

local function short_name(path) return path:match("[^/]+$") or path end

-- Opens files in the tab's shared Neovim, starting it beside the caller
-- when there is none (or it no longer answers).
local function edit_nvim(ctx, editor, targets, focus)
    local nvim = editor.argv[1]
    local st = I.tab_state(ctx)
    -- A live editor pane is used, never replaced, even when it doesn't
    -- answer (busy, or its socket file was deleted): it may hold unsaved
    -- changes. A new one starts only when the pane is gone.
    for id, entry in pairs(st.tab) do
        if entry.editor == "nvim" and entry.socket then
            if not answers(nvim, entry.socket) then
                error(
                    "the editor pane isn't answering (busy, or its socket is gone); try again"
                        .. " when it's free, or quit it to start a new one",
                    0
                )
            end
            nvim_open_all(nvim, entry.socket, targets)
            if focus then focus_block(ctx, id) end
            return { id }
        end
    end
    local socket = new_socket()
    os.remove(socket)
    local block_id = I.open_beside(ctx, {
        label = "editor",
        argv = I.nvim_start_argv(editor.argv, socket, { targets[1] }),
        wrap = false,
        focus = focus,
        detail = "Editing " .. short_name(targets[1].path),
        fields = { editor = "nvim", socket = socket, nvim = nvim },
    })
    if #targets > 1 then
        local started = false
        for _ = 1, 30 do
            if answers(nvim, socket) then
                started = true
                break
            end
            rex.exec({ "/bin/sleep", "0.1" })
        end
        if not started then error("Neovim started but doesn't answer on " .. socket, 0) end
        nvim_open_all(nvim, socket, targets)
    end
    return { block_id }
end

-- Any other editor: one pane per file. A file that already has a pane is
-- focused, not reopened, so its unsaved changes stay; its line can't be
-- applied without typing into the editor. Returns the block IDs and notes.
local function edit_plain(ctx, editor, targets, focus)
    local ids, notes = {}, {}
    for i, target in ipairs(targets) do
        local st = I.tab_state(ctx)
        local existing
        for id, entry in pairs(st.tab) do
            if entry.editor == "plain" and entry.file == target.path then existing = id end
        end
        local want_focus = focus and i == 1
        if existing then
            if want_focus then focus_block(ctx, existing) end
            if target.line then
                notes[#notes + 1] = ("%s is already open in %s; line %d wasn't applied"):format(
                    short_name(target.path),
                    st.blocks[existing].label or "its pane",
                    target.line
                )
            end
            ids[#ids + 1] = existing
        else
            local taken = {}
            for _, block in pairs(st.blocks) do
                if block.window_id == st.window and block.label then taken[block.label] = true end
            end
            ids[#ids + 1] = I.open_beside(ctx, {
                label = I.edit_label(target.path, taken),
                argv = I.plain_editor_argv(editor.argv, target),
                wrap = false,
                focus = want_focus,
                detail = "Editing " .. short_name(target.path),
                fields = { editor = "plain", file = target.path },
            })
        end
    end
    return ids, notes
end

-- Opens targets (as typed) in the user's editor beside the caller.
-- args: targets (list), cwd, search_path?, focus (boolean), and the
-- caller's REX_BESIDE_EDITOR, VISUAL and EDITOR as beside_editor, visual,
-- editor. Returns { block_ids, editor = "nvim" | "plain" }.
function I.edit(ctx, args)
    I.require_local(ctx)
    if not args.targets or not args.targets[1] then error("name a file to edit", 0) end
    local cwd = args.cwd or I.caller_cwd(ctx)
    local targets = {}
    for i, spec in ipairs(args.targets) do
        targets[i] = I.parse_target(spec, cwd, file_exists)
    end
    local editor = I.resolve_editor({
        env = args.beside_editor,
        config = (M.config or {}).editor,
        visual = args.visual,
        editor = args.editor,
    }, function(name) return I.find_executable(name, args.search_path) end)
    if editor.nvim then
        return { block_ids = edit_nvim(ctx, editor, targets, args.focus), editor = "nvim" }
    end
    local ids, notes = edit_plain(ctx, editor, targets, args.focus)
    return { block_ids = ids, editor = "plain", message = notes[1] and table.concat(notes, "\n") }
end

-- The files with unsaved changes in the Neovim on socket, or nil when it
-- doesn't answer.
function I.nvim_modified(socket, nvim)
    local ok, out = I.nvim_expr(
        nvim or "nvim",
        socket,
        [[join(map(getbufinfo({'bufmodified': 1}), {_, b -> empty(b.name) ? '[No Name]' : fnamemodify(b.name, ':~:.')}), "\n")]]
    )
    if not ok or not out then return nil end
    local names = {}
    for name in out:gmatch("[^\n]+") do
        names[#names + 1] = name
    end
    return names
end

-- What an editor pane shows, for --status: Neovim's current file (asked
-- over its socket), or the file a per-file pane opened.
function I.editor_detail(entry)
    if entry.editor == "nvim" then
        local ok, out = I.nvim_expr(entry.nvim or "nvim", entry.socket, [[expand('%:~:.')]])
        if ok then return out end
        return entry.detail or ""
    end
    return short_name(entry.file or "")
end

return M
