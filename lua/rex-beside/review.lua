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
