-- rex-beside: setup{} options, checked with warnings instead of errors, and the report
-- behind beside doctor.
local core = require("rex-beside.core")
local M = core.M
local Config = core.module("config")
local Editor = core.module("editor")
local Review = core.module("review")
local State = core.module("state")
local Viewer = core.module("viewer")

local default_ratio = 45
Config.default_ratio = default_ratio

-- What agents use on their own, as the skill's sections name them. All are
-- on; setup{ agent = { NAME = false } } turns one off, and agents then use
-- it only when the user asks for a pane.
local agent_features = {
    { "changes", "show your changes and diffs with beside review" },
    { "plans", "plans and reports you write in the Markdown pane" },
    { "output", "dev servers, tests and logs in a pane to watch" },
    { "slow_work", "a pane for work that takes a while (-w --timeout, beside watch)" },
    { "cowork", "work with the user in a shared shell for deploys and production changes" },
    { "files", "open files for the user with beside edit or view" },
    { "agents", "check for other agents before editing; clean up worktrees" },
    { "threads", "hand off a conversation or resume a captured thread" },
}
local known_features = {}
for _, f in ipairs(agent_features) do
    known_features[f[1]] = true
end

local function check_agent(v, warn)
    if type(v) ~= "table" then
        warn("agent must be a table of features; leaving all on")
        return nil
    end
    local agent = {}
    for name, on in pairs(v) do
        if not known_features[name] then
            warn("unknown agent feature " .. tostring(name))
        elseif type(on) ~= "boolean" then
            warn(("agent.%s must be true or false; leaving it on"):format(name))
        else
            agent[name] = on
        end
    end
    return agent
end

-- The features turned off in config, in the order the skill lists them.
function Config.features_off(config)
    local agent, off = config.agent or {}, {}
    for _, f in ipairs(agent_features) do
        if agent[f[1]] == false then off[#off + 1] = f[1] end
    end
    return off
end

-- What --features prints: NAME, on or off, and what it covers, one
-- tab-separated line per feature.
function Config.features_report(config)
    local agent, lines = config.agent or {}, {}
    for i, f in ipairs(agent_features) do
        lines[i] = table.concat({ f[1], agent[f[1]] == false and "off" or "on", f[2] }, "\t")
    end
    return table.concat(lines, "\n")
end

-- The configuration from setup's options. A bad or unknown option is
-- reported through warn(message) and left at its default, so a typo never
-- stops the rest of init.lua from loading.
function Config.check_config(opts, warn)
    local config = { ratio = default_ratio }
    if type(opts) ~= "table" then
        if opts ~= nil then warn("setup takes a table of options") end
        return config
    end
    for k, v in pairs(opts) do
        if k == "ratio" then
            if type(v) == "number" and v >= 1 and v <= 99 then
                config.ratio = v
            else
                warn("ratio must be a number from 1 to 99; using " .. default_ratio)
            end
        elseif k == "review_ratio" then
            if type(v) == "number" and v >= 1 and v <= 99 then
                config.review_ratio = v
            else
                warn("review_ratio must be a number from 1 to 99; using ratio")
            end
        elseif k == "markdown_viewer" then
            if core.is_string_list(v) then
                config.markdown_viewer = v
            else
                warn("markdown_viewer must be a list of strings; ignoring it")
            end
        elseif k == "file_viewer" then
            if core.is_string_list(v) then
                config.file_viewer = v
            else
                warn("file_viewer must be a list of strings; ignoring it")
            end
        elseif k == "review_tool" then
            if type(v) == "string" or (type(v) == "table" and Review.custom_review_tool(v)) then
                config.review_tool = v
            else
                warn(
                    "review_tool must be a tool name or a table with open, comments and scopes;"
                        .. " ignoring it"
                )
            end
        elseif k == "agent" then
            config.agent = check_agent(v, warn)
        else
            warn("unknown option " .. tostring(k))
        end
    end
    return config
end

-- What --doctor reports: the module's version and what it would use.
-- args: search_path, visual and editor from the caller.
function Config.info(args)
    local config = M.config or {}
    local function find(name) return Viewer.find_executable(name, args.search_path) end
    local ok, viewer = pcall(Viewer.resolve_viewer, config.markdown_viewer, find)
    local ok_reader, reader = pcall(Viewer.resolve_reader, config.file_viewer, find)
    local ok_editor, editor = pcall(Editor.resolve_editor, args, find)
    local ok_review, review = pcall(Review.resolve_review_tool, config.review_tool, find)
    local editor_text
    if ok_editor then
        editor_text = table.concat(editor.argv, " ")
            .. (editor.nvim and " (shared Neovim)" or " (one editor pane)")
    end
    local info = {
        version = M.version,
        protocol = M.protocol,
        brief_handoff = true,
        ratio = config.ratio,
        review_ratio = config.review_ratio or config.ratio,
        viewer = ok and table.concat(viewer, " ") or ("error: " .. tostring(viewer)),
        editor = editor_text or ("error: " .. tostring(editor)),
        review = ok_review and (tostring(review.name or review.path) .. " (" .. review.path .. ")")
            or ("error: " .. tostring(review)),
        state = State.state_path(),
        state_error = State.state_error() or "",
        features = Config.features_report(config),
        features_off = table.concat(Config.features_off(config), ", "),
        warnings = table.concat(M.warnings or {}, "; "),
        atuin = find("atuin") or "",
        reader = ok_reader and table.concat(reader, " ") or ("error: " .. tostring(reader)),
    }
    -- bin/beside reads these as one line each, by position: a newline in
    -- one (an error message, a path) would shift every field after it.
    -- features is the one meant to span lines.
    for k, v in pairs(info) do
        if type(v) == "string" and k ~= "features" then info[k] = core.printable(v) end
    end
    return info
end

return Config
