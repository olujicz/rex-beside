-- rex-beside: the module table, the internal table every part adds its
-- functions to, and helpers they all use. Lua 5.1, as Rex runs it.

local M = {}

local I = {}
M._internal = I

-- Keep in step with bin/beside, the plugin manifests and CHANGELOG.md.
M.version = "0.1.0"

local places = {
    right = { direction = "horizontal", side = "after" },
    left = { direction = "horizontal", side = "before" },
    below = { direction = "vertical", side = "after" },
    above = { direction = "vertical", side = "before" },
}

function I.round2(x) return math.floor(x * 100 + 0.5) / 100 end

-- Where a new pane goes and the before-share of the split, given the place
-- and the percent of the space the new pane should get.
function I.split_params(place, pct)
    local p = places[place]
    if not p then error("place must be right, below, left or above", 0) end
    local share = pct / 100
    return {
        direction = p.direction,
        side = p.side,
        ratio = I.round2(p.side == "after" and (1 - share) or share),
    }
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

-- A command given as a JSON array, or as words separated by spaces.
function I.parse_command(s)
    if s:match("^%s*%[") then return I.decode_argv(s) end
    local argv = {}
    for word in s:gmatch("%S+") do
        argv[#argv + 1] = word
    end
    return argv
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

local shell_flavor = terminal .. ".shell"

local function call(method, params)
    local result, err = rex.call(method, params)
    if not result then error(method .. ": " .. tostring(err), 0) end
    return result
end

local function list_blocks(session_id)
    return call("session.list_blocks", { session_id = session_id }).blocks or {}
end

-- State: the panes this module opened, as { session_id, block_id } entries,
-- kept on disk so close_side_panes still knows them after a config reload or
-- server restart. Each session's entries are pruned only against that
-- session's live blocks, so one session never forgets another's panes.

function I.caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        if block.block_id == ctx.block_id then return block.window_id end
    end
end

function I.caller_cwd(ctx)
    local process = rex.call(terminal .. ".process", {
        session_id = ctx.session_id,
        block_id = ctx.block_id,
        args = {},
    })
    local cwd = process and process.foreground and process.foreground.cwd
    return cwd or os.getenv("HOME")
end

function I.require_pane(ctx)
    if not (ctx and ctx.block_id) then error("Run this from a Rex pane", 0) end
end

-- The caller's size in cells, or nil.
function I.caller_size(ctx)
    local size = rex.call(terminal .. ".size", {
        session_id = ctx.session_id,
        block_id = ctx.block_id,
        args = {},
    })
    if size then return size.columns, size.rows end
end

local function truthy(v) return v == true or v == "1" or v == "true" end

local function exec_ok(argv, opts)
    local result = rex.exec(argv, opts)
    return result and result.ok, result
end

-- This folder, for the shell scripts that run in panes.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
I.run_script = dir .. "/run.sh"
I.leaf_script = dir .. "/leaf.sh"

return {
    M = M,
    I = I,
    call = call,
    list_blocks = list_blocks,
    truthy = truthy,
    exec_ok = exec_ok,
    terminal = terminal,
    shell_flavor = shell_flavor,
    places = places,
}
