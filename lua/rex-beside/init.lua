-- rex-beside: run a command or show Markdown in a pane beside the caller's
-- Rex pane, without taking focus. Load with require("rex-beside").setup{}.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local truthy = core.truthy
for _, part in ipairs({
    "state",
    "layout",
    "panes",
    "viewer",
    "markdown",
    "palette",
    "config",
    "editor",
}) do
    require("rex-beside." .. part)
end

local registered = false

local category = "Beside"

local keywords = "rex-beside pane split side beside markdown"

-- Adds the module's version to an action's result, so bin/beside can tell
-- when it talks to an older or newer module.
function I.versioned(result)
    result.version = M.version
    return result
end

-- The actions setup registers, all in the Beside palette group. keywords
-- adds words to the ones every action has.
local actions = {
    {
        name = "beside_run",
        title = "Run Command Beside…",
        description = "Runs a command in a pane beside the calling pane without taking focus.",
        args = {
            label = "string?",
            argv = "string?",
            ratio = "number?",
            place = "string?",
            layout = "string?",
            keep = "string?",
            cwd = "string?",
        },
        run = function(actx, args)
            if not args.argv then
                if I.interactive(actx) then return I.run_prompt(actx) end
                error("label and argv are required", 0)
            end
            return I.versioned({
                block_id = I.open_beside(actx, {
                    label = args.label,
                    argv = I.decode_argv(args.argv),
                    ratio = args.ratio,
                    place = args.place,
                    layout = args.layout,
                    keep = truthy(args.keep),
                    wrap = true,
                    cwd = args.cwd,
                }),
            })
        end,
    },
    {
        name = "beside_markdown",
        title = "Show Markdown Beside…",
        description = "Shows a Markdown file beside the calling pane; from the palette, picks one in this repository.",
        args = {
            path = "string?",
            viewer = "string?",
            app = "string?",
            ratio = "number?",
            place = "string?",
            layout = "string?",
            search_path = "string?",
        },
        run = function(actx, args)
            if not args.path then
                if I.interactive(actx) then return I.show_markdown_pick(actx) end
                error("path is required", 0)
            end
            return I.versioned(I.show_markdown(actx, args))
        end,
    },
    {
        name = "beside_edit",
        title = "Edit File Beside",
        description = "Opens files in your editor beside the calling pane, at a line; Neovim is shared, so unsaved changes stay.",
        keywords = "edit editor neovim file",
        args = {
            targets = "string",
            cwd = "string?",
            search_path = "string?",
            focus = "string?",
            beside_editor = "string?",
            visual = "string?",
            editor = "string?",
        },
        run = function(actx, args)
            local result = I.edit(actx, {
                targets = I.decode_argv(args.targets),
                cwd = args.cwd,
                search_path = args.search_path,
                focus = args.focus ~= "0",
                beside_editor = args.beside_editor,
                visual = args.visual,
                editor = args.editor,
            })
            return I.versioned(result)
        end,
    },
    {
        name = "beside_close",
        title = "Close Side Panes",
        description = "Closes the panes rex-beside opened in this tab.",
        args = { label = "string?" },
        run = function(actx, args)
            return I.versioned({ closed = I.close_side_panes(actx, args.label) })
        end,
    },
    {
        name = "beside_arrange",
        title = "Arrange Side Panes…",
        description = "Moves this tab's side panes into a layout; without one, re-picks it for the pane's size.",
        keywords = "layout arrange column row mixed",
        args = { layout = "string?" },
        run = function(actx, args)
            if not args.layout and I.interactive(actx) then return I.arrange_menu(actx) end
            local layout, moved = I.arrange(actx, args.layout)
            return I.versioned({ layout = layout, moved = moved })
        end,
    },
    {
        name = "beside_status",
        title = "Side Panes…",
        description = "Lists this tab's side panes with what each is doing or how it ended.",
        keywords = "status running done error",
        args = { label = "string?" },
        run = function(actx, args)
            if I.interactive(actx) then return I.panes_menu(actx) end
            return I.versioned({ report = I.status(actx, args.label), runs = I.runs_dir() })
        end,
    },
    {
        name = "beside_info",
        title = "rex-beside Info",
        description = "Reports rex-beside's version, settings and Markdown viewer.",
        args = {
            search_path = "string?",
            layout = "string?",
            beside_editor = "string?",
            visual = "string?",
            editor = "string?",
        },
        run = function(actx, args) return I.info(args.search_path, actx, args.layout, args) end,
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
    M.config = I.check_config(opts, function(message)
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
        rex.action(spec)
    end

    for name, chord in pairs(M.config.keys) do
        rex.bind(chord, I.key_actions[name])
    end
    return M
end

return M
