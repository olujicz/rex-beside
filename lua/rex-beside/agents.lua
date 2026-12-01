-- rex-beside: the other coding agents running in Rex, where they work, and
-- whether they share the caller's git checkout. Read-only.
local core = require("rex-beside.core")
local Agents = core.module("agents")
local Viewer = core.module("viewer")
local Cowork = core.module("cowork")
local exec_ok, terminal = core.exec_ok, core.terminal

local agent_programs =
    { claude = true, codex = true, opencode = true, pi = true, gemini = true, aider = true }

-- The agent a pane runs, from its terminal's process report: the
-- foreground program's argv0 without its folder or a login "-".
local function program_name(fg) return ((fg.argv0 or fg.name or ""):match("[^/]*$"):gsub("^%-", "")) end

function Agents.agent_name(process)
    local fg = process and process.foreground
    if not fg then return nil end
    local name = program_name(fg)
    return agent_programs[name] and name or nil
end

-- The agent in a command line run by an interpreter (gemini is a node
-- script, aider a Python one): a later word whose file name, without an
-- extension such as .js, is an agent's.
function Agents.agent_in_args(args)
    local first = true
    for word in (args or ""):gmatch("%S+") do
        local name = word:match("[^/]*$"):gsub("%.%w+$", "")
        if not first and agent_programs[name] then return name end
        first = false
    end
    return nil
end

local interpreters = { node = true, bun = true, deno = true, python = true, ruby = true }

-- The agent a pane runs, also when an interpreter runs it: Rex reports
-- the interpreter then, so its command line is read with ps.
function Agents.pane_agent(process)
    local name = Agents.agent_name(process)
    local fg = process and process.foreground
    if name or not (fg and fg.pid) then return name end
    local program = program_name(fg):gsub("[%d.]+$", "")
    if not interpreters[program:lower()] then return nil end
    local ok, result = exec_ok({ "/bin/ps", "-o", "args=", "-p", tostring(fg.pid) })
    return ok and Agents.agent_in_args(result.stdout) or nil
end

-- How another agent's checkout relates to the caller's; each is
-- { top, common } from git, or nil outside a repository.
function Agents.checkout_relation(mine, theirs)
    if not (mine and theirs) then return nil end
    if mine.top == theirs.top then return "SAME CHECKOUT" end
    if mine.common == theirs.common then return "same repo, own worktree" end
    return nil
end

-- { top, common, branch } for the checkout holding dir, or nil, with git
-- from search_path.
-- The branch comes from its own call, which fails in a repository with no
-- commits yet: that checkout is still one.
function Agents.git_info(dir, search_path)
    local git = Viewer.git(search_path)
    local ok, result = exec_ok({
        git,
        "-C",
        dir,
        "rev-parse",
        "--path-format=absolute",
        "--show-toplevel",
        "--git-common-dir",
    }, { timeout = 5 })
    if not ok then return nil end
    local top, common = result.stdout:match("^([^\n]*)\n([^\n]*)")
    if not top then return nil end
    local branch
    local named, head = exec_ok({ git, "-C", dir, "symbolic-ref", "--short", "-q", "HEAD" }, {
        timeout = 5,
    })
    if named then
        branch = head.stdout:match("^([^\n]+)")
    else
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
        if cache[dir] == nil then cache[dir] = Agents.git_info(dir, search_path) or false end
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
                local name = Agents.pane_agent(process)
                if name then
                    local dir = (process and process.foreground and process.foreground.cwd) or ""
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
    local text = Cowork.screen_text({ session_id = row.session_id }, row.block_id) or ""
    local lines = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        lines[#lines + 1] = line
    end
    while #lines > 0 and lines[#lines]:match("^%s*$") do
        lines[#lines] = nil
    end
    local first = math.max(1, #lines - peek_lines + 1)
    return table.concat(lines, "\n", first)
end

return Agents
