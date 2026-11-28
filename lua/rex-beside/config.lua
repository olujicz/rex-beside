-- rex-beside: setup{} options, checked with warnings instead of errors, and the report
-- behind beside --doctor and --layout.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local places = core.places

local defaults = { ratio = 45, place = "right", layout = "auto" }

-- setup's keys option: binding name -> the action it binds.
I.key_actions = {
    pick_markdown = "beside_markdown",
    close_side_panes = "beside_close",
    arrange = "beside_arrange",
}

function I.is_viewer(v)
    if type(v) ~= "table" then return false end
    if v.app ~= nil then return v.app == true or type(v.app) == "string" end
    return I.is_string_list(v)
end

-- The configuration from setup's options. A bad or unknown option is
-- reported through warn(message) and left at its default, so a typo never
-- stops the rest of init.lua from loading.
function I.check_config(opts, warn)
    local config =
        { ratio = defaults.ratio, place = defaults.place, layout = defaults.layout, keys = {} }
    if type(opts) ~= "table" then
        if opts ~= nil then warn("setup takes a table of options") end
        return config
    end
    for k, v in pairs(opts) do
        if k == "ratio" then
            if type(v) == "number" and v > 0 and v < 100 then
                config.ratio = v
            else
                warn("ratio must be a number between 0 and 100; using " .. defaults.ratio)
            end
        elseif k == "place" then
            if places[v] then
                config.place = v
            else
                warn("place must be right, below, left or above; using " .. defaults.place)
            end
        elseif k == "layout" then
            if I.layouts[v] then
                config.layout = v
                config.layout_set = true
            else
                warn("layout must be auto, column, row, mixed or split; using " .. defaults.layout)
            end
        elseif k == "status" then
            if type(v) == "boolean" then
                config.status = v
            else
                warn("status must be true or false; using true")
            end
        elseif k == "markdown_viewer" then
            if I.is_viewer(v) then
                config.markdown_viewer = v
            else
                warn("markdown_viewer must be a list of strings or { app = ... }; ignoring it")
            end
        elseif k == "editor" then
            if I.is_string_list(v) then
                config.editor = v
            else
                warn("editor must be a list of strings; ignoring it")
            end
        elseif k == "keys" then
            if type(v) ~= "table" then
                warn("keys must be a table; ignoring it")
            else
                for name, chord in pairs(v) do
                    if not I.key_actions[name] then
                        warn("unknown key binding " .. tostring(name))
                    elseif type(chord) ~= "string" then
                        warn("keys." .. name .. ' must be a string such as "ctrl+cmd+m"')
                    else
                        config.keys[name] = chord
                    end
                end
            end
        else
            warn("unknown option " .. tostring(k))
        end
    end
    return config
end

-- What --doctor reports: the module's version, settings and chosen viewer.
-- env holds the caller's beside_editor, visual and editor, for the editor.
function I.info(search_path, ctx, args_layout, env)
    local config = M.config or {}
    local layout = args_layout or config.layout or "auto"
    if layout == "auto" and ctx and ctx.block_id then
        local cols, rows = I.caller_size(ctx)
        if cols then
            layout = ("auto (here: %s, for %dx%d)"):format(I.auto_layout(cols, rows), cols, rows)
        end
    end
    local ok, viewer = pcall(
        I.resolve_viewer,
        { config = config.markdown_viewer },
        function(name) return I.find_executable(name, search_path) end
    )
    local viewer_text
    if not ok then
        viewer_text = "error: " .. tostring(viewer)
    elseif viewer.kind == "app" then
        viewer_text = "app " .. (viewer.app == true and "(default)" or tostring(viewer.app))
    elseif viewer.argv[2] == I.leaf_script then
        viewer_text = viewer.argv[3]
            .. " -w (your leaf theme, else arctic or ocean to match light/dark)"
    else
        viewer_text = table.concat(viewer.argv, " ")
    end
    env = env or {}
    local ok_editor, editor = pcall(I.resolve_editor, {
        env = env.beside_editor,
        config = config.editor,
        visual = env.visual,
        editor = env.editor,
    }, function(name) return I.find_executable(name, search_path) end)
    local editor_text
    if not ok_editor then
        editor_text = "error: " .. tostring(editor)
    else
        editor_text = table.concat(editor.argv, " ")
            .. (editor.nvim and " (shared Neovim)" or " (one pane per file)")
    end
    -- What --layout reports: the setting and who set it, what auto picks
    -- here, and the layout this tab's side panes already use.
    local setting = args_layout or config.layout or "auto"
    local cols, rows, auto_pick, tab_layout, tab_panes
    if ctx and ctx.block_id then
        cols, rows = I.caller_size(ctx)
        auto_pick = I.auto_layout(cols, rows)
        local ok_tab, st = pcall(I.tab_state, ctx)
        tab_panes = 0
        for _, e in pairs(ok_tab and st.tab or {}) do
            tab_panes = tab_panes + 1
            tab_layout = tab_layout or e.layout
        end
    end
    return {
        version = M.version,
        place = config.place,
        ratio = config.ratio,
        layout = layout,
        setting = setting,
        setting_source = args_layout and "env" or (config.layout_set and "setup" or "default"),
        auto_pick = auto_pick,
        size = cols and (cols .. "x" .. rows) or nil,
        tab_layout = tab_layout or "none",
        tab_panes = tab_panes,
        viewer = viewer_text,
        editor = editor_text,
        state = I.state_path(),
        warnings = table.concat(M.warnings or {}, "; "),
    }
end
