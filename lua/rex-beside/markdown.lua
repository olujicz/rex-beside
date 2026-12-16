-- rex-beside: showing Markdown beside the caller, and the Markdown file picker.
local core = require("rex-beside.core")
local M = core.M
local Markdown = core.module("markdown")
local Palette = core.module("palette")
local Panes = core.module("panes")
local Viewer = core.module("viewer")

-- What a Markdown pane shows, for beside status: the file, with ~ for the home
-- folder, or "piped Markdown" for text piped to the command.
function Markdown.markdown_detail(path, home)
    if path:match("/stdin%-[^/]*%.md$") then return "Showing piped Markdown" end
    return "Showing " .. core.home_short(path, home)
end

-- Opens a Markdown file beside the caller. args: path (absolute),
-- search_path? (the caller's PATH, for finding the viewer), place?
function Markdown.show_markdown(ctx, args)
    core.require_local(ctx)
    local path = args.path
    if not path:match("^/") then error("path must be absolute: " .. path, 0) end
    local dir = path:match("^(.*)/[^/]*$")
    if dir == "" then dir = "/" end
    -- Create the file if missing, so it can be shown before it is written.
    -- A file that exists only needs to be readable.
    local file = io.open(path, "r") or io.open(path, "a")
    if not file then
        if not core.exec_ok({ "/bin/test", "-d", dir }) then
            error("no such directory: " .. dir, 0)
        end
        error("cannot create " .. path, 0)
    end
    file:close()
    local unreadable = core.unreadable(path)
    if unreadable then error(unreadable, 0) end

    local viewer = Viewer.resolve_viewer(
        (M.config or {}).markdown_viewer,
        function(name) return Viewer.find_executable(name, args.search_path) end
    )
    local block_id, note = Panes.open_beside(ctx, {
        label = "markdown",
        detail = Markdown.markdown_detail(path),
        argv = core.viewer_argv(viewer, path),
        cwd = dir,
        place = args.place,
    })
    return { block_id = block_id, note = note }
end

-- Markdown files under the caller's Git root (or its directory), for the
-- picker. Returns the root and the paths relative to it, by name.
function Markdown.markdown_files(cwd) return Palette.project_files(cwd, "*.md") end

function Markdown.show_markdown_pick(ctx)
    core.require_pane(ctx)
    core.require_local(ctx)
    local root, files = Markdown.markdown_files(core.caller_cwd(ctx))
    if #files == 0 then error("No Markdown files under " .. root, 0) end
    local times
    files, times = Palette.recent_first(root, files)
    local path = Palette.picked(rex.ui.pick({
        title = "Show Markdown Beside",
        confirm = "Show",
        items = Palette.pick_items(root, files, times, os.time()),
    }))
    if not path then return nil end
    return Markdown.show_markdown(ctx, { path = path })
end

return Markdown
