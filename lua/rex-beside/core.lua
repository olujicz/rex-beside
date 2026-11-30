-- rex-beside: the module table, the internal table every part adds its
-- functions to, and helpers they all use. Lua 5.1, as Rex runs it.

local M = {}

local I = {}
M._internal = I

-- Keep in step with bin/beside, the plugin manifests and CHANGELOG.md.
M.version = "0.1.0"

-- Keep in step with protocol in bin/beside: raise both when the actions
-- change in a way an older script or module can't handle.
M.protocol = 1

local places = {
    right = { direction = "horizontal", side = "after" },
    below = { direction = "vertical", side = "after" },
}

function I.round2(x) return math.floor(x * 100 + 0.5) / 100 end

-- Where a new pane goes and the before-share of the split, given the place
-- (right or below) and the percent of the space the new pane should get.
function I.split_params(place, pct)
    local p = places[place]
    if not p then error("place must be right or below", 0) end
    return { direction = p.direction, side = p.side, ratio = I.round2(1 - pct / 100) }
end

function I.is_string_list(t)
    if type(t) ~= "table" or #t == 0 then return false end
    for k, v in pairs(t) do
        if type(k) ~= "number" or type(v) ~= "string" then return false end
    end
    return true
end

function I.decode_argv(s)
    local ok, decoded = pcall(rex.json.decode, s)
    if not ok or not I.is_string_list(decoded) then
        error("argv must be a JSON array of strings", 0)
    end
    return decoded
end

-- Words separated by spaces, as in $EDITOR; nil when there are none.
function I.words(s)
    if type(s) ~= "string" then return nil end
    local argv = {}
    for word in s:gmatch("%S+") do
        argv[#argv + 1] = word
    end
    return argv[1] and argv or nil
end

-- The viewer's argv with the file put at {file}, or appended when absent.
function I.viewer_argv(viewer, file)
    local argv, placed = {}, false
    for _, arg in ipairs(viewer) do
        if arg == "{file}" then
            argv[#argv + 1] = file
            placed = true
        else
            argv[#argv + 1] = arg
        end
    end
    if not placed then argv[#argv + 1] = file end
    return argv
end

local terminal = "com.superlogical.terminal"

local function call(method, params)
    local result, err = rex.call(method, params)
    if not result then error(method .. ": " .. tostring(err), 0) end
    return result
end

local function list_blocks(session_id)
    return call("session.list_blocks", { session_id = session_id }).blocks or {}
end

function I.caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        if block.block_id == ctx.block_id then return block.window_id end
    end
end

-- A terminal block method (process, size, program_status, format, write)
-- with its args (default none); nil on failure.
function I.terminal_call(method, session_id, block_id, args)
    return rex.call(
        terminal .. "." .. method,
        { session_id = session_id, block_id = block_id, args = args or {} }
    )
end

function I.caller_cwd(ctx)
    local process = I.terminal_call("process", ctx.session_id, ctx.block_id)
    local cwd = process and process.foreground and process.foreground.cwd
    return cwd or os.getenv("HOME")
end

function I.require_pane(ctx)
    if not (ctx and ctx.block_id) then error("Run this from a Rex pane", 0) end
end

-- Markdown and editor actions run programs (git, which, test) where Rex
-- runs, so they can't serve a pane that belongs to a remote host.
function I.require_local(ctx)
    if ctx and ctx.server then
        error(
            "rex-beside can't open this for a pane on a remote host ("
                .. tostring(ctx.server)
                .. ") yet; run beside there instead",
            0
        )
    end
end

-- The caller's size in cells, or nil.
function I.caller_size(ctx)
    local size = I.terminal_call("size", ctx.session_id, ctx.block_id)
    if size then return size.columns, size.rows, size.cell_width_px, size.cell_height_px end
end

-- The state and message a pane's program last reported, or nil.
function I.program_state(session_id, block_id)
    local status = I.terminal_call("program_status", session_id, block_id)
    for _, record in ipairs(status and status.records or {}) do
        if record.id == nil and record.state then return record.state, record.msg or "" end
    end
end

function I.focus_block(ctx, block_id)
    call("session.focus_block", { session_id = ctx.session_id, block_id = block_id })
end

function I.file_exists(path)
    local file = io.open(path, "r")
    if not file then return false end
    file:close()
    return true
end

-- path with ~ for the home folder (HOME unless home is given).
function I.home_short(path, home)
    home = home or os.getenv("HOME")
    if home and home ~= "" and (path == home or path:sub(1, #home + 1) == home .. "/") then
        return "~" .. path:sub(#home + 1)
    end
    return path
end

local function truthy(v) return v == true or v == "1" or v == "true" end

local function exec_ok(argv, opts)
    local result = rex.exec(argv, opts)
    return result and result.ok, result
end

-- run.sh, which runs a side pane's command, and watch.sh, which runs a
-- --watch, live in this folder.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
I.run_script = dir .. "/run.sh"
I.watch_script = dir .. "/watch.sh"

return {
    M = M,
    I = I,
    call = call,
    list_blocks = list_blocks,
    truthy = truthy,
    exec_ok = exec_ok,
    terminal = terminal,
}
