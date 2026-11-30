-- rex-beside: agent conversations Atuin captured (atuin threads), continued
-- in a pane beside the caller: handed off to another agent, or an earlier
-- one picked up again. Needs atuin 18.25 or later with threads on.
local core = require("rex-beside.core")
local Agents = core.module("agents")
local Panes = core.module("panes")
local State = core.module("state")
local Threads = core.module("threads")
local Viewer = core.module("viewer")
local exec_ok = core.exec_ok

-- Agent names (a pane's program, or what the user types) and the Atuin
-- harness each one is, in the order the picker offers them.
local harnesses = {
    { name = "claude", harness = "claude-code", title = "Claude Code" },
    { name = "codex", harness = "codex", title = "Codex" },
    { name = "pi", harness = "pi", title = "Pi" },
    { name = "opencode", harness = "opencode", title = "opencode" },
}
local by_name, by_harness = {}, {}
for _, h in ipairs(harnesses) do
    by_name[h.name], by_name[h.harness], by_harness[h.harness] = h, h, h
end
Threads.harnesses = harnesses

-- The harness for an agent name (claude, claude-code, codex, ...), or nil.
function Threads.harness_for(name)
    local h = name and by_name[name]
    return h and h.harness
end

-- The agent name a pane label uses for a harness: claude, codex, ...
function Threads.harness_agent(harness)
    local h = by_harness[harness or ""]
    return h and h.name or harness
end

-- Threads from atuin's ndjson output (list, or search's {session = ...}
-- lines), without subagents' threads, in the order given. keep(line), a
-- cheap test on the raw line, skips lines before they are decoded.
function Threads.parse_threads(ndjson, keep, limit)
    local found = {}
    for line in (ndjson or ""):gmatch("[^\n]+") do
        if not keep or keep(line) then
            local ok, rec = pcall(rex.json.decode, line)
            if ok and type(rec) == "table" then
                rec = type(rec.session) == "table" and rec.session or rec
                if rec.atuin_id and rec.parent_kind ~= "subagent" then
                    found[#found + 1] = rec
                    if limit and #found >= limit then break end
                end
            end
        end
    end
    return found
end

-- The newest of threads (newest first) that harness ran in cwd; any
-- harness's when harness is nil.
function Threads.pane_thread(threads, cwd, harness)
    for _, t in ipairs(threads) do
        if t.cwd == cwd and (not harness or t.harness == harness) then return t end
    end
end

-- The thread whose id, id prefix or harness session id is id.
function Threads.find_thread(threads, id)
    for _, t in ipairs(threads) do
        if t.atuin_id == id or t.session_id == id or t.atuin_id:sub(1, #id) == id then return t end
    end
end

-- One line of text for a thread: its title, else its first message.
function Threads.thread_title(t)
    local text = (t.title or t.preview or t.last_reply or "(no messages)"):gsub("%s+", " ")
    if #text > 70 then text = text:sub(1, 69) .. "…" end
    return text
end

-- "Codex · ~/repo · 2026-11-30" for a picker's subtitle.
function Threads.thread_subtitle(t)
    local h = by_harness[t.harness or ""]
    return ("%s · %s · %s"):format(
        h and h.title or tostring(t.harness),
        core.home_short(t.cwd or ""),
        (t.updated_at or ""):sub(1, 10)
    )
end

-- The command that continues thread id: in its own agent, or in harness to.
-- path is the caller's PATH, so atuin finds the agent where the caller would.
function Threads.resume_argv(atuin, id, to, path)
    local argv = {}
    if path and path ~= "" then argv = { "/usr/bin/env", "PATH=" .. path } end
    for _, a in ipairs({ atuin, "resume", id }) do
        argv[#argv + 1] = a
    end
    if to then
        argv[#argv + 1] = "--in"
        argv[#argv + 1] = to
    end
    return argv
end

local function atuin_path(search_path)
    local path = Viewer.find_executable("atuin", search_path)
    if not path then error("atuin is not installed; threads need atuin 18.25 or later", 0) end
    return path
end

local function run_atuin(atuin, args)
    local argv = { atuin }
    for _, a in ipairs(args) do
        argv[#argv + 1] = a
    end
    local ok, result = exec_ok(argv, { timeout = 20 })
    if not ok then
        local err = result and (result.stderr or ""):gsub("%s+$", "") or "did not run"
        error("atuin " .. args[1] .. " " .. args[2] .. " failed: " .. err, 0)
    end
    return result.stdout
end

-- Every thread atuin has, newest first; keep and limit as for parse.
function Threads.list_threads(atuin, keep, limit)
    return Threads.parse_threads(
        run_atuin(atuin, { "threads", "list", "--style", "ndjson" }),
        keep,
        limit
    )
end

-- The threads matching words, best first.
function Threads.search_threads(atuin, words, limit)
    return Threads.parse_threads(
        run_atuin(
            atuin,
            { "threads", "search", "--style", "ndjson", "--limit", tostring(limit), "--", words }
        ),
        nil,
        limit
    )
end

-- The thread to continue: id's, else the newest the caller's agent ran in
-- the caller's folder. Returns the thread and the caller's harness.
local function caller_thread(ctx, atuin, id)
    local process = core.terminal_call("process", ctx.session_id, ctx.block_id)
    local cwd = process and process.foreground and process.foreground.cwd or core.caller_cwd(ctx)
    local harness = Threads.harness_for(Agents.pane_agent(process))
    if id then
        local t = Threads.find_thread(Threads.list_threads(atuin), id)
        if not t then error("atuin has no thread " .. id, 0) end
        return t, harness
    end
    local needle = '"cwd":' .. rex.json.encode(cwd)
    local t = Threads.pane_thread(
        Threads.list_threads(atuin, function(line) return line:find(needle, 1, true) ~= nil end),
        cwd,
        harness
    )
    if not t then
        error(
            "atuin has no thread for this pane's agent in "
                .. core.home_short(cwd)
                .. "; pass its id with --thread",
            0
        )
    end
    return t, harness
end

-- The caller's own conversation, or nil when there is none to find.
local function caller_thread_or_nil(ctx, atuin)
    local ok, t, harness = pcall(caller_thread, ctx, atuin)
    -- Only an agent's pane has a conversation of its own.
    return ok and harness and t or nil
end

-- Opens thread t beside the caller, continued in harness to (its own
-- when nil), with focus there. Returns the action's result.
local function open_thread(ctx, t, to, opts)
    local agent = Threads.harness_agent(to or t.harness)
    -- The same conversation already open beside the caller: go there.
    local st = State.tab_state(ctx)
    for id, entry in pairs(st.tab) do
        local block = st.blocks[id]
        if block and block.label == agent and entry.thread == t.atuin_id then
            if opts.focus ~= false then core.focus_block(ctx, id) end
            return {
                block_id = id,
                note = "already open",
                thread = t.atuin_id,
                title = Threads.thread_title(t),
                agent = agent,
            }
        end
    end
    local block_id, note = Panes.open_beside(ctx, {
        label = agent,
        argv = Threads.resume_argv(opts.atuin, t.atuin_id, to, opts.search_path),
        cwd = t.cwd,
        place = opts.place or "right",
        focus = opts.focus ~= false,
        detail = Threads.thread_title(t),
        fields = { agent = true, thread = t.atuin_id },
    })
    return {
        block_id = block_id,
        note = note,
        thread = t.atuin_id,
        title = Threads.thread_title(t),
        agent = agent,
    }
end

-- Continues the caller's agent conversation in another agent beside it.
-- opts: to (an agent name), thread? (its id), search_path?, place?, focus?
function Threads.handoff(ctx, opts)
    core.require_pane(ctx)
    core.require_local(ctx)
    local to = Threads.harness_for(opts.to)
    if not to then error("to must be claude, codex, pi or opencode", 0) end
    opts.atuin = atuin_path(opts.search_path)
    local t = caller_thread(ctx, opts.atuin, opts.thread)
    if t.harness == to then
        error("this conversation already runs in " .. Threads.harness_agent(to), 0)
    end
    return open_thread(ctx, t, to, opts)
end

-- Opens an earlier conversation beside the caller: thread (an id) or the
-- best match for query, in its own agent or in opts.to's.
function Threads.resume_thread(ctx, opts)
    core.require_pane(ctx)
    core.require_local(ctx)
    local to = opts.to and Threads.harness_for(opts.to)
    if opts.to and not to then error("to must be claude, codex, pi or opencode", 0) end
    opts.atuin = atuin_path(opts.search_path)
    local t = opts.thread and Threads.find_thread(Threads.list_threads(opts.atuin), opts.thread)
    if opts.thread and not t then error("atuin has no thread " .. opts.thread, 0) end
    if not t and opts.query then
        t = Threads.search_threads(opts.atuin, opts.query, 1)[1]
        if not t then error("no thread matches " .. opts.query, 0) end
    end
    if not t then error("thread or query is required", 0) end
    if to == t.harness then to = nil end
    if not to then
        local mine = caller_thread_or_nil(ctx, opts.atuin)
        if mine and mine.atuin_id == t.atuin_id then
            error("that is the conversation running in this pane: " .. Threads.thread_title(t), 0)
        end
    end
    return open_thread(ctx, t, to, opts)
end

-- For the palette: the caller's folder's threads first, then the rest.
function Threads.recent_for_picker(ctx, search_path, limit)
    local atuin = atuin_path(search_path)
    local cwd = core.caller_cwd(ctx)
    local here, rest = {}, {}
    for _, t in ipairs(Threads.list_threads(atuin, nil, limit)) do
        if t.cwd == cwd then
            here[#here + 1] = t
        else
            rest[#rest + 1] = t
        end
    end
    for _, t in ipairs(rest) do
        here[#here + 1] = t
    end
    return here
end

return Threads
