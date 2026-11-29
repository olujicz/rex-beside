-- rex-beside: the other coding agents running in Rex, where they work, and
-- whether they share the caller's git checkout. Read-only.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local exec_ok, terminal = core.exec_ok, core.terminal

local agent_programs =
    { claude = true, codex = true, opencode = true, pi = true, gemini = true, aider = true }

-- The agent a pane runs, from its terminal's process report: the
-- foreground program's argv0 without its folder or a login "-".
function I.agent_name(process)
    local fg = process and process.foreground
    if not fg then return nil end
    local name = (fg.argv0 or fg.name or ""):match("[^/]*$"):gsub("^%-", "")
    return agent_programs[name] and name or nil
end

-- The agent in a command line run by an interpreter (gemini is a node
-- script, aider a Python one): a later word whose file name, without an
-- extension such as .js, is an agent's.
function I.agent_in_args(args)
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
local function pane_agent(process)
    local name = I.agent_name(process)
    local fg = process and process.foreground
    if name or not (fg and fg.pid) then return name end
    local program = (fg.argv0 or fg.name or ""):match("[^/]*$"):gsub("^%-", ""):gsub("[%d.]+$", "")
    if not interpreters[program:lower()] then return nil end
    local ok, result = exec_ok({ "/bin/ps", "-o", "args=", "-p", tostring(fg.pid) })
    return ok and I.agent_in_args(result.stdout) or nil
end

-- How another agent's checkout relates to the caller's; each is
-- { top, common } from git, or nil outside a repository.
function I.checkout_relation(mine, theirs)
    if not (mine and theirs) then return nil end
    if mine.top == theirs.top then return "SAME CHECKOUT" end
    if mine.common == theirs.common then return "same repo, own worktree" end
    return nil
end

-- { top, common, branch } for the checkout holding dir, or nil.
local function git_info(dir)
    local ok, result = exec_ok({
        "git",
        "-C",
        dir,
        "rev-parse",
        "--path-format=absolute",
        "--show-toplevel",
        "--git-common-dir",
        "--abbrev-ref",
        "HEAD",
    }, { timeout = 5, env = { PATH = "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin" } })
    if not ok then return nil end
    local top, common, branch = result.stdout:match("^([^\n]*)\n([^\n]*)\n([^\n]*)")
    if not top then return nil end
    return { top = top, common = common, branch = branch }
end

local function home_short(path)
    local home = os.getenv("HOME")
    if home and home ~= "" and (path == home or path:sub(1, #home + 1) == home .. "/") then
        return "~" .. path:sub(#home + 1)
    end
    return path
end

local function pane_state(session_id, block_id)
    local status = rex.call(
        terminal .. ".program_status",
        { session_id = session_id, block_id = block_id, args = {} }
    )
    for _, record in ipairs(status and status.records or {}) do
        if record.id == nil and record.state then return record.state end
    end
    return "running"
end

-- The other agent panes in every session, as report lines
-- "program TAB state TAB session TAB folder TAB branch TAB relation",
-- the ones sharing the caller's checkout (cwd) first.
function I.agents(ctx, cwd)
    local cache = {}
    local function info(dir)
        if cache[dir] == nil then cache[dir] = git_info(dir) or false end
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
                local process = rex.call(
                    terminal .. ".process",
                    { session_id = session.session_id, block_id = block.block_id, args = {} }
                )
                local name = pane_agent(process)
                if name then
                    local dir = (process and process.foreground and process.foreground.cwd) or ""
                    local theirs = dir ~= "" and info(dir) or nil
                    rows[#rows + 1] = {
                        name,
                        pane_state(session.session_id, block.block_id),
                        session.label or session.session_id,
                        home_short(dir),
                        theirs and theirs.branch or "",
                        I.checkout_relation(mine, theirs) or "",
                    }
                end
            end
        end
    end
    table.sort(rows, function(a, b)
        local sa, sb = a[6] == "SAME CHECKOUT", b[6] == "SAME CHECKOUT"
        if sa ~= sb then return sa end
        if a[3] ~= b[3] then return a[3] < b[3] end
        return a[4] < b[4]
    end)
    local lines = {}
    for i, row in ipairs(rows) do
        lines[i] = table.concat(row, "\t")
    end
    return table.concat(lines, "\n")
end

return M
