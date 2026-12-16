-- rex-beside: reviews. The user reads the caller's changes in a review tool
-- beside it and writes comments; the caller gets them back in one format,
-- whichever tool was used.
local core = require("rex-beside.core")
local Review = core.module("review")
local News = core.module("news")
local Panes = core.module("panes")
local State = core.module("state")
local Viewer = core.module("viewer")

-- ---- The result every tool's comments are turned into ---------------------

local function optional(v, kind)
    if type(v) == kind then return v end
    return nil
end

-- A review's verdict, as leaf sends it.
local verdicts = {
    approved = "approved",
    approved_with_notes = "approved with notes",
    changes_requested = "changes requested",
}

-- A decoded result (a review tool's output, or a custom tool's JSON),
-- checked and normalized: status, reviewed_files?, files?, verdict?
-- (approved, approved_with_notes or changes_requested), review? (the
-- whole review as Markdown, which holds every comment), comments, each
-- { path?, start_line?, end_line?, side?, type?, body, resolved? }. Returns
-- nil and why when it isn't one.
function Review.check_review_result(t)
    if type(t) ~= "table" then return nil, "not a JSON object" end
    if t.status ~= "ok" and t.status ~= "nothing_reviewed" then
        return nil, "status must be ok or nothing_reviewed"
    end
    if type(t.comments) ~= "table" then return nil, "comments must be a list" end
    if t.verdict ~= nil and not verdicts[t.verdict] then
        return nil, "verdict must be approved, approved_with_notes or changes_requested"
    end
    if t.review ~= nil and type(t.review) ~= "string" then return nil, "review must be a string" end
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
        verdict = t.verdict,
        review = t.review,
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

-- The plain text an agent reads: a summary line, then each comment, or,
-- with a verdict and the review's own text, the verdict, then that text.
function Review.format_review(result)
    if result.status == "nothing_reviewed" then
        return "Nothing reviewed: the review was closed without comments or reviewed files.\n"
    end
    if result.verdict and result.review then
        local text = result.review:gsub("%s+$", "")
        return ("Verdict: %s.\n\n%s\n"):format(verdicts[result.verdict], text)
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
function Review.review_json(result)
    local function field(v) return v == nil and "null" or rex.json.encode(v) end
    local list = sorted_comments(result)
    return ('{"status":%s,"reviewed_files":%s,"files":%s,"verdict":%s,"review":%s,"comments":%s}'):format(
        field(result.status),
        field(result.reviewed_files),
        field(result.files),
        field(result.verdict),
        field(result.review),
        #list > 0 and rex.json.encode(list) or "[]"
    )
end

-- ---- Review tools -----------------------------------------------------------
-- A tool is a table: name, program, open (argv with a {scope} element),
-- scopes (scope -> args that replace {scope}; {revset} and {base} in them
-- are filled in), and result(repo, record, run, all) -> a checked result,
-- or nil and why. Scopes: worktree, staged, commits (a revset), branch
-- (the working tree against the branch's merge base) and base (branch,
-- against a base the caller names). Optional: usable(path, probe) ->
-- whether the program found is the right one, before_open(repo, run) ->
-- fields to add to the review's record before the pane opens, and
-- open_argv(argv, record) -> the pane's argv in place of argv.
-- run(argv) runs a program in the repo: ok, stdout, stderr.

local scope_names = { worktree = true, staged = true, commits = true, branch = true }
local tool_scope_names =
    { worktree = true, staged = true, commits = true, branch = true, base = true }

-- An ISO 8601 time (see core.epoch) as UTC "YYYY-MM-DDTHH:MM:SS", which
-- compares as a string; nil when it isn't one.
function Review.utc_stamp(s)
    local t = core.epoch(s)
    return t and os.date("!%Y-%m-%dT%H:%M:%S", t)
end

-- The review's tuicr session: the newest one updated since the review
-- opened, for its scope. A session with nothing in it is deleted when
-- tuicr quits, so none means nothing was reviewed.
function Review.tuicr_session(rows, record)
    local segment = record.scope == "commits" and "/commits/" or "/staged-and-unstaged/"
    local best, best_updated
    for _, row in ipairs(rows or {}) do
        if
            type(row) == "table"
            and type(row.slug) == "string"
            and Review.utc_stamp(row.updated_at)
            and row.slug:find(segment, 1, true)
        then
            local updated = Review.utc_stamp(row.updated_at)
            if updated >= (record.opened_at or "") and (not best or updated > best_updated) then
                best, best_updated = row, updated
            end
        end
    end
    return best
end

local not_object = "tuicr printed a comment that isn't a JSON object"

-- tuicr's session row and its comments as a result. tuicr reuses a
-- session for the same changes, so comments written before the review
-- opened (created_at, UTC, before record.opened_at) are left out unless
-- all. Returns nil and why when a comment isn't an object.
function Review.tuicr_result(row, comments, record, all)
    if not row then
        return Review.check_review_result({ status = "nothing_reviewed", comments = {} })
    end
    local opened = record.opened_at or ""
    local list = {}
    for _, c in ipairs(comments or {}) do
        if type(c) ~= "table" then return nil, not_object end
        local created = Review.utc_stamp(c.created_at) or opened
        if all or created >= opened then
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
    return Review.check_review_result({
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

function tuicr.result(self, repo, record, run, all)
    local ok, out, err = run({ self.path, "review", "list", "--repo", repo })
    if not ok then return nil, err end
    local rows = decode(out)
    if type(rows) ~= "table" then return nil, "tuicr review list printed no JSON" end
    local row = Review.tuicr_session(rows, record)
    if not row then return Review.tuicr_result(nil, nil, record, all) end
    local got, text, why =
        run({ self.path, "review", "comments", "--repo", repo, "--session", row.slug })
    if not got then return nil, why end
    local comments = decode(text)
    if type(comments) ~= "table" then return nil, "tuicr review comments printed no JSON" end
    return Review.tuicr_result(row, comments, record, all)
end

-- leaf (leaf.dipxsy.app) keeps diff comments in its own store, each under
-- its diff's key: "diff:git:ROOT:" then "working", "staged",
-- "range:REVSET" or "branch:BASE", ROOT being the repository's resolved
-- path (a Jujutsu repository's too). Comment ids only grow, so a review's
-- own comments are those after the newest id when it opened.
--
-- A leaf with leaf review (0.16 and later) opens the review there instead
-- of in leaf diff: the user also notes whole files and the whole change,
-- and sends it with a verdict, which leaf writes to the record's
-- result_file as {"outcome":"sent","verdict","text"} or
-- {"outcome":"closed"}.

-- The end of the key leaf saves a review's comments under, and whether it
-- is only the start of it: leaf names the base a branch review resolved to.
function Review.leaf_key_tail(record)
    if record.scope == "staged" then return "staged" end
    if record.scope == "commits" then return "range:" .. tostring(record.revset) end
    if record.scope == "branch" then return "branch:", true end
    return "working"
end

-- leaf review's verdicts as beside's.
local leaf_verdicts = {
    approve = "approved",
    approve_with_notes = "approved_with_notes",
    request_changes = "changes_requested",
}

-- What leaf review wrote to the result file, decoded, as fields for the
-- result: verdict and review when it was sent, none when it was closed
-- without a verdict or wrote nothing (the pane closed first). Returns nil
-- and why when it isn't leaf's result.
function Review.leaf_outcome(outcome)
    if outcome == nil then return {} end
    if type(outcome) ~= "table" then return nil, "leaf's review result isn't a JSON object" end
    if outcome.outcome == "closed" then return {} end
    local verdict = leaf_verdicts[outcome.verdict]
    if outcome.outcome ~= "sent" or not verdict or type(outcome.text) ~= "string" then
        return nil, "leaf's review result has no verdict"
    end
    return { verdict = verdict, review = outcome.text }
end

-- The newest comment id in leaf comments --json, or 0.
function Review.leaf_last_id(comments)
    local last = 0
    for _, c in ipairs(type(comments) == "table" and comments or {}) do
        if type(c) == "table" and type(c.id) == "number" and c.id > last then last = c.id end
    end
    return last
end

-- leaf's comments on the review's diff as a result. roots: the
-- repository's paths, as git prints it and resolved. Comments up to
-- record.leaf_last_id were written before the review opened and are left
-- out unless all; when that id is "unknown", only all gives comments. leaf
-- counts no reviewed files, and closing it without a comment is a review
-- with no comments.
-- outcome: Review.leaf_outcome's fields, for a review opened in leaf
-- review. With a verdict, the review's text holds its comments, so when
-- they can't be told from older ones, comments is empty. Closed without a
-- verdict or a comment, nothing was reviewed.
function Review.leaf_result(comments, roots, record, all, outcome)
    if record.leaf_last_id == "unknown" and not all then
        if outcome and outcome.verdict then
            return Review.check_review_result({
                status = "ok",
                verdict = outcome.verdict,
                review = outcome.review,
                comments = {},
            })
        end
        return nil,
            "leaf's comments couldn't be read when the review opened, so this review's can't be told from older ones; run beside review --comments --all"
    end
    local tail, prefix = Review.leaf_key_tail(record)
    local keys = {}
    for _, root in ipairs(roots) do
        keys[#keys + 1] = "diff:git:" .. root .. ":" .. tail
    end
    local function ours(key)
        if type(key) ~= "string" then return false end
        for _, k in ipairs(keys) do
            if key == k or (prefix and key:sub(1, #k) == k) then return true end
        end
        return false
    end
    local since = type(record.leaf_last_id) == "number" and record.leaf_last_id or 0
    local list = {}
    for _, c in ipairs(comments or {}) do
        if type(c) ~= "table" then return nil, "leaf printed a comment that isn't a JSON object" end
        if ours(c.key) and (all or (type(c.id) == "number" and c.id > since)) then
            list[#list + 1] = {
                path = c.file,
                start_line = c.start_line,
                end_line = c.end_line,
                side = c.side,
                body = c.body,
            }
        end
    end
    local status = "ok"
    if outcome and not outcome.verdict and #list == 0 then status = "nothing_reviewed" end
    return Review.check_review_result({
        status = status,
        verdict = outcome and outcome.verdict,
        review = outcome and outcome.review,
        comments = list,
    })
end

-- leaf comments --json, decoded: a list, or nil and why.
local function leaf_comments(self, run)
    local ok, out, err = run({ self.path, "comments", "--json" })
    if not ok then return nil, err end
    local list = decode(out)
    if type(list) ~= "table" then return nil, "leaf comments printed no JSON" end
    return list
end

local leaf = {
    name = "leaf",
    program = "leaf",
    open = { "leaf", "diff", "{scope}" },
    scopes = {
        worktree = {},
        staged = { "--staged" },
        commits = { "--range", "{revset}" },
        branch = { "--branch" },
        base = { "--base", "{base}" },
    },
}

-- Only the reader from leaf.dipxsy.app reviews; leaf-markdown-viewer is
-- also called leaf.
function leaf.usable(path, probe) return Viewer.is_leaf_reader(path, probe) end

-- A new folder, readable only by you, for leaf review's result file:
-- under the state file's folder, where review records point to it.
function Review.results_dir() return (State.state_path():gsub("/[^/]*$", "")) .. "/reviews" end

local function new_result_file()
    local dir = Review.results_dir()
    rex.exec({ "/bin/mkdir", "-p", dir })
    local ok, made = core.exec_ok({ "/usr/bin/env", "mktemp", "-d", dir .. "/XXXXXX" })
    if not ok then return nil end
    return (made.stdout:gsub("\n$", "")) .. "/result.json"
end

-- Removes a review record's result file and its folder, if it has one
-- under results_dir.
function Review.remove_result(record)
    local file = type(record) == "table" and record.result_file
    if type(file) ~= "string" then return end
    local dir = file:gsub("/result%.json$", "")
    local prefix = Review.results_dir() .. "/"
    if dir == file or dir:sub(1, #prefix) ~= prefix or dir:find("/", #prefix + 1, true) then
        return
    end
    rex.exec({ "/bin/rm", "-rf", dir })
end

-- When leaf's comments can't be read, the newest id is "unknown", and
-- leaf_result won't pass older comments off as this review's. A leaf
-- with leaf review gets a result file.
function leaf.before_open(self, _, run)
    local list = leaf_comments(self, run)
    local fields = { leaf_last_id = list and Review.leaf_last_id(list) or "unknown" }
    local _, help = run({ self.path, "--help" })
    if type(help) == "string" and help:find("leaf review [", 1, true) then
        fields.result_file = new_result_file()
    end
    return fields
end

-- leaf review in place of leaf diff, writing to the record's result file.
function leaf.open_argv(_, argv, record)
    if not record.result_file or argv[2] ~= "diff" then return argv end
    local out = { argv[1], "review", "--result", record.result_file }
    for i = 3, #argv do
        out[#out + 1] = argv[i]
    end
    return out
end

-- The result file, decoded; nil when there is none.
local function read_result(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    local ok, value = pcall(rex.json.decode, text or "")
    if not ok then return "not json" end
    return value
end

function leaf.result(self, repo, record, run, all)
    local list, why = leaf_comments(self, run)
    if not list then return nil, why end
    local roots = { repo }
    local ok, real = run({ "/bin/pwd", "-P" })
    if ok then roots[2] = (real:gsub("\n$", "")) end
    local outcome
    if record.result_file then
        local reason
        outcome, reason = Review.leaf_outcome(read_result(record.result_file))
        if not outcome then return nil, reason end
    end
    return Review.leaf_result(list, roots, record, all, outcome)
end

-- Tried in order when setup names no review_tool.
Review.review_tools = { leaf, tuicr }

-- A custom tool from setup{ review_tool = { open, comments, scopes, name? } }:
-- argv lists only, so setup never runs anything. Returns the tool, or nil
-- and why.
function Review.custom_review_tool(t)
    if type(t) ~= "table" then return nil, "review_tool must be a table" end
    if
        not (
            core.is_string_list(t.open)
            and core.is_string_list(t.comments)
            and type(t.scopes) == "table"
        )
    then
        return nil, "review_tool needs open, comments and scopes"
    end
    for scope, args in pairs(t.scopes) do
        if not tool_scope_names[scope] or not core.is_string_list(args) then
            return nil,
                "review_tool scopes must map worktree, staged, commits, branch or base to lists of strings"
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
        result = function(self, repo, _, run)
            local argv = {}
            for i, a in ipairs(self.comments) do
                argv[i] = (a:gsub("{repo}", function() return repo end))
            end
            local ok, out, err = run(argv)
            if not ok then return nil, err end
            local decoded = decode(out)
            if decoded == nil then return nil, self.name .. " printed no JSON" end
            return Review.check_review_result(decoded)
        end,
    }
end

-- The tool to use, with path set to its program: setup's review_tool (a
-- built-in's name or a custom table), else the first built-in installed.
-- find(name) returns a path or nil; probe is as for Viewer.is_leaf_reader.
function Review.resolve_review_tool(configured, find, probe)
    local function located(tool)
        local copy = {}
        for k, v in pairs(tool) do
            copy[k] = v
        end
        local program = tool.program
        copy.path = program:find("/", 1, true) and program or find(program)
        if not copy.path then error("review tool not found: " .. program, 0) end
        if tool.usable and not tool.usable(copy.path, probe) then
            error(
                ("%s at %s isn't the one that reviews; see beside doctor"):format(
                    tool.name,
                    copy.path
                ),
                0
            )
        end
        return copy
    end
    if type(configured) == "table" then
        local tool, why = Review.custom_review_tool(configured.custom or configured)
        if not tool then error(why, 0) end
        return located(tool)
    end
    if configured then
        for _, tool in ipairs(Review.review_tools) do
            if tool.name == configured then return located(tool) end
        end
        error("unknown review tool: " .. tostring(configured), 0)
    end
    for _, tool in ipairs(Review.review_tools) do
        local path = find(tool.program)
        if path and (not tool.usable or tool.usable(path, probe)) then return located(tool) end
    end
    error(
        "no review tool found; install leaf (brew install deepanshumishraa/tap/leaf)"
            .. " or tuicr (brew install tuicr), or set review_tool",
        0
    )
end

-- The pane's argv for a scope: open with its program's path, and the
-- scope's args (revset filled in) in place of {scope}.
function Review.review_open_argv(tool, scope, revset, base)
    if base == "" then base = nil end
    if base and scope ~= "branch" then error("a base is only for a branch review", 0) end
    local args = tool.scopes[base and "base" or scope]
    if not args then
        local what = base and "a branch against a base it's given" or (scope .. " changes")
        error(("%s can't review %s"):format(tool.name, what), 0)
    end
    if scope == "commits" and (not revset or revset == "") then
        error("--commits needs a revset", 0)
    end
    local fill = { revset = revset or "", base = base or "" }
    local argv = { tool.path }
    for i = 2, #tool.open do
        if tool.open[i] == "{scope}" then
            for _, a in ipairs(args) do
                argv[#argv + 1] = (a:gsub("{(%a+)}", function(k) return fill[k] end))
            end
        else
            argv[#argv + 1] = tool.open[i]
        end
    end
    return argv
end

-- ---- Opening a review and reading it back ---------------------------------

-- The root of the repository cwd is in and its kind: "git", else "jj"
-- for a Jujutsu repository without Git beside it. git and jj come from
-- search_path. Raises when it isn't in one.
function Review.repo_of(cwd, search_path)
    local ok, root =
        core.exec_ok({ Viewer.git(search_path), "-C", cwd, "rev-parse", "--show-toplevel" })
    if ok then return (root.stdout:gsub("\n$", "")), "git" end
    local jj = Viewer.find_executable("jj", search_path)
    if jj then
        local in_jj, jj_root = core.exec_ok({ jj, "root" }, { cwd = cwd })
        if in_jj then return (jj_root.stdout:gsub("\n$", "")), "jj" end
    end
    error(cwd .. " is not in a git or jj repository", 0)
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

local function git_line(repo, search_path, ...)
    local ok, result = core.exec_ok({ Viewer.git(search_path), "-C", repo, ... })
    return ok and (result.stdout:gsub("\n$", "")) or nil
end

-- The commit the turn-start hook noted for the pane block_id in repo: its
-- files when the user last sent that pane's agent a prompt. nil when there
-- is none.
function Review.turn_start(block_id, repo, search_path)
    local dir = git_line(repo, search_path, "rev-parse", "--absolute-git-dir")
    local file = dir and io.open(dir .. "/rex-beside/turn-" .. block_id:gsub("[^%w-]", "_"), "r")
    if not file then return nil end
    local commit = (file:read("*a") or ""):match("^%x+")
    file:close()
    return commit
        and git_line(repo, search_path, "rev-parse", "--verify", "--quiet", commit .. "^{commit}")
end

-- The last turn's changes as a revset: from its start to a snapshot of the
-- files as they are now. Raises when there is nothing to review.
local function turn_revset(ctx, repo, search_path)
    local start = Review.turn_start(ctx.block_id, repo, search_path)
    if not start then
        error(
            "no prompt was noted for this pane in "
                .. repo
                .. ": --turn needs the turn-start hook (the plugin's, or install.sh --skills) and a prompt sent since",
            0
        )
    end
    local env = search_path and { PATH = search_path } or nil
    local ok, taken = core.exec_ok(
        { "/bin/sh", core.snapshot_script, repo, start },
        { env = env, timeout = 30 }
    )
    if not ok then
        error("couldn't snapshot " .. repo .. ": " .. ((taken or {}).stderr or ""), 0)
    end
    local now = taken.stdout:gsub("\n$", "")
    local function tree(commit) return git_line(repo, search_path, "rev-parse", commit .. "^{tree}") end
    if tree(start) == tree(now) then error("nothing changed since the last prompt", 0) end
    return start .. ".." .. now
end

-- Drops the records of earlier reviews of repo whose pane is gone, with
-- their result files, once they are out of the state file. A review still
-- open (in another tab) keeps its record.
local function drop_closed_reviews(ctx, repo, block_id)
    local st = State.tab_state(ctx)
    local gone = {}
    for _, e in ipairs(st.entries) do
        if
            e.session_id == ctx.session_id
            and e.block_id ~= block_id
            and not st.blocks[e.block_id]
            and type(e.review) == "table"
            and e.review.repo == repo
        then
            st.removed[e.block_id] = true
            gone[#gone + 1] = e.review
        end
    end
    State.save_state(ctx, st)
    for _, r in ipairs(gone) do
        Review.remove_result(r)
    end
end

-- Opens a review of the caller's changes beside it. args: scope?
-- (worktree, staged, commits, branch or turn: the changes since the user's
-- last prompt, reviewed as commits; default worktree), revset?, base?
-- (a branch review's base), cwd?, search_path?, focus? ("0" keeps focus
-- here), place?. Returns { block_id, tool, note? }.
function Review.open_review(ctx, args)
    core.require_local(ctx)
    local cwd = args.cwd or core.caller_cwd(ctx)
    local repo, kind = Review.repo_of(cwd, args.search_path)
    local scope = args.scope or "worktree"
    local what = scope
    if scope ~= "turn" and not scope_names[scope] then
        error("scope must be worktree, staged, commits, branch or turn", 0)
    end
    if scope == "staged" and kind == "jj" then
        error("jj has no staging area; review without --staged", 0)
    end
    if scope == "turn" and kind == "jj" then error("--turn needs a git repository", 0) end
    local tool = Review.resolve_review_tool(
        (core.M.config or {}).review_tool,
        function(name) return Viewer.find_executable(name, args.search_path) end
    )
    local revset = args.revset
    if scope == "turn" then
        scope, revset = "commits", turn_revset(ctx, repo, args.search_path)
    end
    local argv = Review.review_open_argv(tool, scope, revset, args.base)
    local record = {
        tool = tool.custom or tool.name,
        repo = repo,
        scope = scope,
        revset = revset,
        base = args.base ~= "" and args.base or nil,
        opened_at = os.date("!%Y-%m-%dT%H:%M:%S"),
    }
    if tool.before_open then
        for k, v in pairs(tool:before_open(repo, runner(repo, args.search_path))) do
            record[k] = v
        end
    end
    if tool.open_argv then argv = tool:open_argv(argv, record) end
    local opened, block_id, note = pcall(Panes.open_beside, ctx, {
        label = "review",
        argv = argv,
        cwd = repo,
        focus = args.focus ~= "0",
        place = args.place,
        ratio = (core.M.config or {}).review_ratio,
        -- Wrapped: a tool that fails keeps its pane, so the error shows
        -- and review_comments reports it instead of "nothing reviewed".
        wrap = true,
        detail = ("Reviewing %s changes with %s"):format(
            what == "turn" and "the last turn's" or what,
            tool.name
        ),
        fields = { review = record },
    })
    if not opened then
        Review.remove_result(record)
        error(block_id, 0)
    end
    -- The review is open: failing here would say it isn't, and lose its
    -- block ID. The next review tries again.
    local dropped, why = pcall(drop_closed_reviews, ctx, repo, block_id)
    if not dropped then
        why = "couldn't drop the records of earlier reviews: " .. tostring(why)
        rex.log("warn", "beside: " .. why)
        note = core.join_notes(note, why)
    end
    return { block_id = block_id, tool = tool.name, note = note }
end

-- True while the review pane's tool still runs. When Rex doesn't say, the
-- review is open as long as its pane is there.
local function review_running(ctx, block_id, entry)
    local runs = Panes.process_runs(ctx, block_id)
    if runs ~= nil then return runs and not Panes.restarted(ctx, block_id, entry) end
    for _, block in ipairs(core.list_blocks(ctx.session_id)) do
        if block.block_id == block_id then return true end
    end
    return false
end

-- The comments of the review rex-beside last opened for the caller's repo.
-- args: cwd?, search_path?, all? ("1": comments from earlier reviews too),
-- if_closed? ("1": while the review is open, return { open, block_id }
-- instead). Returns { text, json, status }; raises when they can't be read.
function Review.review_comments(ctx, args)
    core.require_local(ctx)
    core.require_pane(ctx)
    -- The caller's repository only matters when no block names the review.
    local repo = args.block == nil
            and Review.repo_of(args.cwd or core.caller_cwd(ctx), args.search_path)
        or nil
    -- The review in args.block, else the newest of this repo's.
    local record, block_id, entry
    for _, e in ipairs(State.read_state()) do
        if
            e.session_id == ctx.session_id
            and type(e.review) == "table"
            and (args.block == nil or e.block_id == args.block)
            and (args.block ~= nil or e.review.repo == repo)
        then
            record, block_id, entry = e.review, e.block_id, e
        end
    end
    if not record then
        if args.block then error("no review that rex-beside opened in " .. args.block, 0) end
        error("no review that rex-beside opened for " .. repo, 0)
    end
    -- Comments are read from the review's own repository.
    repo = record.repo or repo or Review.repo_of(args.cwd or core.caller_cwd(ctx), args.search_path)
    if core.truthy(args.if_closed) and review_running(ctx, block_id, entry) then
        return { open = true, block_id = block_id }
    end
    News.seen(ctx, block_id)
    local tool = Review.resolve_review_tool(
        record.tool,
        function(name) return Viewer.find_executable(name, args.search_path) end
    )
    -- A tool that failed leaves its pane open with the error (run.sh keeps
    -- a failed pane): the user never saw a review, so there is no answer.
    if core.program_state(ctx.session_id, block_id) == "error" then
        error(("%s exited with an error; see the review pane"):format(tool.name), 0)
    end
    local result, why =
        tool:result(repo, record, runner(repo, args.search_path), core.truthy(args.all))
    if not result then
        error(("couldn't read the review comments from %s: %s"):format(tool.name, why), 0)
    end
    return {
        text = Review.format_review(result),
        json = Review.review_json(result),
        status = result.status,
    }
end

return Review
