-- rex-beside: the other coding agents running in Rex, where they work, and
-- whether they share the caller's git checkout. Read-only.
local core = require("rex-beside.core")
local Agents = core.module("agents")
local Viewer = core.module("viewer")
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

local function pane_state(session_id, block_id)
    return (core.program_state(session_id, block_id)) or "running"
end

-- The other agent panes in every session, the ones sharing the caller's
-- checkout (cwd) first, with git from search_path, as { program, state,
-- session, folder, branch, relation, session_id, block_id } tables.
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
                    rows[#rows + 1] = {
                        program = name,
                        state = pane_state(session.session_id, block.block_id),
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
        return a.folder < b.folder
    end)
    return rows
end

-- The same as report lines
-- "program TAB state TAB session TAB folder TAB branch TAB relation".
function Agents.agents(ctx, cwd, search_path)
    local lines = {}
    for i, a in ipairs(Agents.agent_list(ctx, cwd, search_path)) do
        lines[i] =
            table.concat({ a.program, a.state, a.session, a.folder, a.branch, a.relation }, "\t")
    end
    return table.concat(lines, "\n")
end

return Agents
