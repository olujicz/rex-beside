-- rex-beside: finding programs on the caller's PATH, and which Markdown
-- viewer and file viewer to use.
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

-- Two programs are called leaf: leaf-markdown-viewer, which shows Markdown
-- and reloads with -w, and the reader from leaf.dipxsy.app, which shows
-- PDFs, EPUBs, Office files, pictures, web pages, Markdown and code and
-- reloads on its own. The reader's usage starts "leaf [open]".
function Viewer.probe_help(path)
    local ok, result = exec_ok({ path, "--help" })
    if ok then return result.stdout end
end

-- Whether the leaf at path is the reader. probe(path) returns its --help
-- text, or nil.
function Viewer.is_leaf_reader(path, probe)
    local text = (probe or Viewer.probe_help)(path)
    return type(text) == "string" and text:find("leaf [open]", 1, true) ~= nil
end

-- Tried in order when setup sets no markdown_viewer. leaf's arguments
-- depend on which leaf it is.
local auto_viewers = {
    { "leaf" },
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

-- setup's viewer (a list of strings) with its program found. what names
-- it in the error.
local function configured_argv(configured, find, what)
    local path = configured[1]:find("/", 1, true) and configured[1] or find(configured[1])
    if not path then error(what .. " not found: " .. configured[1], 0) end
    return Viewer.with_path(configured, path)
end

-- The viewer's argv: setup's markdown_viewer (a list of strings), else the
-- first installed of auto_viewers. find(name) returns a path or nil;
-- probe is as for is_leaf_reader.
function Viewer.resolve_viewer(configured, find, probe)
    if configured then return configured_argv(configured, find, "markdown viewer") end
    for _, argv in ipairs(auto_viewers) do
        local path = find(argv[1])
        if path and argv[1] == "leaf" then
            return { path, Viewer.is_leaf_reader(path, probe) and "open" or "-w" }
        end
        if path then return Viewer.with_path(argv, path) end
    end
    return { "/usr/bin/less" }
end

Viewer.reader_brew = "brew install deepanshumishraa/tap/leaf"
Viewer.reader_missing = "beside view needs the leaf from leaf.dipxsy.app"
    .. " ("
    .. Viewer.reader_brew
    .. ") or setup's file_viewer"

-- Whether the leaf reader at path loads its config, which shares
-- ~/.config/leaf/config.toml with leaf-markdown-viewer's in another format.
-- Returns true, or false and the error's first and last lines.
function Viewer.check_leaf_config(path)
    local ok, result = exec_ok({ path, "config", "check" })
    if ok then return true end
    local text = ((result or {}).stderr or "") .. ((result or {}).stdout or "")
    local lines = {}
    for line in text:gmatch("[^\n]+") do
        lines[#lines + 1] = line
    end
    if #lines == 0 then return false, "leaf config check failed" end
    if #lines == 1 then return false, lines[1] end
    return false, lines[1]:gsub(":$", "") .. ": " .. lines[#lines]
end

-- beside doctor's leaf line: which of the two programs called leaf is on
-- PATH and, for the reader, whether its config loads. Returns a level
-- (ok or warn) and the text. find and probe are as for resolve_viewer;
-- check is as for check_leaf_config.
function Viewer.leaf_report(find, probe, check)
    local path = find("leaf")
    if not path then
        return "warn",
            "leaf not found (optional; beside view and review in leaf need the leaf reader: "
                .. Viewer.reader_brew
                .. ")"
    end
    if not Viewer.is_leaf_reader(path, probe) then
        return "warn",
            path
                .. " is leaf-markdown-viewer, which shows only Markdown; beside view and"
                .. " review in leaf need the leaf reader (see docs/leaf.md in rex-beside)"
    end
    local ok, why = (check or Viewer.check_leaf_config)(path)
    if not ok then return "warn", "leaf reader at " .. path .. " can't load its config: " .. why end
    return "ok", "leaf: the reader from leaf.dipxsy.app (" .. path .. ")"
end

-- The argv that shows any file or web page (beside view): setup's
-- file_viewer, else the leaf reader. find and probe are as for
-- resolve_viewer.
function Viewer.resolve_reader(configured, find, probe)
    if configured then return configured_argv(configured, find, "file viewer") end
    local path = find("leaf")
    if path and Viewer.is_leaf_reader(path, probe) then return { path, "open" } end
    error(Viewer.reader_missing, 0)
end

return Viewer
