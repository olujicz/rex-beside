-- rex-beside: finding programs on the caller's PATH, and which Markdown
-- viewer to use.
local core = require("rex-beside.core")
local Viewer = core.module("viewer")
local exec_ok = core.exec_ok

-- Absolute path of an installed program, looked up on search_path (the
-- caller's PATH, which bin/beside sends) when given, else the server's.
function Viewer.find_executable(name, search_path)
    local dirs = (search_path or os.getenv("PATH") or "") .. ":/usr/bin:/bin"
    local ok, result = exec_ok({ "/usr/bin/which", name }, { env = { PATH = dirs } })
    if ok then return (result.stdout:gsub("\n$", "")) end
end

-- git's path on search_path (as find_executable looks), found once per
-- search path; /usr/bin/git when it isn't there.
local git_paths = {}
function Viewer.git(search_path)
    local key = search_path or ""
    if git_paths[key] == nil then
        git_paths[key] = Viewer.find_executable("git", search_path) or false
    end
    return git_paths[key] or "/usr/bin/git"
end

-- Tried in order when setup sets no markdown_viewer.
local auto_viewers = {
    { "leaf", "-w" },
    { "glow", "-t" },
    { "bat", "--paging=always", "-l", "md" },
    { "less" },
}

-- argv with its program replaced by path.
function Viewer.with_path(argv, path)
    local out = { path }
    for i = 2, #argv do
        out[#out + 1] = argv[i]
    end
    return out
end

-- The viewer's argv: setup's markdown_viewer (a list of strings), else the
-- first installed of auto_viewers. find(name) returns a path or nil.
function Viewer.resolve_viewer(configured, find)
    if configured then
        local path = configured[1]:find("/", 1, true) and configured[1] or find(configured[1])
        if not path then error("markdown viewer not found: " .. configured[1], 0) end
        return Viewer.with_path(configured, path)
    end
    for _, argv in ipairs(auto_viewers) do
        local path = find(argv[1])
        if path then return Viewer.with_path(argv, path) end
    end
    return { "/usr/bin/less" }
end

return Viewer
