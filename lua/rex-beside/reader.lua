-- rex-beside: showing any file or web page beside the caller (beside
-- view), in the leaf reader or setup's file_viewer.
local core = require("rex-beside.core")
local M = core.M
local Markdown = core.module("markdown")
local Panes = core.module("panes")
local Reader = core.module("reader")
local Viewer = core.module("viewer")

function Reader.is_url(target) return target:match("^https?://") ~= nil end

-- What a viewer pane shows, for beside status: the web address, or the file
-- with ~ for the home folder.
function Reader.reader_detail(target, home)
    if Reader.is_url(target) then return "Showing " .. target end
    return "Showing " .. core.home_short(target, home)
end

local function resolve(args)
    return pcall(
        Viewer.resolve_reader,
        (M.config or {}).file_viewer,
        function(name) return Viewer.find_executable(name, args.search_path) end
    )
end

-- Shows a file or web page beside the caller, in the pane labelled viewer.
-- args: target (an absolute path or an http(s) address), cwd? (the
-- caller's, for web addresses), search_path?, place?
-- Without the reader, Markdown still opens in the Markdown pane.
function Reader.view(ctx, args)
    core.require_local(ctx)
    local target = args.target
    local url = Reader.is_url(target)
    if not url then
        if not target:match("^/") then
            error("target must be an absolute path or a web address: " .. target, 0)
        end
        local file = io.open(target, "r")
        if not file then error("cannot read " .. target, 0) end
        file:close()
    end
    local ok, reader = resolve(args)
    if not ok then
        if url or not (target:match("%.md$") or target:match("%.markdown$")) then
            error(reader, 0)
        end
        local shown = Markdown.show_markdown(
            ctx,
            { path = target, search_path = args.search_path, place = args.place }
        )
        shown.note = "showing it in the Markdown pane: " .. tostring(reader)
        return shown
    end
    local cwd = args.cwd or core.caller_cwd(ctx)
    if not url then
        cwd = target:match("^(.*)/[^/]*$")
        if cwd == "" then cwd = "/" end
    end
    local block_id, note = Panes.open_beside(ctx, {
        label = "viewer",
        detail = Reader.reader_detail(target),
        argv = core.viewer_argv(reader, target),
        cwd = cwd,
        place = args.place,
    })
    return { block_id = block_id, note = note }
end

-- From the palette: the reader's own picker, in the caller's folder.
function Reader.view_pick(ctx, args)
    core.require_pane(ctx)
    core.require_local(ctx)
    local ok, reader = resolve(args)
    if not ok then error(reader, 0) end
    local block_id, note = Panes.open_beside(ctx, {
        label = "viewer",
        detail = "Picking a document",
        argv = reader,
        focus = true,
        cwd = args.cwd or core.caller_cwd(ctx),
        place = args.place,
    })
    return { block_id = block_id, note = note }
end

return Reader
