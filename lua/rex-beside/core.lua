-- rex-beside: the public module table, the registry of the parts' tables,
-- and helpers they all use. Lua 5.1, as Rex runs it.

local M = {}

-- What require("rex-beside.core") returns: these helpers, M and module.
local C = {}

-- Each part (state, layout, panes, ...) keeps its functions in its own
-- table, which every part gets with core.module(NAME): the same table
-- before and after the part is loaded, so parts can use each other
-- without require cycles.
local modules = {}
local order = {}
function C.module(name)
    if not modules[name] then
        modules[name] = {}
        order[#order + 1] = name
    end
    return modules[name]
end

-- The table that owns key: core's own, else the part that defines it.
local function owner(key)
    if rawget(C, key) ~= nil then return C end
    for _, name in ipairs(order) do
        if rawget(modules[name], key) ~= nil then return modules[name] end
    end
end

-- For tests: every part's functions in one view. Setting a key replaces
-- it in the part that owns it, so parts calling it get the replacement.
M._internal = setmetatable({}, {
    __index = function(_, key)
        local t = owner(key)
        return t and t[key]
    end,
    __newindex = function(view, key, value)
        local t = owner(key)
        if t then
            t[key] = value
        else
            rawset(view, key, value)
        end
    end,
})

-- Keep in step with bin/beside, the plugin manifests and CHANGELOG.md.
M.version = "0.4.0"

-- Keep in step with protocol in bin/beside: raise both when the actions
-- change in a way an older script or module can't handle.
M.protocol = 6

local places = {
    right = { direction = "horizontal", side = "after" },
    below = { direction = "vertical", side = "after" },
}

function C.round2(x) return math.floor(x * 100 + 0.5) / 100 end

-- Where a new pane goes and the before-share of the split, given the place
-- (right or below) and the percent of the space the new pane should get.
function C.split_params(place, pct)
    local p = places[place]
    if not p then error("place must be right or below", 0) end
    return { direction = p.direction, side = p.side, ratio = C.round2(1 - pct / 100) }
end

function C.is_string_list(t)
    if type(t) ~= "table" or #t == 0 then return false end
    for k, v in pairs(t) do
        if type(k) ~= "number" or type(v) ~= "string" then return false end
    end
    return true
end

-- argv run with path (the caller's PATH) as its PATH, when given, and env's
-- NAME=VALUE words in its environment.
function C.with_env(argv, path, env)
    local words = {}
    if path and path ~= "" then words[1] = "PATH=" .. path end
    for _, word in ipairs(env or {}) do
        words[#words + 1] = word
    end
    if not words[1] then return argv end
    table.insert(words, 1, "/usr/bin/env")
    for _, arg in ipairs(argv) do
        words[#words + 1] = arg
    end
    return words
end

function C.decode_argv(s)
    local ok, decoded = pcall(rex.json.decode, s)
    if not ok or not C.is_string_list(decoded) then
        error("argv must be a JSON array of strings", 0)
    end
    return decoded
end

-- The words of a command such as $EDITOR, split as sh would: at
-- whitespace, with '...', "..." and \ quoting; nil when there are none.
-- Nothing is expanded, and an unclosed quote runs to the end.
function C.words(s)
    if type(s) ~= "string" then return nil end
    local argv, word, in_word = {}, {}, false
    local i, n = 1, #s
    while i <= n do
        local c = s:sub(i, i)
        if c:match("%s") then
            if in_word then
                argv[#argv + 1], word, in_word = table.concat(word), {}, false
            end
        elseif c == "'" then
            local close = s:find("'", i + 1, true) or n + 1
            word[#word + 1], in_word, i = s:sub(i + 1, close - 1), true, close
        elseif c == '"' then
            in_word, i = true, i + 1
            while i <= n and s:sub(i, i) ~= '"' do
                -- In double quotes, \ escapes only these.
                if s:sub(i, i) == "\\" and s:sub(i + 1, i + 1):match('[\\"$`]') then i = i + 1 end
                word[#word + 1], i = s:sub(i, i), i + 1
            end
        elseif c == "\\" and i < n then
            word[#word + 1], in_word, i = s:sub(i + 1, i + 1), true, i + 1
        else
            word[#word + 1], in_word = c, true
        end
        i = i + 1
    end
    if in_word then argv[#argv + 1] = table.concat(word) end
    return argv[1] and argv or nil
end

-- The viewer's argv with the file put at {file}, or appended when absent.
function C.viewer_argv(viewer, file)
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

-- Modules call these, and exec_ok below, as core.call and so on when they
-- run, never through a local copy, so a test's override in _internal
-- reaches them.
function C.call(method, params)
    local result, err = rex.call(method, params)
    if not result then error(method .. ": " .. tostring(err), 0) end
    return result
end

-- Closes block_id, a pane just opened that couldn't be recorded, and
-- raises err. A pane missing from the state file is one rex-beside would
-- never touch again. When closing fails too, err still says why.
function C.undo_split(ctx, block_id, err)
    rex.call("block.close", { session_id = ctx.session_id, block_id = block_id })
    error(err, 0)
end

function C.list_blocks(session_id)
    return C.call("session.list_blocks", { session_id = session_id }).blocks or {}
end

function C.caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        if block.block_id == ctx.block_id then return block.window_id end
    end
end

-- A terminal block method (process, size, program_status, format, write)
-- with its args (default none); nil on failure.
function C.terminal_call(method, session_id, block_id, args)
    return rex.call(
        terminal .. "." .. method,
        { session_id = session_id, block_id = block_id, args = args or {} }
    )
end

function C.caller_cwd(ctx)
    local process = C.terminal_call("process", ctx.session_id, ctx.block_id)
    local cwd = process and process.foreground and process.foreground.cwd
    -- This machine's home folder may not exist on a remote host.
    return cwd or (ctx.server and "/" or os.getenv("HOME"))
end

function C.require_pane(ctx)
    if not (ctx and ctx.block_id) then error("Run this from a Rex pane", 0) end
end

-- ctx.server is set when the caller's pane belongs to a remote host: the Mac
-- app runs every action here, with this machine's files and programs, while
-- API calls go to that host. Reviews, conversations, music and news need
-- files on both sides, so they refuse such a pane.
function C.require_local(ctx)
    if ctx and ctx.server then
        error(
            "rex-beside can't open this for a pane on a remote host ("
                .. tostring(ctx.server)
                .. ") yet; run beside there instead",
            0
        )
    end
end

-- rex.exec.session, which runs a program on the session's host, or nil on a
-- Rex Server older than 1.0.2-preview.1. No 1.0.2 was released, so messages
-- name 1.1.0. The Mac app has versions of its own: its 1.0.2 has server 1.0.1.
local function session_exec() return type(rex.exec) == "table" and rex.exec.session or nil end

-- Raises for a pane on a remote host when this Rex can't run programs there.
function C.require_host(ctx)
    if ctx and ctx.server and not session_exec() then
        error(
            "opening this for a pane on a remote host ("
                .. tostring(ctx.server)
                .. ") needs Rex Server 1.1.0 or later (rex version shows yours); run beside there instead",
            0
        )
    end
end

-- rex.exec on the host of the caller's session. On a remote host the
-- program's output comes as its terminal shows it, stderr included, and a
-- program that never ran raises: nothing can be told from that.
function C.host_exec(ctx, argv, opts)
    if not (ctx and ctx.server) then return rex.exec(argv, opts) end
    C.require_host(ctx)
    local result, err = assert(session_exec())(argv, opts)
    if not result then
        error(("couldn't run %s on %s: %s"):format(argv[1], ctx.server, tostring(err)), 0)
    end
    return {
        ok = result.ok == true,
        code = result.code,
        stdout = (tostring(result.output or ""):gsub("\r", "")),
        stderr = "",
        timed_out = result.timed_out,
    }
end

function C.host_exec_ok(ctx, argv, opts)
    if not (ctx and ctx.server) then return C.exec_ok(argv, opts) end
    local result = C.host_exec(ctx, argv, opts)
    return result.ok, result
end

-- Whether test FLAG path holds on the remote host of ctx.
local function remote_test(ctx, flag, path)
    return (C.host_exec_ok(ctx, { "/usr/bin/env", "test", flag, path }))
end

-- A random ID for this run of the session's Rex server, which changes when
-- it restarts; nil when Rex doesn't say.
function C.server_instance()
    local status = rex.call("server.status", {})
    local id = status and status.instance_id
    return type(id) == "string" and id or nil
end

-- The caller's size in cells, or nil.
function C.caller_size(ctx)
    local size = C.terminal_call("size", ctx.session_id, ctx.block_id)
    if size then return size.columns, size.rows, size.cell_width_px, size.cell_height_px end
end

-- The state and message a pane's program last reported, when (the
-- record's updated_at), and the app that reported it, or nil.
function C.program_state(session_id, block_id)
    local status = C.terminal_call("program_status", session_id, block_id)
    for _, record in ipairs(status and status.records or {}) do
        if record.id == nil and record.state then
            return record.state, record.msg or "", record.updated_at, record.app
        end
    end
end

-- Days from 1970-01-01 to a date (Howard Hinnant's days_from_civil).
function C.days_from_civil(y, m, d)
    y = m <= 2 and y - 1 or y
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = (m + 9) % 12
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

-- An ISO 8601 time (T or a space between date and time, optional
-- fractions, and Z or an offset; none means UTC) as seconds since 1970;
-- nil when it isn't one.
function C.epoch(s)
    if type(s) ~= "string" then return nil end
    local y, mo, d, h, mi, sec, rest =
        s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):(%d%d)[%.%d]*(.*)$")
    if not y then return nil end
    local t = C.days_from_civil(tonumber(y), tonumber(mo), tonumber(d)) * 86400
        + tonumber(h) * 3600
        + tonumber(mi) * 60
        + tonumber(sec)
    local sign, oh, om = rest:match("^%s*([+-])(%d%d):?(%d%d)$")
    if sign then
        local offset = tonumber(oh) * 3600 + tonumber(om) * 60
        t = sign == "+" and t - offset or t + offset
    elseif rest ~= "" and rest ~= "Z" then
        return nil
    end
    return t
end

-- text without control characters (C0, DEL and C1, as UTF-8), which a
-- terminal would act on (escape sequences: a title, the clipboard, a
-- pane's state). Whitespace becomes spaces first.
function C.printable(text)
    text = text:gsub("%s", " "):gsub("%c", ""):gsub("\194[\128-\159]", "")
    return text
end

-- text on one line (each run of whitespace one space), at most max
-- characters (not bytes, so a character is never cut in two), without
-- control characters.
function C.one_line(text, max)
    text = C.printable(text):gsub(" +", " ")
    local chars = {}
    for ch in text:gmatch("[%z\1-\127\192-\253][\128-\191]*") do
        chars[#chars + 1] = ch
        if #chars > max then return table.concat(chars, "", 1, max - 1) .. "…" end
    end
    return text
end

function C.focus_block(ctx, block_id)
    C.call("session.focus_block", { session_id = ctx.session_id, block_id = block_id })
end

-- Why path can't be read as a file, and true when that is because it is a
-- folder; nil when it can. A folder opens too: only reading it fails. With
-- ctx, path is on its session's host.
function C.unreadable(path, ctx)
    if ctx and ctx.server then
        if remote_test(ctx, "-d", path) then return path .. " is a folder, not a file", true end
        if remote_test(ctx, "-r", path) then return nil end
        return "cannot read " .. path
    end
    local file = io.open(path, "r")
    if not file then return "cannot read " .. path end
    local _, why, code = file:read(1)
    file:close()
    if not why then return nil end
    -- EISDIR, on macOS and Linux.
    if code == 21 then return path .. " is a folder, not a file", true end
    return "cannot read " .. path
end

function C.file_exists(path, ctx)
    if ctx and ctx.server then return remote_test(ctx, "-r", path) end
    local file = io.open(path, "r")
    if not file then return false end
    file:close()
    return true
end

-- path with ~ for the home folder (HOME unless home is given).
function C.home_short(path, home)
    home = home or os.getenv("HOME")
    if home and home ~= "" and (path == home or path:sub(1, #home + 1) == home .. "/") then
        return "~" .. path:sub(#home + 1)
    end
    return path
end

-- Two notes for the caller as one; either may be nil.
function C.join_notes(a, b)
    if a and b then return a .. "; " .. b end
    return a or b
end

function C.truthy(v) return v == true or v == "1" or v == "true" end

function C.exec_ok(argv, opts)
    local result = rex.exec(argv, opts)
    return result and result.ok, result
end

-- run.sh, which runs a side pane's command, watch.sh, which runs a
-- --watch, database.sh, which opens a database URL in leaf, and
-- reveal.lua, which run.sh runs with rex do to bring a hidden pane into
-- view, live in this folder, as does snapshot.sh, for review --turn.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
C.run_script = dir .. "/run.sh"
C.watch_script = dir .. "/watch.sh"
C.database_script = dir .. "/database.sh"
C.reveal_script = dir .. "/reveal.lua"
C.snapshot_script = dir .. "/snapshot.sh"

-- The text of path, one of the files above.
function C.script_text(path)
    local file = assert(io.open(path, "r"))
    local text = file:read("*a")
    file:close()
    return text
end

-- The argv that runs path, run.sh or watch.sh, with sh on the session's
-- host. A remote host doesn't have these files, so there the script goes in
-- the command itself, with status.sh in place of the line that sources it.
function C.script_argv(ctx, path)
    if not (ctx and ctx.server) then return { "/bin/sh", path } end
    local text, line = C.script_text(path), '. "$(dirname "$0")/status.sh"'
    local from, to = text:find(line, 1, true)
    assert(from and to, path .. " doesn't source status.sh")
    text = text:sub(1, from - 1) .. C.script_text(dir .. "/status.sh") .. text:sub(to + 1)
    return { "/bin/sh", "-c", text, (path:match("[^/]+$")) }
end

C.M = M
C.terminal = terminal

return C
