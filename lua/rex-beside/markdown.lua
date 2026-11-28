-- rex-beside: Showing Markdown beside the caller, and the Markdown file picker.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local call, exec_ok = core.call, core.exec_ok

-- Markdown actions run programs (git, which, test) where Rex runs, so they
-- can't serve a pane that belongs to a remote host.
function I.require_local(ctx)
    if ctx and ctx.server then
        error(
            "Markdown panes aren't supported for panes on a remote host ("
                .. tostring(ctx.server)
                .. ") yet; run rex-beside there instead",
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

-- Opens a Markdown file beside the caller (terminal viewer) or in a
-- desktop app. args: path (absolute), viewer?, app?, ratio?, place?,
-- search_path? (the caller's PATH, for finding the viewer)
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

    local function find(name) return I.find_executable(name, args.search_path) end
    local viewer = I.resolve_viewer({
        call = { viewer = args.viewer, app = args.app },
        config = (M.config or {}).markdown_viewer,
    }, find)
    if viewer.kind == "app" then
        local uname = rex.exec({ "/usr/bin/uname", "-s" })
        local os_name = uname and uname.ok and uname.stdout:gsub("%s+$", "") or "unknown"
        local argv = I.app_command(os_name, viewer.app, path, find)
        if not I.has_local_app_client(call("client.list", {})) then
            error("desktop app mode needs a Rex window on this machine; use a terminal viewer", 0)
        end
        local ok, result = exec_ok(argv)
        if not ok then
            error(
                "cannot open "
                    .. path
                    .. ": "
                    .. tostring(result and result.stderr or "exec failed"),
                0
            )
        end
        return { opened_app = viewer.app, path = path }
    end
    return {
        block_id = I.open_beside(ctx, {
            label = "markdown",
            detail = I.markdown_detail(path),
            argv = I.viewer_argv(viewer.argv, path),
            cwd = dir,
            ratio = args.ratio,
            place = args.place,
            layout = args.layout,
        }),
    }
end

-- Markdown files under the caller's Git root (or its directory), for a
-- picker. Returns the root, the paths relative to it, and a set of the ones
-- Git doesn't track yet (a plan an agent just wrote).
function I.markdown_files(cwd)
    local root = cwd
    local repo = rex.exec({ "/usr/bin/git", "-C", cwd, "rev-parse", "--show-toplevel" })
    local files, untracked = {}, {}
    if repo and repo.ok then
        root = repo.stdout:gsub("\n$", "")
        -- -t tags each name: "? " for untracked, a letter for tracked.
        local listed = rex.exec({
            "/usr/bin/git",
            "-C",
            root,
            "-c",
            "core.quotePath=false",
            "ls-files",
            "-z",
            "-t",
            "--cached",
            "--others",
            "--exclude-standard",
            "--",
            "*.md",
        })
        for tag, name in (listed and listed.ok and listed.stdout or ""):gmatch("(%S) ([^%z]+)") do
            files[#files + 1] = name
            if tag == "?" then untracked[name] = true end
        end
    else
        local found =
            rex.exec({ "/usr/bin/find", cwd, "-maxdepth", "3", "-name", "*.md", "-type", "f" })
        for line in (found and found.ok and found.stdout or ""):gmatch("[^\n]+") do
            files[#files + 1] = line:sub(#cwd + 2)
        end
    end
    table.sort(files)
    return root, files, untracked
end

-- rex.ui.pick shows at most this many items.
I.pick_limit = 2000

-- Picker items for Markdown files: the name as title, its folder as
-- subtitle, "??" for untracked files. Returns the items and a title that
-- says when the list was cut to the picker's limit.
function I.pick_items(root, files, untracked)
    local items = {}
    for i, rel in ipairs(files) do
        if i > I.pick_limit then break end
        local dir, name = rel:match("^(.*)/([^/]+)$")
        items[#items + 1] = {
            id = root .. "/" .. rel,
            title = name or rel,
            subtitle = dir,
            icon = "document",
            detail = untracked[rel] and "??" or nil,
        }
    end
    local title = "Show Markdown Beside"
    if #files > I.pick_limit then
        title = ("%s (first %d of %d)"):format(title, I.pick_limit, #files)
    end
    return items, title
end

function I.show_markdown_pick(ctx)
    I.require_pane(ctx)
    I.require_local(ctx)
    local root, files, untracked = I.markdown_files(I.caller_cwd(ctx))
    if #files == 0 then error("No Markdown files under " .. root, 0) end
    local items, title = I.pick_items(root, files, untracked)
    local path, reason, detail = rex.ui.pick({ title = title, items = items })
    if not path then
        if reason and reason ~= "cancelled" then error(detail or reason, 0) end
        return nil
    end
    return I.show_markdown(ctx, { path = path })
end
