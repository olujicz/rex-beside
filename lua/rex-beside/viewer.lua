-- rex-beside: Markdown viewers: which one to use, found on the caller's PATH, or a
-- desktop app.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local exec_ok = core.exec_ok

-- Absolute path of an installed program, looked up on search_path (the
-- caller's PATH) when given, else the server's. Either may be short, so
-- common install directories are searched after it, in one `which`.
function I.find_executable(name, search_path)
    local home = os.getenv("HOME") or ""
    local dirs = table.concat({
        search_path or os.getenv("PATH") or "",
        "/opt/homebrew/bin",
        "/usr/local/bin",
        home .. "/.local/bin",
        "/home/linuxbrew/.linuxbrew/bin",
        home .. "/.cargo/bin",
        home .. "/go/bin",
        home .. "/.nix-profile/bin",
        home .. "/.local/share/mise/shims",
        "/usr/bin",
        "/bin",
    }, ":")
    local ok, result = exec_ok({ "/usr/bin/which", name }, { env = { PATH = dirs } })
    if ok then return (result.stdout:gsub("\n$", "")) end
end

-- Tried in order; bin/beside has the same list for use outside Rex.
local auto_viewers = {
    { "leaf", "-w" },
    { "glow", "-t" },
    { "bat", "--paging=always", "-l", "md" },
    { "less" },
}

function I.with_path(argv, path)
    local out = { path }
    for i = 2, #argv do
        out[#out + 1] = argv[i]
    end
    return out
end

function I.explicit_terminal(argv, find)
    local path = argv[1]:find("/", 1, true) and argv[1] or find(argv[1])
    if not path then error("markdown viewer not found: " .. argv[1], 0) end
    return { kind = "terminal", argv = I.with_path(argv, path) }
end

function I.app_value(v)
    if v == true or v == "true" then return true end
    return v
end

-- Picks the viewer. layers.call = { viewer?, app? } (strings, from one call
-- or the environment); layers.config = setup's markdown_viewer (an argv list
-- or { app = … }). The first layer that sets anything wins; with none,
-- auto-detect a terminal viewer. find(name) returns a path or nil.
-- An auto-picked leaf starts through leaf.sh, which gives it a theme
-- matching light or dark mode unless the user chose one.
function I.resolve_viewer(layers, find)
    local call_layer = layers.call or {}
    if call_layer.viewer or call_layer.app then
        if call_layer.viewer and call_layer.app then
            error("set either a viewer or an app, not both", 0)
        end
        if call_layer.app then return { kind = "app", app = I.app_value(call_layer.app) } end
        return I.explicit_terminal(I.parse_command(call_layer.viewer), find)
    end
    local config = layers.config
    if config then
        if config.app and config[1] then error("set either a viewer or an app, not both", 0) end
        if config.app then return { kind = "app", app = I.app_value(config.app) } end
        if config[1] then return I.explicit_terminal(config, find) end
    end
    for _, argv in ipairs(auto_viewers) do
        local path = find(argv[1])
        if path and argv[1] == "leaf" then
            return { kind = "terminal", argv = { "/bin/sh", I.leaf_script, path, "-w" } }
        end
        if path then return { kind = "terminal", argv = I.with_path(argv, path) } end
    end
    return { kind = "terminal", argv = { "/usr/bin/less" } }
end

-- The command that opens file in a desktop app. app == true means the
-- system's default app for the file.
function I.app_command(os_name, app, file, find)
    if os_name == "Darwin" then
        if app == true then return { "/usr/bin/open", file } end
        return { "/usr/bin/open", "-a", app, file }
    elseif os_name == "Linux" then
        if app == true then return { "xdg-open", file } end
        -- Started in the background, so a missing app would fail silently:
        -- look it up first.
        local path = (find or I.find_executable)(app)
        if not path then error("markdown app not found: " .. app, 0) end
        return { "/bin/sh", "-c", '"$0" "$1" >/dev/null 2>&1 &', path, file }
    end
    error("desktop app mode supports macOS and Linux", 0)
end

-- True when a Rex app window is connected over the local socket, i.e. a
-- person is looking at this machine's screen.
function I.has_local_app_client(list)
    for _, c in ipairs(list and list.clients or {}) do
        if
            c.connection_state == "connected"
            and c.info
            and c.info.kind == "app"
            and c.principal
            and c.principal.transport == "unix"
        then
            return true
        end
    end
    return false
end
