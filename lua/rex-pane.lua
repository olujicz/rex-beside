-- rex-pane: run a command or show Markdown in a pane beside the caller's
-- Rex pane, without taking focus. Load with require("rex-pane").setup{}.
-- Lua 5.1, as Rex runs it.

local M = {}
local I = {}
M._internal = I

local places = {
    right = { direction = "horizontal", side = "after" },
    left = { direction = "horizontal", side = "before" },
    below = { direction = "vertical", side = "after" },
    above = { direction = "vertical", side = "before" },
}

local function round2(x) return math.floor(x * 100 + 0.5) / 100 end

-- Where a new pane goes and the before-share of the split, given the place
-- and the percent of the space the new pane should get.
function I.split_params(place, pct)
    local p = places[place]
    if not p then error("place must be right, below, left or above", 0) end
    local share = pct / 100
    return {
        direction = p.direction,
        side = p.side,
        ratio = round2(p.side == "after" and (1 - share) or share),
    }
end

local function is_string_list(t)
    if type(t) ~= "table" or #t == 0 then return false end
    for k, v in pairs(t) do
        if type(k) ~= "number" or type(v) ~= "string" then return false end
    end
    return true
end

function I.decode_argv(s)
    local ok, decoded = pcall(rex.json.decode, s)
    if not ok or not is_string_list(decoded) then
        error("argv must be a JSON array of strings", 0)
    end
    return decoded
end

-- A command given as a JSON array, or as words separated by spaces.
function I.parse_command(s)
    if s:match("^%s*%[") then return I.decode_argv(s) end
    local argv = {}
    for word in s:gmatch("%S+") do argv[#argv + 1] = word end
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

-- State: the block IDs this module opened, kept on disk so close_side_panes
-- still knows them after a config reload or server restart.

function I.state_path()
    local ctx = M.ctx
    if ctx and ctx.data_dir then return ctx.data_dir .. "/panes.json" end
    local base = os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")
    return base .. "/rex-pane/panes.json"
end

local function read_state()
    local file = io.open(I.state_path(), "r")
    if not file then return {} end
    local text = file:read("*a")
    file:close()
    local ok, ids = pcall(rex.json.decode, text)
    if not ok or type(ids) ~= "table" then return {} end
    return ids
end

local function write_state(ids)
    local path = I.state_path()
    local dir = path:match("^(.*)/[^/]+$")
    if dir then rex.exec({ "/bin/mkdir", "-p", dir }) end
    local file = io.open(path, "w")
    if not file then return end
    -- An empty Lua table encodes as an object; write an empty array.
    file:write(#ids > 0 and rex.json.encode(ids) or "[]")
    file:close()
end

function I.record_pane(block_id)
    local ids = read_state()
    ids[#ids + 1] = block_id
    write_state(ids)
end

-- Recorded IDs that still exist in the session; drops the rest from disk.
function I.tracked_panes(session_id)
    local live = {}
    for _, block in ipairs(list_blocks(session_id)) do live[block.block_id] = true end
    local kept, ids = {}, read_state()
    for _, id in ipairs(ids) do
        if live[id] then kept[#kept + 1] = id end
    end
    if #kept ~= #ids then write_state(kept) end
    return kept
end

local function caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        if block.block_id == ctx.block_id then return block.window_id end
    end
end

local function caller_cwd(ctx)
    local process = rex.call(terminal .. ".process", {
        session_id = ctx.session_id, block_id = ctx.block_id, args = {},
    })
    local cwd = process and process.foreground and process.foreground.cwd
    return cwd or os.getenv("HOME")
end

-- Opens argv in a new pane beside the caller and returns its block ID.
-- opts: label, argv (list), ratio?, place?, keep? (boolean), cwd?
function I.open_beside(ctx, opts)
    if not (ctx and ctx.block_id) then error("Run this from a Rex pane", 0) end
    local config = M.config or {}
    local split = I.split_params(opts.place or config.place or "right",
        opts.ratio or config.ratio or 45)

    local blocks = list_blocks(ctx.session_id)
    local window = caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        if block.window_id == window and block.label == opts.label
            and block.block_id ~= ctx.block_id then
            rex.call("block.close", { session_id = ctx.session_id, block_id = block.block_id })
        end
    end

    local options = { command = opts.argv, cwd = opts.cwd or caller_cwd(ctx) }
    if opts.keep then options.exit = { on_completion = false } end
    local created = call("session.new_split", {
        session_id = ctx.session_id,
        anchor_id = ctx.block_id,
        direction = split.direction,
        side = split.side,
        ratio = split.ratio,
        focus = false,
        layout = rex.layout.block{ flavor = shell_flavor, label = opts.label, options = options },
    })
    local block_id = created.block_ids and created.block_ids[1]
    if not block_id then error("Rex created no pane", 0) end
    I.record_pane(block_id)
    return block_id
end

local function truthy(v) return v == true or v == "1" or v == "true" end

local registered = false

local defaults = { ratio = 45, place = "right", markdown_viewer = nil, keys = {} }

-- Registers rex-pane's actions. Rex runs this on every config load and
-- check, so it only registers: no file writes, no processes.
function M.setup(opts, ctx)
    opts = opts or {}
    local config = {}
    for k, v in pairs(defaults) do config[k] = v end
    for k, v in pairs(opts) do config[k] = v end
    M.config, M.ctx = config, ctx
    if registered then return M end
    registered = true

    rex.action{
        name = "pane_beside",
        title = "Run Command Beside",
        description = "Runs a command in a pane beside the calling pane without taking focus.",
        args = {
            label = "string", argv = "string", ratio = "number?",
            place = "string?", keep = "string?", cwd = "string?",
        },
        run = function(actx, args)
            return {
                block_id = I.open_beside(actx, {
                    label = args.label,
                    argv = I.decode_argv(args.argv),
                    ratio = args.ratio,
                    place = args.place,
                    keep = truthy(args.keep),
                    cwd = args.cwd,
                }),
            }
        end,
    }
    return M
end

return M
