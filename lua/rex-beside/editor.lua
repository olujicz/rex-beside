-- rex-beside: editing files in a pane beside the caller. Neovim is shared:
-- one pane per tab, later files open in it over its socket. Other editors
-- get one pane per file.
local core = require("rex-beside.core")
local M, I = core.M, core.I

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

return M
