-- rex-beside: agent conversations Atuin captured (atuin threads), continued
-- in a pane beside the caller: handed off to another agent, or an earlier
-- one picked up again. Needs atuin 18.25 or later with threads on.
local core = require("rex-beside.core")
local Agents = core.module("agents")
local Panes = core.module("panes")
local State = core.module("state")
local Threads = core.module("threads")
local Viewer = core.module("viewer")

-- Agent names (a pane's program, or what the user types) and the Atuin
-- harness each one is, in the order the picker offers them.
local harnesses = {
    { name = "claude", harness = "claude-code", title = "Claude Code" },
    { name = "codex", harness = "codex", title = "Codex" },
    { name = "agy", harness = "antigravity", title = "Antigravity" },
    { name = "pi", harness = "pi", title = "Pi" },
    { name = "opencode", harness = "opencode", title = "opencode" },
}
local by_name, by_harness = {}, {}
for _, h in ipairs(harnesses) do
    by_name[h.name], by_name[h.harness], by_harness[h.harness] = h, h, h
end
Threads.harnesses = harnesses

-- The harnesses supported for same-agent forks and fresh brief handoffs.
function Threads.can_fork(harness)
    return harness == "codex" or harness == "claude-code" or harness == "antigravity"
end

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

-- The thread whose id or harness session id is id, else the one whose id
-- starts with id. Returns nil and why when there is none, when id is
-- empty, or when several ids start with it.
function Threads.find_thread(threads, id)
    if type(id) ~= "string" or id == "" then return nil, "give a thread id" end
    for _, t in ipairs(threads) do
        if t.atuin_id == id or t.session_id == id then return t end
    end
    local found
    for _, t in ipairs(threads) do
        if t.atuin_id:sub(1, #id) == id then
            if found then return nil, "ambiguous id " .. id .. ", give more of it" end
            found = t
        end
    end
    if not found then return nil, "atuin has no thread " .. id end
    return found
end

-- One line of text for a thread: its title, else its first message, at
-- most 70 characters (not bytes, so a character is never cut in two).
function Threads.thread_title(t)
    return core.one_line(t.title or t.preview or t.last_reply or "(no messages)", 70)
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

-- Resume the thread in place, fork it into the same agent, or convert it.
function Threads.resume_argv(atuin, id, to, path, fork)
    local argv = { atuin, "resume", id }
    if fork then
        argv[#argv + 1] = "--fork"
    elseif to then
        argv[#argv + 1] = "--in"
        argv[#argv + 1] = to
    end
    return core.with_env(argv, path)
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
    local ok, result = core.exec_ok(argv, { timeout = 20 })
    if not ok then
        local err = result and (result.stderr or ""):gsub("%s+$", "") or "did not run"
        error("atuin " .. args[1] .. " " .. args[2] .. " failed: " .. err, 0)
    end
    return result.stdout
end

-- Whether a program's help text lists the option --name, on its own line
-- or after a short form ("-f, --fork").
function Threads.lists_option(help, name)
    for line in help:gmatch("[^\n]+") do
        local long = line:match("^%s*%-%-([%w-]+)") or line:match("^%s*%-%w,?%s+%-%-([%w-]+)")
        if long == name then return true end
    end
    return false
end

local function supports_fork(atuin)
    local ok, result = core.exec_ok({ atuin, "resume", "--help" }, { timeout = 2 })
    if not ok then return nil end
    return Threads.lists_option(result.stdout or "", "fork")
end

-- Readiness checks for doctor. Keep captured titles and command output out
-- of the report. Each check is bounded and leaves Atuin config alone.
function Threads.probe_atuin(search_path)
    local atuin = atuin_path(search_path)
    local function probe(...) return core.exec_ok({ atuin, ... }, { timeout = 2 }) end
    local ok, result = probe("threads", "list", "--style", "ndjson", "--limit", "1")
    local capture_ok, capture = probe("config", "get", "--resolved", "threads.enabled")
    local output_ok, output = probe("config", "get", "--resolved", "output.enabled")
    local status, detail
    if not ok then
        status = "error"
        detail = core.one_line(Threads.squeeze(result and result.stderr or ""), 200)
        if detail == "" then detail = "thread lookup did not complete" end
    elseif capture_ok and Threads.squeeze(capture.stdout or "") == "false" then
        status = "disabled"
    elseif not (result.stdout or ""):find("%S") then
        status = "empty"
    else
        status = "ready"
    end
    local output_state = output_ok and Threads.squeeze(output.stdout or "") or ""
    return {
        status = status,
        detail = detail or "",
        capture = capture_ok and Threads.squeeze(capture.stdout or "") or "",
        output = output_state,
        fork = supports_fork(atuin),
    }
end

-- Every thread atuin has, newest first; keep and limit as for parse.
function Threads.list_threads(atuin, keep, limit)
    return Threads.parse_threads(
        run_atuin(atuin, { "threads", "list", "--style", "ndjson" }),
        keep,
        limit
    )
end

-- The threads matching words, best first. Subagents' threads match too
-- and are left out, so atuin is asked for more than limit.
function Threads.search_threads(atuin, words, limit)
    local asked = math.max(50, limit * 10)
    return Threads.parse_threads(
        run_atuin(
            atuin,
            { "threads", "search", "--style", "ndjson", "--limit", tostring(asked), "--", words }
        ),
        nil,
        limit
    )
end

local months = {
    Jan = 1,
    Feb = 2,
    Mar = 3,
    Apr = 4,
    May = 5,
    Jun = 6,
    Jul = 7,
    Aug = 8,
    Sep = 9,
    Oct = 10,
    Nov = 11,
    Dec = 12,
}

-- Seconds since the epoch of a process start as ps -o lstart prints it in
-- UTC ("Mon Nov 30 19:11:01 2026"), or nil.
function Threads.lstart_time(s)
    local mon, d, h, mi, se, y = (s or ""):match(
        "^%s*%a+%s+(%a+)%s+(%d+)%s+(%d+):(%d+):(%d+)%s+(%d+)"
    )
    if not (mon and months[mon]) then return nil end
    return core.days_from_civil(tonumber(y), months[mon], tonumber(d)) * 86400
        + tonumber(h) * 3600
        + tonumber(mi) * 60
        + tonumber(se)
end

-- How long a conversation counts as active without news, when the pane's
-- agent's start time isn't known.
Threads.active_window = 15 * 60

-- The conversation a pane's agent has, from threads (newest first): the
-- one harness runs in cwd (any harness's when nil). pane tells them
-- apart: session_id (the conversation the agent says it has; only Claude
-- Code tells), started (when its process started) and now (seconds since
-- the epoch). Without session_id, the conversations updated since the
-- agent started (or lately) are the candidates; more than one means other
-- agents of the same kind work in the same folder, so it gives up rather
-- than guess, as it does with none (an older one needn't be this agent's).
-- Returns the thread, or nil and why.
function Threads.pane_conversation(threads, cwd, harness, pane)
    pane = pane or {}
    if pane.session_id then
        for _, t in ipairs(threads) do
            if t.session_id == pane.session_id then return t end
        end
        return nil,
            "atuin has no thread for this pane's conversation (" .. pane.session_id .. ") yet"
    end
    local candidates, active = {}, {}
    local since = pane.started or ((pane.now or os.time()) - Threads.active_window)
    for _, t in ipairs(threads) do
        if t.cwd == cwd and (not harness or t.harness == harness) then
            candidates[#candidates + 1] = t
            local updated = core.epoch(t.updated_at)
            if updated and updated >= since then active[#active + 1] = t end
        end
    end
    if #active > 1 then
        local ids = {}
        for i = 1, math.min(#active, 5) do
            ids[i] = active[i].atuin_id
        end
        return nil,
            ("%d conversations of this pane's agent in %s are active, so which one is this pane's isn't known; pass its id with --thread (one of %s)"):format(
                #active,
                core.home_short(cwd),
                table.concat(ids, ", ")
            )
    end
    if not active[1] and candidates[1] then
        -- The newest one may be weeks old and not this agent's at all.
        local newest = candidates[1]
        return nil,
            ("no conversation of this pane's agent in %s changed since it started (the newest, %s, is from %s); pass its id with --thread ID, or use --brief FILE"):format(
                core.home_short(cwd),
                newest.atuin_id,
                tostring(newest.updated_at)
            )
    end
    return active[1]
end

-- The session Claude Code records in DIR/sessions/PID.json, or nil unless
-- that file is about this very process (started at lstart, so not a reused
-- process ID).
local function claude_session(dir, pid, lstart)
    local file = io.open(("%s/sessions/%d.json"):format(dir, pid), "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    local decoded, rec = pcall(rex.json.decode, text)
    if not (decoded and type(rec) == "table" and rec.pid == pid) then return nil end
    if
        type(rec.sessionId) == "string"
        and type(rec.procStart) == "string"
        and Threads.squeeze(rec.procStart) == lstart
    then
        return rec.sessionId
    end
end

-- What tells the conversation of a pane's agent apart (see
-- pane_conversation), from process, the pane's process info: when the
-- agent's process (agent, from Agents.pane_agent; else the foreground
-- one) started, from ps, and for Claude Code the session it records.
-- claude_dir is the caller's CLAUDE_CONFIG_DIR, if any.
function Threads.pane_info(process, harness, agent, claude_dir)
    local fg = agent or (process and process.foreground)
    local info = { now = os.time() }
    if not (fg and fg.pid) then return info end
    local ps = { "/usr/bin/env", "TZ=UTC", "LC_ALL=C", "/bin/ps", "-o", "lstart=", "-p" }
    ps[#ps + 1] = tostring(fg.pid)
    local ok, result = core.exec_ok(ps, { timeout = 5 })
    local lstart = ok and Threads.squeeze(result.stdout) or nil
    info.started = Threads.lstart_time(lstart)
    if harness ~= "claude-code" or not info.started then return info end
    -- The agent's own folder isn't known for sure (from the palette there is
    -- no caller's environment), so each place it may be is tried.
    local home = process.home or os.getenv("HOME")
    for _, dir in ipairs({
        claude_dir or "",
        os.getenv("CLAUDE_CONFIG_DIR") or "",
        home and home .. "/.claude" or "",
    }) do
        if dir ~= "" and not info.session_id then
            info.session_id = claude_session(dir, fg.pid, lstart)
        end
    end
    return info
end

-- s on one line, its runs of blanks made one space, without blanks at
-- either end.
function Threads.squeeze(s) return (s:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end

-- Whether a line of JSON holds "key": value (a string), however it is
-- spaced: cheaper than decoding each of atuin's many lines.
function Threads.line_has(line, key, value)
    local encoded, from = rex.json.encode(value), 1
    while true do
        local _, stop = line:find('"' .. key .. '"%s*:%s*', from)
        if not stop then return false end
        if line:sub(stop + 1, stop + #encoded) == encoded then return true end
        from = stop + 1
    end
end

-- The thread to continue: id's, else the conversation the caller's agent
-- has in the caller's folder (see pane_conversation). Returns the thread
-- and the caller's harness.
local function caller_thread(ctx, atuin, id, claude_dir)
    local process = core.terminal_call("process", ctx.session_id, ctx.block_id)
    local name, agent = Agents.pane_agent(process)
    local fg = process and process.foreground
    local cwd = (agent and agent.cwd) or (fg and fg.cwd) or core.caller_cwd(ctx)
    local harness = Threads.harness_for(name)
    if id then
        local t, why = Threads.find_thread(Threads.list_threads(atuin), id)
        if not t then error(why, 0) end
        return t, harness
    end
    local pane = Threads.pane_info(process, harness, agent, claude_dir)
    local key, value = "cwd", cwd
    if pane.session_id then
        -- A resumed conversation may have started in another folder.
        key, value = "session_id", pane.session_id
    end
    local t, why = Threads.pane_conversation(
        Threads.list_threads(atuin, function(line) return Threads.line_has(line, key, value) end),
        cwd,
        harness,
        pane
    )
    if why then error(why, 0) end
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
local function caller_thread_or_nil(ctx, atuin, claude_dir)
    local ok, t, harness = pcall(caller_thread, ctx, atuin, nil, claude_dir)
    -- Only an agent's pane has a conversation of its own.
    return ok and harness and t or nil
end

-- The caller and existing conversations may already use the base label.
-- Agent panes never replace the caller or another conversation.
local function available_label(st, agent)
    local used = {}
    for _, block in pairs(st.blocks) do
        if block.window_id == st.window and block.label then used[block.label] = true end
    end
    local label, n = agent, 2
    while used[label] do
        label = agent .. " " .. n
        n = n + 1
    end
    return label
end

local function open_agent(ctx, st, agent, argv, opts)
    return Panes.open_beside(ctx, {
        label = available_label(st, agent),
        argv = argv,
        cwd = opts.cwd,
        place = opts.place or "right",
        focus = opts.focus ~= false,
        detail = opts.title,
        fields = opts.fields,
    })
end

-- Continued conversations keep the source thread ID for repeat requests.
-- A same-agent fork is distinct from resuming that ID in place.
local function open_thread(ctx, t, to, opts)
    local agent = Threads.harness_agent(to or t.harness)
    local title = Threads.thread_title(t)
    local fork = opts.fork == true
    local st = State.tab_state(ctx)
    for id, entry in pairs(st.tab) do
        local block = st.blocks[id]
        local existing_agent = entry.agent_name or (block and block.label)
        if
            id ~= ctx.block_id
            and block
            and entry.agent
            and existing_agent == agent
            and entry.thread == t.atuin_id
            and (entry.fork == true) == fork
            and not Panes.left_at_shell(ctx, id, entry)
        then
            if opts.focus ~= false then core.focus_block(ctx, id) end
            return {
                block_id = id,
                note = "already open",
                thread = t.atuin_id,
                title = title,
                agent = agent,
            }
        end
    end
    local block_id, note = open_agent(
        ctx,
        st,
        agent,
        Threads.resume_argv(opts.atuin, t.atuin_id, to, opts.search_path, fork),
        {
            cwd = t.cwd,
            place = opts.place,
            focus = opts.focus,
            title = title,
            fields = { agent = true, agent_name = agent, thread = t.atuin_id, fork = fork },
        }
    )
    return { block_id = block_id, note = note, thread = t.atuin_id, title = title, agent = agent }
end

-- Start a fresh agent with a local brief prompt. Antigravity takes an
-- initial interactive prompt via --prompt-interactive; Claude Code and
-- Codex take it as a positional argument.
function Threads.brief_argv(exe, to, prompt, path)
    local argv = to == "antigravity" and { exe, "--prompt-interactive", prompt } or { exe, prompt }
    return core.with_env(argv, path)
end

local function open_brief(ctx, to, opts)
    if not Threads.can_fork(to) then error("--brief requires claude, codex or agy", 0) end
    local cwd = core.caller_cwd(ctx)
    if not cwd or cwd == "" then error("could not determine the calling pane's directory", 0) end
    local path = opts.brief
    if path == "" then error("--brief requires a file", 0) end
    if path:sub(1, 1) ~= "/" then path = cwd .. "/" .. path end
    if
        not core.exec_ok({ "/usr/bin/env", "test", "-f", path }, { timeout = 3 })
        or not core.exec_ok({ "/usr/bin/env", "test", "-r", path }, { timeout = 3 })
    then
        error("handoff brief is not a readable file: " .. path, 0)
    end
    local agent = Threads.harness_agent(to)
    local exe = Viewer.find_executable(agent, opts.search_path)
    if not exe then error(agent .. " is not on PATH", 0) end
    local title = core.one_line(path:match("[^/]+$") or path, 70)
    local prompt = "Read the local handoff brief at "
        .. rex.json.encode(path)
        .. " and continue the task described there."
    local block_id, note = open_agent(
        ctx,
        State.tab_state(ctx),
        agent,
        Threads.brief_argv(exe, to, prompt, opts.search_path),
        {
            cwd = cwd,
            place = opts.place,
            focus = opts.focus,
            title = title,
            fields = { agent = true, agent_name = agent },
        }
    )
    return { block_id = block_id, note = note, title = title, agent = agent }
end

-- Hands off a captured conversation or starts a fresh agent with a brief.
-- opts: to, thread? or brief?, search_path?, claude_dir?, place?, focus?
function Threads.handoff(ctx, opts)
    core.require_pane(ctx)
    core.require_local(ctx)
    local to = Threads.harness_for(opts.to)
    if not to then error("to must be claude, codex, agy, pi or opencode", 0) end
    if opts.brief then
        if opts.thread then error("--brief and --thread are mutually exclusive", 0) end
        return open_brief(ctx, to, opts)
    end
    opts.atuin = atuin_path(opts.search_path)
    local t, caller = caller_thread(ctx, opts.atuin, opts.thread, opts.claude_dir)
    if t.harness == to then
        if not Threads.can_fork(to) then
            error("same-agent handoff requires claude, codex or agy", 0)
        end
        if caller ~= to and not opts.thread then
            error(
                "could not identify the source agent for this fork; pass --thread ID or use --brief FILE",
                0
            )
        end
        if not supports_fork(opts.atuin) then
            error("Atuin does not advertise resume --fork; update Atuin or use --brief FILE", 0)
        end
        opts.fork = true
    end
    return open_thread(ctx, t, to, opts)
end

-- Opens an earlier conversation beside the caller: thread (an id) or the
-- best match for query, in its own agent or in opts.to's.
function Threads.resume_thread(ctx, opts)
    core.require_pane(ctx)
    core.require_local(ctx)
    local to = opts.to and Threads.harness_for(opts.to)
    if opts.to and not to then error("to must be claude, codex, agy, pi or opencode", 0) end
    opts.atuin = atuin_path(opts.search_path)
    local t, why
    if opts.thread then
        t, why = Threads.find_thread(Threads.list_threads(opts.atuin), opts.thread)
        if not t then error(why, 0) end
    end
    if not t and opts.query then
        t = Threads.search_threads(opts.atuin, opts.query, 1)[1]
        if not t then error("no thread matches " .. opts.query, 0) end
    end
    if not t then error("thread or query is required", 0) end
    if to == t.harness then to = nil end
    if not to then
        local mine = caller_thread_or_nil(ctx, opts.atuin, opts.claude_dir)
        if mine and mine.atuin_id == t.atuin_id then
            error("that is the conversation running in this pane: " .. Threads.thread_title(t), 0)
        end
    end
    return open_thread(ctx, t, to, opts)
end

-- threads with cwd's first, each part in its order, then cut to limit:
-- an old thread from cwd still comes before newer ones from elsewhere.
function Threads.here_first(threads, cwd, limit)
    local here, rest = {}, {}
    for _, t in ipairs(threads) do
        if t.cwd == cwd then
            here[#here + 1] = t
        else
            rest[#rest + 1] = t
        end
    end
    for _, t in ipairs(rest) do
        if limit and #here >= limit then break end
        here[#here + 1] = t
    end
    while limit and #here > limit do
        here[#here] = nil
    end
    return here
end

-- For the palette: the caller's folder's threads first, then the rest.
function Threads.recent_for_picker(ctx, search_path, limit)
    local atuin = atuin_path(search_path)
    return Threads.here_first(Threads.list_threads(atuin), core.caller_cwd(ctx), limit)
end

return Threads
