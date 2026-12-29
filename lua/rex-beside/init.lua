-- rex-beside: run a command or show Markdown in a pane beside the caller's
-- Rex pane, without taking focus. Load with require("rex-beside").setup{}.
local core = require("rex-beside.core")
local M = core.M
local Agents = core.module("agents")
local Config = core.module("config")
local Cowork = core.module("cowork")
local Editor = core.module("editor")
local Markdown = core.module("markdown")
local News = core.module("news")
local Palette = core.module("palette")
local Panes = core.module("panes")
local Reader = core.module("reader")
local Review = core.module("review")
local Threads = core.module("threads")
for _, part in ipairs({
    "state",
    "layout",
    "panes",
    "viewer",
    "markdown",
    "reader",
    "palette",
    "config",
    "editor",
    "agents",
    "review",
    "cowork",
    "threads",
    "news",
}) do
    require("rex-beside." .. part)
end

local registered = false

local category = "Beside"

local keywords = "rex-beside pane split side beside markdown"

-- The actions setup registers, all in the Beside palette group. keywords
-- adds words to the ones every action has.
local actions = {
    {
        name = "beside_run",
        title = "Run Command Beside…",
        description = "Runs a command in a pane beside the calling pane without taking focus; with watch=1, again and again until it settles.",
        args = {
            label = "string?",
            argv = "string?",
            keep = "string?",
            cwd = "string?",
            place = "string?",
            watch = "string?",
            every = "string?",
            timeout = "string?",
            until_check = "string?",
            fail_check = "string?",
            progress_check = "string?",
            bar = "string?",
            search_path = "string?",
            force = "string?",
            asks = "string?",
        },
        run = function(actx, args)
            if not args.argv then
                if Palette.interactive(actx) then return Palette.run_prompt(actx) end
                error("label and argv are required", 0)
            end
            if not args.label or args.label == "" then error("label is required", 0) end
            local argv, keep, message = core.decode_argv(args.argv), core.truthy(args.keep), nil
            -- A hidden pane is kept only when asked: a watch that settles
            -- closes, as a run that succeeds does.
            local hidden_keep = keep
            if core.truthy(args.watch) then
                argv, message = Panes.watch_argv(args.label, argv, args, actx)
                keep = true
            end
            local block_id, note = Panes.open_beside(actx, {
                label = args.label,
                argv = argv,
                message = message,
                path = args.search_path,
                force = core.truthy(args.force),
                keep = keep,
                hidden_keep = hidden_keep,
                -- What asks the user something stays in view.
                hideable = not core.truthy(args.asks),
                wrap = true,
                asks = core.truthy(args.asks),
                cwd = args.cwd,
                place = args.place,
                bar_rows = core.truthy(args.watch) and core.truthy(args.bar) and Panes.bar_rows
                    or nil,
            })
            return { block_id = block_id, note = note }
        end,
    },
    {
        name = "beside_markdown",
        title = "Show Markdown Beside…",
        description = "Shows a Markdown file beside the calling pane; from the palette, picks one in this repository, the most recently changed first.",
        args = {
            path = "string?",
            search_path = "string?",
            place = "string?",
            heading = "string?",
        },
        run = function(actx, args)
            if not args.path then
                if Palette.interactive(actx) then return Markdown.show_markdown_pick(actx) end
                error("path is required", 0)
            end
            return Markdown.show_markdown(actx, args)
        end,
    },
    {
        name = "beside_view",
        title = "View File Beside…",
        description = "Shows a file, web page or database (PDF, EPUB, Office files, CSV, SQLite, PostgreSQL URLs, pictures, 3D models, whiteboards, designs, Markdown, code) in leaf beside the calling pane; from the palette, opens leaf's own picker in your folder.",
        keywords = "view viewer reader leaf pdf epub document web database sqlite postgres csv",
        -- A full JSON Schema: in the short form, Rex takes the argument named
        -- type for the schema's own type and refuses key bindings.
        args = {
            type = "object",
            additionalProperties = false,
            properties = {
                target = { type = "string" },
                cwd = { type = "string" },
                search_path = { type = "string" },
                place = { type = "string" },
                pgpassword = { type = "string" },
                type = { type = "string" },
                heading = { type = "string" },
            },
        },
        run = function(actx, args)
            if not args.target then
                if Palette.interactive(actx) then return Reader.view_pick(actx, args) end
                error("target is required", 0)
            end
            return Reader.view(actx, args)
        end,
    },
    {
        name = "beside_play",
        title = "Play Music Beside…",
        description = "Plays an audio file, a YouTube, SoundCloud, Bandcamp or Spotify link, or the best match for some words in leaf beside the calling pane.",
        keywords = "play music audio song youtube soundcloud bandcamp spotify leaf",
        args = {
            target = "string?",
            cwd = "string?",
            search_path = "string?",
            place = "string?",
        },
        run = function(actx, args)
            if not args.target then
                if Palette.interactive(actx) then return Palette.play_prompt(actx, args) end
                error("target is required", 0)
            end
            return Reader.play(actx, args)
        end,
    },
    {
        name = "beside_edit",
        title = "Edit File Beside…",
        description = "Opens files in your editor beside the calling pane, at a line; Neovim is shared, so unsaved changes stay. From the palette, picks a file, the most recently changed first.",
        keywords = "edit editor neovim file",
        args = {
            targets = "string?",
            cwd = "string?",
            search_path = "string?",
            focus = "string?",
            visual = "string?",
            editor = "string?",
            place = "string?",
        },
        run = function(actx, args)
            if not args.targets then
                if Palette.interactive(actx) then return Palette.edit_pick(actx, args) end
                error("targets is required", 0)
            end
            return Editor.edit(actx, {
                targets = core.decode_argv(args.targets),
                cwd = args.cwd,
                search_path = args.search_path,
                focus = args.focus ~= "0",
                visual = args.visual,
                editor = args.editor,
                place = args.place,
            })
        end,
    },
    {
        name = "beside_review",
        title = "Review Changes Beside…",
        description = "Opens your review tool (leaf or tuicr) on this repository's uncommitted changes beside the calling pane; from the palette, asks which changes: uncommitted, staged (when the tool can) or this branch against main.",
        keywords = "review diff leaf tuicr comments",
        args = {
            scope = "string?",
            revset = "string?",
            base = "string?",
            cwd = "string?",
            search_path = "string?",
            focus = "string?",
            place = "string?",
        },
        run = function(actx, args)
            if
                not args.scope
                and not args.revset
                and not args.base
                and Palette.interactive(actx)
            then
                return Palette.review_menu(actx, args)
            end
            return Review.open_review(actx, args)
        end,
    },
    {
        name = "beside_review_comments",
        title = "Review Comments",
        description = "Returns the comments from the review rex-beside last opened for this repository.",
        args = {
            cwd = "string?",
            search_path = "string?",
            all = "string?",
            if_closed = "string?",
            block = "string?",
        },
        run = function(actx, args) return Review.review_comments(actx, args) end,
    },
    {
        name = "beside_news",
        title = "Pane News",
        description = "Returns which panes the calling pane opened have ended since it last asked, with setup's wake feature on.",
        args = { seen = "string?" },
        run = function(actx, args) return News.news(actx, args) end,
    },
    {
        name = "beside_close",
        title = "Close Side Panes…",
        description = "Closes the panes rex-beside opened in this tab; from the palette, asks which: the finished ones, all, or one.",
        args = { label = "string?", force = "string?" },
        run = function(actx, args)
            if not args.label and not args.force and Palette.interactive(actx) then
                return Palette.close_menu(actx)
            end
            local closed, note = Panes.close_side_panes(actx, args.label, core.truthy(args.force))
            return { closed = closed, note = note }
        end,
    },
    {
        name = "beside_move",
        title = "Move Side Pane",
        description = "Moves a pane started hidden into view (place right or below) or back into its minimized float (place hidden), keeping its command running.",
        keywords = "move hidden show hide float minimized",
        args = { label = "string?", place = "string?" },
        run = function(actx, args)
            if not args.label or args.label == "" then error("label is required", 0) end
            if not args.place or args.place == "" then error("place is required", 0) end
            local block_id, note = Panes.move_pane(actx, args.label, args.place)
            return { block_id = block_id, note = note }
        end,
    },
    {
        name = "beside_show_hidden",
        title = "Show Hidden Panes…",
        description = "Asks which hidden pane (started with -p hidden) to show, and brings its float into view with the cursor.",
        keywords = "show hidden float minimized restore",
        run = function(actx)
            if not Palette.interactive(actx) then
                error("beside_show_hidden asks which pane to show: run it from the palette", 0)
            end
            return Palette.hidden_menu(actx)
        end,
    },
    {
        name = "beside_status",
        title = "Side Panes…",
        description = "Lists this tab's side panes with what each is doing or how it ended; from the palette, focuses, zooms or closes one.",
        keywords = "status running done error",
        args = { label = "string?" },
        run = function(actx, args)
            if Palette.interactive(actx) then return Palette.panes_menu(actx) end
            return { report = Panes.status(actx, args.label) }
        end,
    },
    {
        name = "beside_agents",
        title = "Other Agents…",
        description = "Lists the other coding agents in Rex, where they work, whether they share your git checkout and why one is blocked; from the palette, focuses the one you pick. With peek (a row number or block ID), prints the end of that agent's screen without touching its pane.",
        keywords = "agents parallel worktree blocked peek",
        args = { cwd = "string?", search_path = "string?", peek = "string?" },
        run = function(actx, args)
            if Palette.interactive(actx) then
                return Palette.agents_menu(actx, args.cwd or core.caller_cwd(actx))
            end
            if args.peek then
                local cwd = args.cwd or core.caller_cwd(actx)
                local text, err = Agents.agents_peek(actx, cwd, args.search_path, args.peek)
                return { peek = text, usage = err }
            end
            return {
                report = Agents.agents(actx, args.cwd or core.caller_cwd(actx), args.search_path),
            }
        end,
    },
    {
        name = "beside_cowork",
        title = "Cowork Shell",
        description = "Opens a shared shell on the right of the calling pane, where you run commands and an agent suggests and follows them.",
        keywords = "cowork shared shell production deploy",
        args = { focus = "string?", shell = "string?" },
        run = function(actx, args)
            local focus = Palette.interactive(actx)
            if args.focus then focus = core.truthy(args.focus) end
            local block_id = Cowork.open_cowork(actx, {
                focus = focus,
                shell = args.shell and core.decode_argv(args.shell),
            })
            return { block_id = block_id }
        end,
    },
    {
        name = "beside_cowork_suggest",
        title = "Suggest in the Cowork Shell",
        description = "Types a command at the cowork shell's empty prompt without running it.",
        args = { text = "string" },
        run = function(actx, args) return Cowork.cowork_suggest(actx, args.text) end,
    },
    {
        name = "beside_cowork_next",
        title = "Check the Cowork Shell",
        description = "Reports what is new in the cowork shell since the last report, if anything.",
        run = function(actx) return Cowork.cowork_next(actx) end,
    },
    {
        name = "beside_handoff",
        title = "Hand Off Conversation…",
        description = "Opens a handoff in a side pane: continue or fork a captured conversation with Atuin, or start Claude Code, Codex or Antigravity with a local brief.",
        keywords = "handoff hand off agent conversation thread atuin claude codex agy antigravity",
        args = {
            to = "string?",
            thread = "string?",
            brief = "string?",
            search_path = "string?",
            claude_dir = "string?",
            place = "string?",
            focus = "string?",
        },
        run = function(actx, args)
            if not args.to then
                if Palette.interactive(actx) then return Palette.handoff_menu(actx) end
                error("to is required: claude, codex, agy, pi or opencode", 0)
            end
            return Threads.handoff(actx, {
                to = args.to,
                thread = args.thread,
                brief = args.brief,
                search_path = args.search_path,
                claude_dir = args.claude_dir,
                place = args.place,
                focus = args.focus ~= "0",
            })
        end,
    },
    {
        name = "beside_resume",
        title = "Resume Conversation…",
        description = "Opens an earlier agent conversation Atuin captured (thread: its id; query: words in it) beside the calling pane, in its own agent or in another (to); from the palette, picks one, this folder's first.",
        keywords = "resume continue conversation thread history atuin",
        args = {
            thread = "string?",
            query = "string?",
            to = "string?",
            search_path = "string?",
            claude_dir = "string?",
            place = "string?",
            focus = "string?",
        },
        run = function(actx, args)
            if not args.thread and not args.query then
                if Palette.interactive(actx) then return Palette.resume_pick(actx) end
                error("thread or query is required", 0)
            end
            return Threads.resume_thread(actx, {
                thread = args.thread,
                query = args.query,
                to = args.to,
                search_path = args.search_path,
                claude_dir = args.claude_dir,
                place = args.place,
                focus = args.focus ~= "0",
            })
        end,
    },
    {
        name = "beside_info",
        title = "rex-beside Info",
        description = "Reports rex-beside's version, Markdown viewer, file viewer and editor.",
        args = { search_path = "string?", visual = "string?", editor = "string?" },
        run = function(_, args) return Config.info(args) end,
    },
    {
        name = "beside_doctor",
        title = "rex-beside Doctor",
        description = "Checks the rex-beside module loaded in Rex, what it would use, and Atuin.",
        args = {
            search_path = "string?",
            visual = "string?",
            editor = "string?",
            script_version = "string?",
            script_protocol = "string?",
        },
        run = function(actx, args)
            local report, failed = Config.doctor_report(actx, args)
            return { report = report, failed = failed }
        end,
    },
    {
        name = "beside_atuin_info",
        title = "Atuin Readiness",
        description = "Checks Atuin's local thread lookup and output capture settings.",
        args = { search_path = "string?" },
        run = function(actx, args)
            core.require_local(actx)
            return Threads.probe_atuin(args.search_path)
        end,
    },
}

---@class RexPaneSetupContext
---@field data_dir string? where to keep state (Amber and Rex pass it)

-- Registers rex-beside's actions. Rex runs this on every config load and
-- check, so it only registers: no file writes, no processes.
---@param opts table?
---@param ctx RexPaneSetupContext?
function M.setup(opts, ctx)
    M.warnings = {}
    M.config = Config.check_config(opts, function(message)
        M.warnings[#M.warnings + 1] = message
        rex.log("warn", "beside: " .. message)
    end)
    M.ctx = ctx
    if registered then return M end
    registered = true

    for _, action in ipairs(actions) do
        local spec = {}
        for k, v in pairs(action) do
            spec[k] = v
        end
        spec.category = category
        spec.keywords = keywords .. (action.keywords and " " .. action.keywords or "")
        -- Every result names the module's version and protocol, so
        -- bin/beside can tell when Rex runs a module it can't work with.
        spec.run = function(actx, args)
            local result = action.run(actx, args)
            if type(result) == "table" then
                result.version = result.version or M.version
                result.protocol = result.protocol or M.protocol
            end
            return result
        end
        rex.action(spec)
    end
    return M
end

return M
