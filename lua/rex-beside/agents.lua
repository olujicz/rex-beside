-- rex-beside: the other coding agents running in Rex, where they work, and
-- whether they share the caller's git checkout. Read-only.
local core = require("rex-beside.core")
local Agents = core.module("agents")
local Viewer = core.module("viewer")
local Cowork = core.module("cowork")
local terminal = core.terminal

local agent_programs = {
    claude = true,
    codex = true,
    opencode = true,
    pi = true,
    gemini = true,
    aider = true,
    agy = true,
}

-- Program names an agent also runs as: OpenCode's npm package starts
-- .opencode.
local aliases = { [".opencode"] = "opencode" }

-- A process's program from Rex's process report: its argv0 without its
-- folder or a login "-".
local function program_name(p) return ((p.argv0 or p.name or ""):match("[^/]*$"):gsub("^%-", "")) end

-- The agent a process is by its program name, or nil.
local function named_agent(p)
    local name = program_name(p)
    name = aliases[name] or name
    return agent_programs[name] and name or nil
end

-- The agent a pane's foreground program is by its name, or nil.
function Agents.agent_name(process)
    local fg = process and process.foreground
    return fg and named_agent(fg) or nil
end

-- What each interpreter runs, and the agents written for it.
local runtimes = { node = "js", bun = "js", deno = "js", python = "py" }
local runtime_of_agent =
    { claude = "js", codex = "js", opencode = "js", pi = "js", gemini = "js", aider = "py" }
local extensions = { js = { js = true, mjs = true, cjs = true }, py = { py = true } }

-- Agents' packages, for npx @google/gemini-cli and for scripts in them.
local packages = {
    ["@anthropic-ai/claude-code"] = "claude",
    ["@openai/codex"] = "codex",
    ["opencode-ai"] = "opencode",
    ["@google/gemini-cli"] = "gemini",
    ["@mariozechner/pi-coding-agent"] = "pi",
    ["aider-chat"] = "aider",
}

-- Programs that run a package: alone (npx PKG) or with a word (npm exec PKG).
local runners = { npx = true, bunx = true, pnpx = true }
local runner_words = {
    npm = { exec = true },
    pnpm = { dlx = true, exec = true },
    yarn = { dlx = true },
    bun = { x = true },
}

local function base(word) return word:match("[^/]*$") end

-- The agent a package is, from its name with or without @VERSION.
local function package_agent(spec)
    local name = spec:match("^(.+)@[^@/]*$") or spec
    return packages[name] or (agent_programs[name] and name) or nil
end

-- The agent a runner at words[i] runs, or false when no runner is there.
local function runner_agent(words, i)
    local b = words[i] and base(words[i])
    local j = runners[b] and i + 1 or (runner_words[b] and runner_words[b][words[i + 1]] and i + 2)
    if not j then return false end
    while words[j] and words[j]:sub(1, 1) == "-" do
        j = j + 1
    end
    return words[j] and package_agent(words[j]) or nil
end

-- The agent a script is, run by an interpreter of runtime: one in an
-- agent's package, or one named after an agent written for that runtime,
-- maybe with its extension (gemini.js, not pi.py).
local function script_agent(script, runtime)
    for pkg, agent in pairs(packages) do
        if script:find("/node_modules/" .. pkg .. "/", 1, true) then return agent end
    end
    local name, ext = base(script):match("^(.+)%.(%w+)$")
    if ext and not extensions[runtime][ext] then return nil end
    name = name or base(script)
    return runtime_of_agent[name] == runtime and name or nil
end

-- The agent in a command line run by an interpreter (gemini is a node
-- script, aider a Python one) or a package runner (npx @google/gemini-cli).
-- Only the script counts, the first word after the interpreter's options,
-- not an argument to it (node server.js --theme codex).
function Agents.agent_in_args(args)
    local words = {}
    for word in (args or ""):gmatch("%S+") do
        words[#words + 1] = word
    end
    if not words[1] then return nil end
    local by_runner = runner_agent(words, 1)
    if by_runner ~= false then return by_runner end
    local runtime = runtimes[base(words[1]):gsub("[%d.]+$", ""):lower()]
    if not runtime then return nil end
    local i = 2
    while words[i] and words[i]:sub(1, 1) == "-" do
        -- python -m aider: the module is the script.
        if words[i] == "-m" and runtime == "py" then
            local m = words[i + 1]
            return m and runtime_of_agent[m] == "py" and m or nil
        end
        i = i + 1
    end
    if not words[i] then return nil end
    by_runner = runner_agent(words, i)
    if by_runner ~= false then return by_runner end
    return script_agent(words[i], runtime)
end

-- The programs whose command line pane_agent reads.
local interpreters = { node = true, bun = true, deno = true, python = true, npm = true, npx = true }

-- core.host_exec_ok, but nil when the program never ran (a remote host that
-- can't be reached, a Rex that can't run programs there): not known.
local function ask_host(ctx, argv, opts)
    local ran, ok, result = pcall(core.host_exec_ok, ctx, argv, opts)
    if ran then return ok, result end
end

-- The agent a process on the host of ctx is, also when an interpreter runs
-- it: Rex reports the interpreter then, so its command line is read with ps.
local function process_agent(p, ctx)
    local name = named_agent(p)
    if name or not p.pid then return name end
    local program = program_name(p):gsub("[%d.]+$", "")
    if not interpreters[program:lower()] then return nil end
    local ok, result = ask_host(ctx, { "/bin/ps", "-o", "args=", "-p", tostring(p.pid) })
    return ok and Agents.agent_in_args(result.stdout) or nil
end

-- The agent a pane runs and its process: the foreground program, else the
-- nearest program it runs under, so an agent running git still counts.
-- Rex lists those in the process report's ancestors, nearest first. The
-- processes run on the host of ctx, or here without one.
function Agents.pane_agent(process, ctx)
    if not process then return nil end
    local candidates = { process.foreground }
    for _, p in ipairs(process.ancestors or {}) do
        candidates[#candidates + 1] = p
    end
    for _, p in ipairs(candidates) do
        local name = process_agent(p, ctx)
        if name then return name, p end
    end
end

-- How another agent's checkout relates to the caller's; each is
-- { top, common } from git, or nil outside a repository.
function Agents.checkout_relation(mine, theirs)
    if not (mine and theirs) then return nil end
    if mine.top == theirs.top then return "SAME CHECKOUT" end
    if mine.common == theirs.common then return "same repo, own worktree" end
    return nil
end

-- { top, common, branch } for the checkout holding dir on the host of ctx
-- (here without one), or nil, with git from search_path.
-- The branch comes from its own call, which fails in a repository with no
-- commits yet: that checkout is still one.
function Agents.git_info(dir, search_path, ctx)
    local git = Viewer.git(search_path, ctx)
    local ok, result = ask_host(ctx, {
        git,
        "-C",
        dir,
        "rev-parse",
        "--path-format=absolute",
        "--show-toplevel",
        "--git-common-dir",
    }, { timeout = 5 })
    if not ok then return nil end
    -- From a remote host git's warnings come first in the same output.
    local top, common = ("\n" .. result.stdout):match("\n(/[^\n]*)\n(/[^\n]*)")
    if not top then return nil end
    local branch
    local named, head = ask_host(
        ctx,
        { git, "-C", dir, "symbolic-ref", "--short", "-q", "HEAD" },
        { timeout = 5 }
    )
    if named then
        branch = head.stdout:match("([^\n]+)\n*$")
    elseif head then
        branch = "HEAD" -- detached, as rev-parse --abbrev-ref says
    end
    return { top = top, common = common, branch = branch }
end

-- How long ago the RFC 3339 time at was, by the clock now, in its largest
-- whole unit ("5s", "2m", "3h", "1d"); "" without a time.
function Agents.since(at, now)
    local t = core.epoch(at)
    if not t then return "" end
    local secs = math.max(0, now - t)
    for _, unit in ipairs({ { 86400, "d" }, { 3600, "h" }, { 60, "m" } }) do
        if secs >= unit[1] then return math.floor(secs / unit[1]) .. unit[2] end
    end
    return secs .. "s"
end

-- A pane's state ("running" when its program reported none), how long it
-- has been in it, and its message on one line, cut to 60 characters.
local function pane_state(session_id, block_id)
    local state, msg, at = core.program_state(session_id, block_id)
    if not state then return "running", "", "" end
    return state, Agents.since(at, os.time()), core.one_line(msg, 60)
end

-- The other agent panes in every session, the ones sharing the caller's
-- checkout (cwd) first, with git from search_path, as { program, state,
-- session, folder, branch, relation, since, detail, session_id, block_id }
-- tables.
function Agents.agent_list(ctx, cwd, search_path)
    local cache = {}
    local function info(dir)
        if cache[dir] == nil then cache[dir] = Agents.git_info(dir, search_path, ctx) or false end
        return cache[dir] or nil
    end
    local mine = cwd and info(cwd)
    local rows = {}
    local sessions = rex.call("session.list", {})
    for _, session in ipairs(sessions and sessions.sessions or {}) do
        -- Another session's panes can only be read once attached; a session
        -- that refuses (or is going away) is skipped.
        pcall(rex.call, "session.attach", { session_id = session.session_id })
        local blocks = rex.call("session.list_blocks", { session_id = session.session_id })
        for _, block in ipairs(blocks and blocks.blocks or {}) do
            if block.block_id ~= ctx.block_id and block.creator_name == terminal then
                local process = core.terminal_call("process", session.session_id, block.block_id)
                local name, agent = Agents.pane_agent(process, ctx)
                if name then
                    local dir = (agent and agent.cwd)
                        or (process.foreground and process.foreground.cwd)
                        or ""
                    local theirs = dir ~= "" and info(dir) or nil
                    local state, since, detail = pane_state(session.session_id, block.block_id)
                    rows[#rows + 1] = {
                        program = name,
                        state = state,
                        since = since,
                        detail = detail,
                        session = session.label or session.session_id,
                        folder = core.home_short(dir),
                        branch = theirs and theirs.branch or "",
                        relation = Agents.checkout_relation(mine, theirs) or "",
                        session_id = session.session_id,
                        block_id = block.block_id,
                    }
                end
            end
        end
    end
    table.sort(rows, function(a, b)
        local sa, sb = a.relation == "SAME CHECKOUT", b.relation == "SAME CHECKOUT"
        if sa ~= sb then return sa end
        if a.session ~= b.session then return a.session < b.session end
        if a.folder ~= b.folder then return a.folder < b.folder end
        return a.block_id < b.block_id
    end)
    return rows
end

-- The same as report lines "program TAB state TAB session TAB folder TAB
-- branch TAB relation TAB since TAB detail". New columns go last, so
-- scripts reading the first ones keep working.
function Agents.agents(ctx, cwd, search_path)
    local lines = {}
    for i, a in ipairs(Agents.agent_list(ctx, cwd, search_path)) do
        lines[i] = table.concat({
            a.program,
            a.state,
            a.session,
            a.folder,
            a.branch,
            a.relation,
            a.since,
            a.detail,
        }, "\t")
    end
    return table.concat(lines, "\n")
end

local peek_lines = 20

-- The last lines (peek_lines) of another agent's screen, without its
-- blank end. target is a row number of the agents report (with the same
-- cwd) or an agent pane's block ID. Only reads: never writes to the pane
-- or focuses it. Returns the text, or nil and a message when target names
-- no agent.
function Agents.agents_peek(ctx, cwd, search_path, target)
    local rows = Agents.agent_list(ctx, cwd, search_path)
    local row = tostring(target):match("^%d+$") and rows[tonumber(target)]
    if not row then
        for _, r in ipairs(rows) do
            if r.block_id == target then row = r end
        end
    end
    if not row then
        return nil, ("no agent %s in beside agents (%d listed)"):format(tostring(target), #rows)
    end
    -- The text's lines without its blank end.
    local function lines_of(text)
        local lines = {}
        for line in (text .. "\n"):gmatch("([^\n]*)\n") do
            lines[#lines + 1] = line
        end
        while #lines > 0 and lines[#lines]:match("^%s*$") do
            lines[#lines] = nil
        end
        return lines
    end
    -- Enough when the read holds more than peek_lines lines: its first
    -- may be the end of a line cut off.
    local function read(live)
        local text = Cowork.screen_text(
            { session_id = row.session_id },
            row.block_id,
            function(t) return #lines_of(t) > peek_lines end,
            nil,
            live
        )
        return lines_of(text or "")
    end
    -- The live screen is less to read; a small or nearly empty one needs
    -- lines from the scrollback too.
    local lines = read(true)
    if #lines < peek_lines then lines = read(false) end
    local first = math.max(1, #lines - peek_lines + 1)
    return table.concat(lines, "\n", first)
end

return Agents
