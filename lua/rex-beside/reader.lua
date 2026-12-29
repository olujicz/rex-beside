-- rex-beside: showing any file, web page or database beside the caller
-- (beside view), in the leaf reader or setup's file_viewer, and playing
-- music in leaf (beside play).
local core = require("rex-beside.core")
local M = core.M
local Layout = core.module("layout")
local Markdown = core.module("markdown")
local Panes = core.module("panes")
local Reader = core.module("reader")
local Viewer = core.module("viewer")

function Reader.is_url(target) return target:match("^https?://") ~= nil end

function Reader.is_database_url(target)
    return target:match("^postgres://") ~= nil or target:match("^postgresql://") ~= nil
end

-- A database URL without its password, query and fragment: what beside
-- status may show of it. A password may hold ?, # and / (and @), so the
-- user part ends at the last @, found before the query is dropped. That @
-- only ends a user part when a : (the password) follows a user name
-- without /, ? or #; else it is in the query ("h/db?u=a@b"). When unsure
-- it shows less, never part of a password.
function Reader.redact_database_url(url)
    local scheme, rest = url:match("^(%a+://)(.*)$")
    local auth, host = rest:match("^(.*)@(.-)$")
    local user = auth and auth:match("^([^:/?#]*):")
    if user then rest = user .. "@" .. host end
    return scheme .. rest:gsub("[?#].*$", "")
end

-- What a viewer pane shows, for beside status: the web address, the
-- database without its password, or the file with ~ for the home folder.
function Reader.reader_detail(target, home)
    if Reader.is_url(target) then return "Showing " .. target end
    if Reader.is_database_url(target) then
        return "Showing " .. Reader.redact_database_url(target)
    end
    return "Showing " .. core.home_short(target, home)
end

local function resolve(ctx, args)
    return pcall(
        Viewer.resolve_reader,
        (M.config or {}).file_viewer,
        Viewer.lookups(ctx, args.search_path)
    )
end

-- A new file, readable only by you, holding url and password (or an empty
-- line) for database.sh, which deletes it once read.
local function database_file(url, password)
    local tmp = (os.getenv("TMPDIR") or "/tmp"):gsub("/$", "")
    local ok, result = core.exec_ok({ "/usr/bin/env", "mktemp", tmp .. "/beside-database.XXXXXX" })
    if not ok then error("couldn't create a file for the database URL", 0) end
    local path = (result.stdout:gsub("\n$", ""))
    -- mktemp created it readable only by you; writing keeps that.
    local file = io.open(path, "w")
    if not file then
        os.remove(path)
        error("couldn't write " .. path, 0)
    end
    file:write(url, "\n", password or "", "\n")
    file:close()
    return path
end

-- Opens a PostgreSQL URL in the leaf reader. The URL (and the caller's
-- PGPASSWORD) reach leaf through a file database.sh reads and deletes,
-- never in a command's arguments, and beside status shows it without the
-- password.
function Reader.view_database(ctx, args)
    core.require_local(ctx)
    local target = args.target
    if target:find("[\r\n]") then error("a database URL is one line", 0) end
    if (M.config or {}).file_viewer then
        error("database URLs need the leaf reader, and setup sets file_viewer", 0)
    end
    local ok, reader = resolve(ctx, args)
    if not ok then error(reader, 0) end
    local help = Viewer.probe_help(reader[1]) or ""
    if not help:find("database-url", 1, true) then
        error("database URLs need leaf 0.20 or later (leaf upgrade)", 0)
    end
    local file = database_file(target, args.pgpassword)
    local opened, block_id, note = pcall(Panes.open_beside, ctx, {
        label = "viewer",
        detail = Reader.reader_detail(target),
        argv = { "/bin/sh", core.database_script, file, reader[1] },
        cwd = args.cwd or core.caller_cwd(ctx),
        place = args.place,
    })
    if not opened then
        os.remove(file)
        error(block_id, 0)
    end
    return { block_id = block_id, note = note }
end

-- The viewer pane's argv for target. The leaf reader shows most files
-- with leaf open, but a whiteboard (.excalidraw) only as its JSON there:
-- leaf board draws it. A design (.leaf) needs leaf design, which sends the
-- user's comments to the caller (opts.caller, a block ID). opts.type
-- (md, rst, html, txt or a language) reads a file whose name doesn't show
-- its format; opts.configured says reader is setup's file_viewer, which
-- gets the target as it is.
function Reader.reader_argv(reader, target, opts)
    opts = opts or {}
    if opts.type ~= nil then
        if opts.configured then
            error("--type needs the leaf reader, and setup sets file_viewer", 0)
        end
        if type(opts.type) ~= "string" or not opts.type:match("^[%w_+-]+$") then
            error("--type takes md, rst, html, txt or a language name such as py", 0)
        end
        return { reader[1], "open", "--type", opts.type, target }
    end
    if opts.configured then return core.viewer_argv(reader, target) end
    local lower = target:lower()
    if lower:match("%.excalidraw$") then return { reader[1], "board", target } end
    if lower:match("%.leaf$") then
        local argv = { reader[1], "design", target }
        if opts.caller then
            argv[#argv + 1] = "--reply-to"
            argv[#argv + 1] = opts.caller
        end
        return argv
    end
    return core.viewer_argv(reader, target)
end

-- Shows a file, web page or database beside the caller, in the pane
-- labelled viewer. args: target (an absolute path, an http(s) address or
-- a postgres(ql) URL), cwd? (the caller's, for web addresses), pgpassword?
-- (the caller's, for a database), search_path?, place?, type? (as for
-- reader_argv), heading? (as for show_markdown). Without the reader,
-- Markdown still opens in the Markdown pane.
function Reader.view(ctx, args)
    core.require_host(ctx)
    local target = args.target
    local slug = Viewer.heading_slug(args.heading, target, args.type)
    if Reader.is_database_url(target) then return Reader.view_database(ctx, args) end
    local url = Reader.is_url(target)
    if not url then
        if not target:match("^/") then
            error("target must be an absolute path or a web address: " .. target, 0)
        end
        -- Setup's file_viewer may show folders; leaf doesn't.
        local unreadable, folder = core.unreadable(target, ctx)
        if unreadable and not (folder and (M.config or {}).file_viewer) then
            error(unreadable, 0)
        end
    end
    local ok, reader = resolve(ctx, args)
    if not ok then
        if url or not (target:match("%.md$") or target:match("%.markdown$")) then
            error(reader, 0)
        end
        local shown = Markdown.show_markdown(ctx, {
            path = target,
            search_path = args.search_path,
            place = args.place,
            heading = args.heading,
        })
        shown.note =
            core.join_notes("showing it in the Markdown pane: " .. tostring(reader), shown.note)
        return shown
    end
    local cwd = args.cwd or core.caller_cwd(ctx)
    if not url then
        cwd = target:match("^(.*)/[^/]*$")
        if cwd == "" then cwd = "/" end
    end
    local argv = Reader.reader_argv(reader, target, {
        configured = (M.config or {}).file_viewer ~= nil,
        type = args.type,
        caller = ctx.block_id,
    })
    local _, probe = Viewer.lookups(ctx, args.search_path)
    local heading_note
    argv, heading_note = Viewer.at_heading(argv, slug, probe)
    local block_id, note = Panes.open_beside(ctx, {
        label = "viewer",
        detail = Reader.reader_detail(target),
        argv = argv,
        cwd = cwd,
        place = args.place,
    })
    return { block_id = block_id, note = core.join_notes(note, heading_note) }
end

-- From the palette: the reader's own picker, in the caller's folder.
-- A file_viewer from setup has no picker of its own, so it is refused.
function Reader.view_pick(ctx, args)
    core.require_pane(ctx)
    core.require_host(ctx)
    if (M.config or {}).file_viewer then
        error(
            "the picker needs the leaf reader, and setup sets file_viewer; run beside view FILE",
            0
        )
    end
    local ok, reader = resolve(ctx, args)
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

-- What a music pane plays, for beside status: the file with ~ for the
-- home folder, else the link or the words searched for.
function Reader.play_detail(target, home)
    if target:match("^/") then return "Playing " .. core.home_short(target, home) end
    return "Playing " .. target
end

-- The music pane's size: leaf's player shows its controls from 9 rows
-- and 29 columns. Asked for 12 by 33, Rex gives it about 10 by 30: the
-- split's ratio also covers the panes' borders, and rounds down.
Reader.music_rows, Reader.music_cols = 12, 33

-- Plays an audio file, a link (YouTube, SoundCloud, Bandcamp, Spotify) or
-- the best match for some words in leaf, in the pane labelled music; a
-- second one replaces it. It is a strip music_rows high right below the
-- caller or a column music_cols wide beside it: the one place asks for,
-- else the one that takes the smaller share of the caller. An ordinary
-- pane when the caller is too small for that. args: target (an absolute
-- path, a link or words), cwd? (the caller's), search_path?, place?
-- Only the leaf reader plays, whatever setup's file_viewer says.
function Reader.play(ctx, args)
    core.require_local(ctx)
    local target = args.target
    if target:find("[\r\n]") or not target:find("%S") then
        error("play takes a file, a link or words on one line", 0)
    end
    local cwd = args.cwd or core.caller_cwd(ctx)
    if target:match("^/") then
        local unreadable = core.unreadable(target)
        if unreadable then error(unreadable, 0) end
        cwd = target:match("^(.*)/[^/]*$")
        if cwd == "" then cwd = "/" end
    end
    local leaf = Viewer.find_executable("leaf", args.search_path)
    local help = leaf and Viewer.probe_help(leaf) or ""
    if not Viewer.is_leaf_reader(leaf or "", function() return help end) then
        error("beside play needs the leaf from leaf.dipxsy.app", 0)
    end
    if not help:find("leaf play", 1, true) then
        error("playing music needs a newer leaf (leaf upgrade)", 0)
    end
    local strip, column
    local cols, rows = core.caller_size(ctx)
    local fits_column = cols and cols >= Reader.music_cols + Layout.min_cols
    local fits_strip = rows and rows >= Reader.music_rows + Layout.min_rows
    local place = args.place
    if not place and fits_column and fits_strip then
        place = Reader.music_cols / cols < Reader.music_rows / rows and "right" or "below"
    end
    if place == "right" then
        column = fits_column and Reader.music_cols or nil
    elseif place == "below" or fits_strip then
        strip = fits_strip and Reader.music_rows or nil
    elseif fits_column then
        column = Reader.music_cols
    end
    local block_id, note = Panes.open_beside(ctx, {
        label = "music",
        detail = Reader.play_detail(target),
        argv = { leaf, "play", target },
        cwd = cwd,
        place = args.place,
        bar_rows = strip,
        bar_cols = column,
    })
    return { block_id = block_id, note = note }
end

return Reader
