-- rex-beside: reviews. The user reads the caller's changes in a review tool
-- beside it and writes comments; the caller gets them back in one format,
-- whichever tool was used.
local core = require("rex-beside.core")
local I = core.I

-- ---- The result every tool's comments are turned into ---------------------

local function optional(v, kind)
    if type(v) == kind then return v end
    return nil
end

-- A decoded result (a review tool's output, or a custom tool's JSON),
-- checked and normalized: status, reviewed_files?, files?, comments, each
-- { path?, start_line?, end_line?, side?, type?, body, resolved? }. Returns
-- nil and why when it isn't one.
function I.check_review_result(t)
    if type(t) ~= "table" then return nil, "not a JSON object" end
    if t.status ~= "ok" and t.status ~= "nothing_reviewed" then
        return nil, "status must be ok or nothing_reviewed"
    end
    if type(t.comments) ~= "table" then return nil, "comments must be a list" end
    local comments = {}
    for i, c in ipairs(t.comments) do
        if type(c) ~= "table" or type(c.body) ~= "string" then
            return nil, ("comment %d has no body"):format(i)
        end
        comments[i] = {
            path = optional(c.path, "string"),
            start_line = optional(c.start_line, "number"),
            end_line = optional(c.end_line, "number"),
            side = optional(c.side, "string"),
            type = optional(c.type, "string"),
            body = c.body,
            resolved = c.resolved == true or nil,
        }
    end
    return {
        status = t.status,
        reviewed_files = optional(t.reviewed_files, "number"),
        files = optional(t.files, "number"),
        comments = comments,
    }
end

-- Review comments first, then by path; in a path, file comments before
-- line comments, then by line.
local function comment_before(a, b)
    if (a.path == nil) ~= (b.path == nil) then return a.path == nil end
    if a.path ~= b.path then return (a.path or "") < (b.path or "") end
    if (a.start_line == nil) ~= (b.start_line == nil) then return a.start_line == nil end
    return (a.start_line or 0) < (b.start_line or 0)
end

local function sorted_comments(result)
    local list = {}
    for i, c in ipairs(result.comments) do
        list[i] = c
    end
    table.sort(list, comment_before)
    return list
end

-- The first line of a comment: where it is, its side and its type.
local function comment_heading(c)
    local where
    if not c.path then
        where = "(review)"
    elseif not c.start_line then
        where = "(file) " .. c.path
    elseif c.end_line and c.end_line ~= c.start_line then
        where = ("%s:%d-%d"):format(c.path, c.start_line, c.end_line)
    else
        where = ("%s:%d"):format(c.path, c.start_line)
    end
    if c.start_line and c.side then where = where .. " (" .. c.side .. ")" end
    if c.type and c.type ~= "none" then where = where .. " [" .. c.type .. "]" end
    return where
end

local function plural(n, word)
    if n == 0 then return "no " .. word .. "s" end
    return ("%d %s%s"):format(n, word, n == 1 and "" or "s")
end

-- The plain text an agent reads: a summary line, then each comment.
function I.format_review(result)
    if result.status == "nothing_reviewed" then
        return "Nothing reviewed: the review was closed without comments or reviewed files.\n"
    end
    local n = #result.comments
    local summary = plural(n, "comment") .. "."
    if result.reviewed_files and result.files then
        summary = ("Reviewed %d of %d files, %s"):format(
            result.reviewed_files,
            result.files,
            summary
        )
    else
        summary = summary:sub(1, 1):upper() .. summary:sub(2)
    end
    local parts = { summary .. "\n" }
    for _, c in ipairs(sorted_comments(result)) do
        parts[#parts + 1] = "\n" .. comment_heading(c) .. "\n" .. c.body .. "\n"
    end
    return table.concat(parts)
end

-- The --json text: the normalized result, with comments always an array
-- (an empty Lua table would encode as an object).
function I.review_json(result)
    local function field(v) return v == nil and "null" or rex.json.encode(v) end
    local list = sorted_comments(result)
    return ('{"status":%s,"reviewed_files":%s,"files":%s,"comments":%s}'):format(
        field(result.status),
        field(result.reviewed_files),
        field(result.files),
        #list > 0 and rex.json.encode(list) or "[]"
    )
end

-- ---- Review tools -----------------------------------------------------------
-- A tool is a table: name, program, open (argv with a {scope} element),
-- scopes (scope -> args that replace {scope}; {revset} in them is filled
-- in), snapshot(repo, run) -> what exists before the pane opens, and
-- result(repo, record, run, all) -> a checked result, or nil and why.
-- run(argv) runs a program in the repo: ok, stdout, stderr.

local scope_names = { worktree = true, staged = true, commits = true }

-- The review's tuicr session: the newest one updated since the review
-- opened, for its scope. A session with nothing in it is deleted when
-- tuicr quits, so none means nothing was reviewed.
function I.tuicr_session(rows, record)
    local segment = record.scope == "commits" and "/commits/" or "/staged-and-unstaged/"
    local best, best_updated
    for _, row in ipairs(rows or {}) do
        if
            type(row) == "table"
            and type(row.slug) == "string"
            and type(row.updated_at) == "string"
            and row.slug:find(segment, 1, true)
        then
            local updated = row.updated_at:sub(1, 19)
            if updated >= (record.opened_at or "") and (not best or updated > best_updated) then
                best, best_updated = row, updated
            end
        end
    end
    return best
end

local not_object = "tuicr printed a comment that isn't a JSON object"

-- tuicr's session row and its comments as a result. Comments that were
-- there before the review opened (record.before) are left out unless all.
-- Returns nil and why when a comment isn't an object.
function I.tuicr_result(row, comments, record, all)
    if not row then return I.check_review_result({ status = "nothing_reviewed", comments = {} }) end
    local before = (record.before or {})[row.slug] or {}
    local list = {}
    for _, c in ipairs(comments or {}) do
        if type(c) ~= "table" then return nil, not_object end
        if all or not before[c.id] then
            list[#list + 1] = {
                path = c.path,
                start_line = c.start_line,
                end_line = c.end_line,
                side = c.side,
                type = c.comment_type,
                body = c.content,
            }
        end
    end
    return I.check_review_result({
        status = "ok",
        reviewed_files = row.reviewed_count,
        files = row.file_count,
        comments = list,
    })
end

local function decode(text)
    local ok, value = pcall(rex.json.decode, text or "")
    if ok then return value end
end

local tuicr = {
    name = "tuicr",
    program = "tuicr",
    open = { "tuicr", "--no-update-check", "{scope}" },
    scopes = { worktree = { "-w" }, commits = { "-r", "{revset}" } },
}

-- Every session's comment ids, so comments from an earlier review of the
-- same scope (tuicr reuses its session) aren't handed back again.
-- Only the sessions this review could reuse are read: its scope's, and for
-- uncommitted changes the one for HEAD. Returns nil and why when tuicr
-- can't say, so the review doesn't open and hand old comments back as new.
function tuicr.snapshot(self, repo, run, record)
    local ok, out, err = run({ self.path, "review", "list", "--repo", repo })
    if not ok then return nil, err end
    local rows = decode(out)
    if type(rows) ~= "table" then return nil, "tuicr review list printed no JSON" end
    local segment = record.scope == "commits" and "/commits/" or "/staged-and-unstaged/"
    local head = record.scope ~= "commits" and record.head and record.head:sub(1, 7)
    local before = {}
    for _, row in ipairs(rows) do
        local slug = type(row) == "table" and row.slug
        if
            type(slug) == "string"
            and slug:find(segment, 1, true)
            and (not head or slug:sub(-#head - 1) == "/" .. head)
        then
            local got, text, why =
                run({ self.path, "review", "comments", "--repo", repo, "--session", slug })
            if not got then return nil, why end
            local comments = decode(text)
            if type(comments) ~= "table" then
                return nil, "tuicr review comments printed no JSON"
            end
            local ids = {}
            for _, c in ipairs(comments) do
                if type(c) ~= "table" then return nil, not_object end
                if c.id then ids[c.id] = true end
            end
            before[slug] = ids
        end
    end
    return before
end

function tuicr.result(self, repo, record, run, all)
    local ok, out, err = run({ self.path, "review", "list", "--repo", repo })
    if not ok then return nil, err end
    local rows = decode(out)
    if type(rows) ~= "table" then return nil, "tuicr review list printed no JSON" end
    local row = I.tuicr_session(rows, record)
    if not row then return I.tuicr_result(nil, nil, record, all) end
    local got, text, why =
        run({ self.path, "review", "comments", "--repo", repo, "--session", row.slug })
    if not got then return nil, why end
    local comments = decode(text)
    if type(comments) ~= "table" then return nil, "tuicr review comments printed no JSON" end
    return I.tuicr_result(row, comments, record, all)
end

I.review_tools = { tuicr }

-- A custom tool from setup{ review_tool = { open, comments, scopes, name? } }:
-- argv lists only, so setup never runs anything. Returns the tool, or nil
-- and why.
function I.custom_review_tool(t)
    if type(t) ~= "table" then return nil, "review_tool must be a table" end
    if
        not (
            I.is_string_list(t.open)
            and I.is_string_list(t.comments)
            and type(t.scopes) == "table"
        )
    then
        return nil, "review_tool needs open, comments and scopes"
    end
    for scope, args in pairs(t.scopes) do
        if not scope_names[scope] or not I.is_string_list(args) then
            return nil,
                "review_tool scopes must map worktree, staged or commits to lists of strings"
        end
    end
    if t.name ~= nil and type(t.name) ~= "string" then
        return nil, "review_tool name must be a string"
    end
    return {
        name = t.name or t.open[1]:match("[^/]+$"),
        program = t.open[1],
        open = t.open,
        comments = t.comments,
        scopes = t.scopes,
        custom = t,
        snapshot = function() return {} end,
        result = function(self, repo, _, run)
            local argv = {}
            for i, a in ipairs(self.comments) do
                argv[i] = (a:gsub("{repo}", function() return repo end))
            end
            local ok, out, err = run(argv)
            if not ok then return nil, err end
            local decoded = decode(out)
            if decoded == nil then return nil, self.name .. " printed no JSON" end
            return I.check_review_result(decoded)
        end,
    }
end

-- The tool to use, with path set to its program: setup's review_tool (a
-- built-in's name or a custom table), else the first built-in installed.
-- find(name) returns a path or nil.
function I.resolve_review_tool(configured, find)
    local function located(tool)
        local copy = {}
        for k, v in pairs(tool) do
            copy[k] = v
        end
        local program = tool.program
        copy.path = program:find("/", 1, true) and program or find(program)
        if not copy.path then error("review tool not found: " .. program, 0) end
        return copy
    end
    if type(configured) == "table" then
        local tool, why = I.custom_review_tool(configured.custom or configured)
        if not tool then error(why, 0) end
        return located(tool)
    end
    if configured then
        for _, tool in ipairs(I.review_tools) do
            if tool.name == configured then return located(tool) end
        end
        error("unknown review tool: " .. tostring(configured), 0)
    end
    for _, tool in ipairs(I.review_tools) do
        if find(tool.program) then return located(tool) end
    end
    error("no review tool found; install tuicr (brew install tuicr) or set review_tool", 0)
end

-- The pane's argv for a scope: open with its program's path, and the
-- scope's args (revset filled in) in place of {scope}.
function I.review_open_argv(tool, scope, revset)
    local args = tool.scopes[scope]
    if not args then error(("%s can't review %s changes"):format(tool.name, scope), 0) end
    if scope == "commits" and (not revset or revset == "") then
        error("--commits needs a revset", 0)
    end
    local argv = { tool.path }
    for i = 2, #tool.open do
        if tool.open[i] == "{scope}" then
            for _, a in ipairs(args) do
                argv[#argv + 1] = (a:gsub("{revset}", function() return revset end))
            end
        else
            argv[#argv + 1] = tool.open[i]
        end
    end
    return argv
end

-- ---- Opening a review and reading it back ---------------------------------

local exec_ok = core.exec_ok

-- The git repository cwd is in: its root and HEAD. Raises when it isn't in
-- one.
local function repo_of(cwd)
    local ok, root = exec_ok({ "/usr/bin/git", "-C", cwd, "rev-parse", "--show-toplevel" })
    if not ok then error(cwd .. " is not in a git repository", 0) end
    local dir = root.stdout:gsub("\n$", "")
    local has_head, head = exec_ok({ "/usr/bin/git", "-C", dir, "rev-parse", "HEAD" })
    return dir, has_head and head.stdout:gsub("\n$", "") or nil
end

-- A runner for a tool's commands: in the repo, on the caller's PATH.
local function runner(repo, search_path)
    return function(argv)
        local env = search_path and { PATH = search_path } or nil
        local result = rex.exec(argv, { cwd = repo, env = env, timeout = 30 })
        if not result then return false, "", argv[1] .. " didn't run" end
        local err = (result.stderr or ""):gsub("%s+$", "")
        if err == "" then err = argv[1] .. " exited " .. tostring(result.code) end
        return result.ok, result.stdout, err
    end
end

-- Opens a review of the caller's changes beside it. args: scope?
-- (worktree, staged or commits; default worktree), revset?, cwd?,
-- search_path?, focus? ("0" keeps focus here), place?. Returns { block_id,
-- tool, note? }.
function I.open_review(ctx, args)
    I.require_local(ctx)
    local cwd = args.cwd or I.caller_cwd(ctx)
    local repo, head = repo_of(cwd)
    local scope = args.scope or "worktree"
    if not scope_names[scope] then error("scope must be worktree, staged or commits", 0) end
    local tool = I.resolve_review_tool(
        (core.M.config or {}).review_tool,
        function(name) return I.find_executable(name, args.search_path) end
    )
    local argv = I.review_open_argv(tool, scope, args.revset)
    local record = {
        tool = tool.custom or tool.name,
        repo = repo,
        scope = scope,
        revset = args.revset,
        head = head,
        opened_at = os.date("!%Y-%m-%dT%H:%M:%S"),
    }
    local before, why = tool:snapshot(repo, runner(repo, args.search_path), record)
    if not before then error(("couldn't read %s's sessions: %s"):format(tool.name, why), 0) end
    record.before = before
    local block_id, note = I.open_beside(ctx, {
        label = "review",
        argv = argv,
        cwd = repo,
        focus = args.focus ~= "0",
        place = args.place,
        wrap = true,
        detail = ("Reviewing %s changes with %s"):format(scope, tool.name),
        fields = { review = record },
    })
    -- Records of earlier reviews of this repo whose pane is gone go; a
    -- review still open (in another tab) keeps its record.
    local st = I.tab_state(ctx)
    local kept = {}
    for _, e in ipairs(st.entries) do
        local old = e.session_id == ctx.session_id
            and e.block_id ~= block_id
            and not st.blocks[e.block_id]
            and type(e.review) == "table"
            and e.review.repo == repo
        if not old then kept[#kept + 1] = e end
    end
    I.write_state(kept)
    return { block_id = block_id, tool = tool.name, note = note }
end

-- True while the review pane's tool still runs.
local function review_running(ctx, block_id)
    local process = I.terminal_call("process", ctx.session_id, block_id)
    return process ~= nil and process.child ~= nil
end

-- The comments of the review rex-beside last opened for the caller's repo.
-- args: cwd?, search_path?, all? ("1": comments from earlier reviews too),
-- if_closed? ("1": while the review is open, return { open, block_id }
-- instead). Returns { text, json, status }; raises when they can't be read.
function I.review_comments(ctx, args)
    I.require_local(ctx)
    I.require_pane(ctx)
    -- The caller's repository only matters when no block names the review.
    local repo = args.block == nil and repo_of(args.cwd or I.caller_cwd(ctx)) or nil
    -- The review in args.block, else the newest of this repo's.
    local record, block_id
    for _, e in ipairs(I.read_state()) do
        if
            e.session_id == ctx.session_id
            and type(e.review) == "table"
            and (args.block == nil or e.block_id == args.block)
            and (args.block ~= nil or e.review.repo == repo)
        then
            record, block_id = e.review, e.block_id
        end
    end
    if not record then
        if args.block then error("no review that rex-beside opened in " .. args.block, 0) end
        error("no review that rex-beside opened for " .. repo, 0)
    end
    -- Comments are read from the review's own repository.
    repo = record.repo or repo or repo_of(args.cwd or I.caller_cwd(ctx))
    if core.truthy(args.if_closed) and review_running(ctx, block_id) then
        return { open = true, block_id = block_id }
    end
    local tool = I.resolve_review_tool(
        record.tool,
        function(name) return I.find_executable(name, args.search_path) end
    )
    -- A tool that failed leaves its pane open with the error (Rex keeps a
    -- failed pane): the user never saw a review, so there is no answer.
    if I.program_state(ctx.session_id, block_id) == "error" then
        error(("%s exited with an error; see the review pane"):format(tool.name), 0)
    end
    local result, why =
        tool:result(repo, record, runner(repo, args.search_path), core.truthy(args.all))
    if not result then
        error(("couldn't read the review comments from %s: %s"):format(tool.name, why), 0)
    end
    return { text = I.format_review(result), json = I.review_json(result), status = result.status }
end
