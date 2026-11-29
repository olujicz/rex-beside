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
    local best
    for _, row in ipairs(rows or {}) do
        local updated = type(row.updated_at) == "string" and row.updated_at:sub(1, 19) or ""
        if
            type(row.slug) == "string"
            and row.slug:find(segment, 1, true)
            and updated >= (record.opened_at or "")
            and (not best or updated > best.updated_at:sub(1, 19))
        then
            best = row
        end
    end
    return best
end

-- tuicr's session row and its comments as a result. Comments that were
-- there before the review opened (record.before) are left out unless all.
function I.tuicr_result(row, comments, record, all)
    if not row then return I.check_review_result({ status = "nothing_reviewed", comments = {} }) end
    local before = (record.before or {})[row.slug] or {}
    local list = {}
    for _, c in ipairs(comments or {}) do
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
function tuicr.snapshot(self, repo, run)
    local ok, out = run({ self.path, "review", "list", "--repo", repo })
    local before = {}
    for _, row in ipairs(ok and decode(out) or {}) do
        if type(row.slug) == "string" then
            local got, text =
                run({ self.path, "review", "comments", "--repo", repo, "--session", row.slug })
            local ids = {}
            for _, c in ipairs(got and decode(text) or {}) do
                if c.id then ids[c.id] = true end
            end
            before[row.slug] = ids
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
