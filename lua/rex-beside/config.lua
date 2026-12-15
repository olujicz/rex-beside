-- rex-beside: setup{} options, checked with warnings instead of errors, and the report
-- behind beside doctor.
local core = require("rex-beside.core")
local M = core.M
local Config = core.module("config")
local Editor = core.module("editor")
local Review = core.module("review")
local State = core.module("state")
local Threads = core.module("threads")
local Viewer = core.module("viewer")

local default_ratio = 45
Config.default_ratio = default_ratio

-- What agents use on their own, as the skill's sections name them. All are
-- on; setup{ agent = { NAME = false } } turns one off, and agents then use
-- it only when the user asks for a pane. One marked off_by_default is the
-- other way round: agent = { NAME = true } turns it on.
local agent_features = {
    { "changes", "show your changes and diffs with beside review" },
    { "plans", "plans and reports you write in the Markdown pane" },
    { "output", "dev servers, tests and logs in a pane to watch" },
    { "slow_work", "a pane for work that takes a while (-w --timeout, beside watch)" },
    { "hidden", "background work only you read, in a minimized float (-p hidden)" },
    { "prompts", "commands that ask the user (y/N, passwords, logins) run in a pane they answer" },
    { "cowork", "work with the user in a shared shell for deploys and production changes" },
    { "files", "open files for the user with beside edit or view" },
    { "agents", "check for other agents before editing; clean up worktrees" },
    { "threads", "hand off a conversation or resume a captured thread" },
    {
        "wake",
        "wakes an idle Claude Code session when a pane it opened ends",
        off_by_default = true,
    },
}
local known_features = {}
for _, f in ipairs(agent_features) do
    known_features[f[1]] = f
end

-- Whether the feature name is on in config (nil before setup).
function Config.feature_on(config, name)
    local set = ((config or {}).agent or {})[name]
    if set == nil then return not known_features[name].off_by_default end
    return set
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
            warn(
                ("agent.%s must be true or false; leaving it %s"):format(
                    name,
                    known_features[name].off_by_default and "off" or "on"
                )
            )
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
    local lines = {}
    for i, f in ipairs(agent_features) do
        lines[i] =
            table.concat({ f[1], Config.feature_on(config, f[1]) and "on" or "off", f[2] }, "\t")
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

-- A result field as bin/beside prints it: nil as "", the rest tostring.
local function str(v) return v == nil and "" or tostring(v) end

-- beside doctor's lines about the module loaded in Rex: its version, what
-- it would use, its features, state file and setup{} options, and Atuin.
-- args: as for info, and script_version and script_protocol, those of the
-- calling bin/beside. Each line is "LEVEL TEXT", LEVEL (ok, WARN, FAIL or
-- --) padded to five; a WARN or FAIL ends with its fix. Returns the lines
-- and how many FAIL.
function Config.doctor_report(ctx, args)
    local lines, failed = {}, 0
    local function check(level, text)
        lines[#lines + 1] = ("%-5s %s"):format(level, core.printable(text))
        if level == "FAIL" then failed = failed + 1 end
    end
    local info = Config.info(args)
    local module, script = str(info.version), str(args.script_version)
    if module == script then
        check("ok", "module " .. module .. " loaded in Rex")
    elseif str(info.protocol) == str(args.script_protocol) then
        check(
            "WARN",
            ("module %s loaded in Rex, but this command is %s; fix: rex config reload"):format(
                module,
                script
            )
        )
    else
        check(
            "FAIL",
            ("module %s loaded in Rex, but this command is %s; fix: rex config reload, or update the module"):format(
                module,
                script
            )
        )
    end
    -- A missing file viewer or review tool only warns: both are optional.
    for _, f in ipairs({
        { "viewer", "Markdown viewer", "FAIL" },
        { "reader", "file viewer", "WARN" },
        { "editor", "editor", "FAIL" },
        { "review", "review tool", "WARN" },
    }) do
        local v = str(info[f[1]])
        if v:sub(1, 6) == "error:" then
            if v:sub(1, 7) == "error: " then v = v:sub(8) end
            check(f[3], f[2] .. ": " .. v)
        else
            check("ok", f[2] .. ": " .. v)
        end
    end
    -- One line per feature: name, on or off, what it covers.
    if str(info.features) ~= "" then
        for line in (info.features .. "\n"):gmatch("([^\n]*)\n") do
            local name, on, what = line:match("^([^\t]*)\t?([^\t]*)\t?([^\t]*)")
            lines[#lines + 1] = ("ok    feature %-10s %-4s %s"):format(name, on, what)
        end
    else
        local off = str(info.features_off)
        check(
            "ok",
            "agent features"
                .. (off ~= "" and " off" or "")
                .. ": "
                .. (off ~= "" and off or "all on")
        )
    end
    if str(info.state_error) ~= "" then
        check(
            "WARN",
            ("state file %s is unreadable (%s); fix: none needed, the next beside call moves it aside"):format(
                str(info.state),
                info.state_error
            )
        )
    end
    local ratio, review_ratio = str(info.ratio) .. "%", str(info.review_ratio)
    if review_ratio ~= "" and review_ratio .. "%" ~= ratio then
        ratio = ratio .. " (a review " .. review_ratio .. "%)"
    end
    check("ok", "a new column or row takes " .. ratio .. "; state: " .. str(info.state))
    if str(info.warnings) ~= "" then check("WARN", "setup{} options: " .. info.warnings) end
    if str(info.atuin) == "" then
        check(
            "WARN",
            "atuin not found; install it for captured threads, or use beside handoff --brief FILE AGENT"
        )
        return lines, failed
    end
    check("ok", "atuin: " .. info.atuin)
    local probed, probe = pcall(function()
        core.require_local(ctx)
        return Threads.probe_atuin(args.search_path)
    end)
    if not probed then
        local err = tostring(probe):match("^[^\n]*")
        check("WARN", "Atuin readiness probe failed: beside: " .. err)
        return lines, failed
    end
    local status = str(probe.status)
    if status == "ready" then
        check("ok", "Atuin thread lookup works")
    elseif status == "empty" then
        check(
            "WARN",
            "Atuin thread lookup works but found no captured conversations; use beside handoff --brief FILE AGENT"
        )
    elseif status == "disabled" then
        check(
            "WARN",
            "Atuin thread capture is off; use beside handoff --brief FILE AGENT or enable thread capture"
        )
    elseif status == "error" then
        check(
            "WARN",
            "Atuin thread lookup failed: "
                .. str(probe.detail)
                .. "; check the local Atuin client and daemon, or use beside handoff --brief FILE AGENT"
        )
    else
        check("WARN", "Atuin thread lookup returned an unknown status")
    end
    local capture, output, fork = str(probe.capture), str(probe.output), str(probe.fork)
    if capture ~= "true" and capture ~= "false" then
        check("--", "Atuin thread capture setting could not be read")
    end
    if output == "true" then
        check("ok", "Atuin command output capture is enabled")
    elseif output == "false" then
        check("--", "Atuin command output capture is off; handoff uses thread capture separately")
    else
        check("--", "Atuin command output capture setting could not be read")
    end
    if fork == "true" then
        check("ok", "Atuin resume --fork is available")
    elseif fork == "false" then
        check(
            "WARN",
            "Atuin resume --fork is unavailable; use beside handoff --brief FILE AGENT or update Atuin"
        )
    else
        check("--", "Atuin resume --fork availability could not be checked")
    end
    return lines, failed
end

return Config
