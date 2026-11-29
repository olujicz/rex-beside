-- rex-beside: Showing Markdown beside the caller, and the Markdown file picker.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local exec_ok = core.exec_ok

-- Markdown and editor actions run programs (git, which, test) where Rex
-- runs, so they can't serve a pane that belongs to a remote host.
function I.require_local(ctx)
    if ctx and ctx.server then
        error(
            "rex-beside can't open this for a pane on a remote host ("
                .. tostring(ctx.server)
                .. ") yet; run beside there instead",
            0
        )
    end
end

-- What a Markdown pane shows, for --status: the file, with ~ for the home
-- folder, or "piped Markdown" for text piped to the command.
function I.markdown_detail(path, home)
    home = home or os.getenv("HOME")
    if path:match("/stdin%-[^/]*%.md$") then return "Showing piped Markdown" end
    if home and home ~= "" and path:sub(1, #home + 1) == home .. "/" then
        path = "~" .. path:sub(#home + 1)
    end
    return "Showing " .. path
end

-- Opens a Markdown file beside the caller. args: path (absolute),
-- search_path? (the caller's PATH, for finding the viewer), place?
function I.show_markdown(ctx, args)
    I.require_local(ctx)
    local path = args.path
    if not path:match("^/") then error("path must be absolute: " .. path, 0) end
    local dir = path:match("^(.*)/[^/]*$")
    if dir == "" then dir = "/" end
    -- Create the file if missing, so it can be shown before it is written.
    local file = io.open(path, "a")
    if not file then
        if not exec_ok({ "/bin/test", "-d", dir }) then error("no such directory: " .. dir, 0) end
        error("cannot create " .. path, 0)
    end
    file:close()

    local viewer = I.resolve_viewer(
        (M.config or {}).markdown_viewer,
        function(name) return I.find_executable(name, args.search_path) end
    )
    local block_id, note = I.open_beside(ctx, {
        label = "markdown",
        detail = I.markdown_detail(path),
        argv = I.viewer_argv(viewer, path),
        cwd = dir,
        place = args.place,
    })
    return { block_id = block_id, note = note }
end

-- Markdown files under the caller's Git root (or its directory), for the
-- picker. Returns the root and the paths relative to it.
function I.markdown_files(cwd)
    local root = cwd
    local repo = rex.exec({ "/usr/bin/git", "-C", cwd, "rev-parse", "--show-toplevel" })
    local files = {}
    if repo and repo.ok then
        root = repo.stdout:gsub("\n$", "")
        local listed = rex.exec({
            "/usr/bin/git",
            "-C",
            root,
            "-c",
            "core.quotePath=false",
            "ls-files",
            "-z",
            "--cached",
            "--others",
            "--exclude-standard",
            "--",
            "*.md",
        })
        for name in (listed and listed.ok and listed.stdout or ""):gmatch("[^%z]+") do
            files[#files + 1] = name
        end
    else
        local found =
            rex.exec({ "/usr/bin/find", cwd, "-maxdepth", "3", "-name", "*.md", "-type", "f" })
        for line in (found and found.ok and found.stdout or ""):gmatch("[^\n]+") do
            files[#files + 1] = line:sub(#cwd + 2)
        end
    end
    table.sort(files)
    return root, files
end

-- rex.ui.pick shows at most this many items.
I.pick_limit = 2000

-- Picker items for Markdown files: the name as title, its folder as
-- subtitle, cut to the picker's limit.
function I.pick_items(root, files)
    local items = {}
    for i, rel in ipairs(files) do
        if i > I.pick_limit then break end
        local dir, name = rel:match("^(.*)/([^/]+)$")
        items[#items + 1] = {
            id = root .. "/" .. rel,
            title = name or rel,
            subtitle = dir,
            icon = "document",
        }
    end
    return items
end

function I.show_markdown_pick(ctx)
    I.require_pane(ctx)
    I.require_local(ctx)
    local root, files = I.markdown_files(I.caller_cwd(ctx))
    if #files == 0 then error("No Markdown files under " .. root, 0) end
    local path =
        I.picked(rex.ui.pick({ title = "Show Markdown Beside", items = I.pick_items(root, files) }))
    if not path then return nil end
    return I.show_markdown(ctx, { path = path })
end
