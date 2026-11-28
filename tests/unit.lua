-- Unit tests for rex-pane's pure helpers. Run: rex do tests/unit.lua
-- Prints "ok" when every assertion holds; any failure raises an error.
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
local repo = here:gsub("/tests$", "")
package.path = repo .. "/lua/?.lua;" .. package.path

local I = require("rex-pane")._internal

local function eq(actual, expected, what)
    local a, e = rex.json.encode(actual), rex.json.encode(expected)
    if a ~= e then error(what .. ": expected " .. e .. ", got " .. a, 2) end
end

local function fails(fn, pattern, what, ...)
    local ok, err = pcall(fn, ...)
    if ok then error(what .. ": expected an error", 2) end
    if pattern and not tostring(err):find(pattern, 1, true) then
        error(what .. ": error " .. tostring(err) .. " lacks " .. pattern, 2)
    end
end

-- split_params: where the new pane goes and how much space it gets.
eq(I.split_params("right", 45), { direction = "horizontal", ratio = 0.55, side = "after" }, "right")
eq(I.split_params("left", 30), { direction = "horizontal", ratio = 0.3, side = "before" }, "left")
eq(I.split_params("below", 45), { direction = "vertical", ratio = 0.55, side = "after" }, "below")
eq(I.split_params("above", 25), { direction = "vertical", ratio = 0.25, side = "before" }, "above")
fails(I.split_params, "place must be right, below, left or above", "bad place", "middle", 45)

-- decode_argv: the wrapper's JSON array.
eq(I.decode_argv('["ls","-la","a b"]'), { "ls", "-la", "a b" }, "decode")
fails(I.decode_argv, "argv must be a JSON array of strings", "not an array", '"ls"')
fails(I.decode_argv, "argv must be a JSON array of strings", "empty array", "[]")
fails(I.decode_argv, "argv must be a JSON array of strings", "non-string", "[1]")

-- parse_command: JSON array or space-separated words.
eq(I.parse_command("glow  -p"), { "glow", "-p" }, "split")
eq(I.parse_command('["open","-a","Marked 2"]'), { "open", "-a", "Marked 2" }, "json")

-- viewer_argv: {file} token or path appended.
eq(I.viewer_argv({ "glow", "-t" }, "/x/a.md"), { "glow", "-t", "/x/a.md" }, "append")
eq(
    I.viewer_argv({ "mdcat", "{file}", "--paginate" }, "/x/a.md"),
    { "mdcat", "/x/a.md", "--paginate" },
    "token"
)

-- resolve_viewer: which viewer show_markdown uses.
local function finder(installed)
    local set = {}
    for _, name in ipairs(installed) do
        set[name] = true
    end
    return function(name) return set[name] and ("/bin/" .. name) or nil end
end
local all = finder({ "leaf", "glow", "bat", "less", "mdcat" })

eq(
    I.resolve_viewer({ call = { viewer = "glow -p" }, config = { "bat" } }, all),
    { argv = { "/bin/glow", "-p" }, kind = "terminal" },
    "call beats config"
)
eq(
    I.resolve_viewer({ call = {}, config = { "mdcat", "{file}" } }, all),
    { argv = { "/bin/mdcat", "{file}" }, kind = "terminal" },
    "config viewer"
)
eq(
    I.resolve_viewer({ config = { app = "Marked 2" } }, all),
    { app = "Marked 2", kind = "app" },
    "config app"
)
eq(
    I.resolve_viewer({ call = { app = "true" } }, all),
    { app = true, kind = "app" },
    "call app true"
)
eq(
    I.resolve_viewer({ call = { app = "Typora" }, config = { "glow" } }, all),
    { app = "Typora", kind = "app" },
    "call app beats config viewer"
)
eq(I.resolve_viewer({}, all), { argv = { "/bin/leaf", "-w" }, kind = "terminal" }, "auto leaf")
eq(
    I.resolve_viewer({}, finder({ "glow" })),
    { argv = { "/bin/glow", "-t" }, kind = "terminal" },
    "auto glow"
)
eq(
    I.resolve_viewer({}, finder({ "bat" })),
    { argv = { "/bin/bat", "--paging=always", "-l", "md" }, kind = "terminal" },
    "auto bat"
)
eq(
    I.resolve_viewer({}, finder({})),
    { argv = { "/usr/bin/less" }, kind = "terminal" },
    "auto less fallback"
)
eq(
    I.resolve_viewer({ call = { viewer = "/opt/x/mdv" } }, finder({})),
    { argv = { "/opt/x/mdv" }, kind = "terminal" },
    "absolute viewer path kept"
)
fails(
    I.resolve_viewer,
    "set either a viewer or an app, not both",
    "both in call",
    { call = { viewer = "glow", app = "Typora" } },
    all
)
fails(
    I.resolve_viewer,
    "set either a viewer or an app, not both",
    "both in config",
    { config = { "glow", app = "Typora" } },
    all
)
fails(
    I.resolve_viewer,
    "markdown viewer not found: mdfoo",
    "missing viewer",
    { call = { viewer = "mdfoo" } },
    all
)

-- app_command: how a desktop app opens the file.
eq(
    I.app_command("Darwin", "Marked 2", "/x/a.md"),
    { "/usr/bin/open", "-a", "Marked 2", "/x/a.md" },
    "mac app"
)
eq(I.app_command("Darwin", true, "/x/a.md"), { "/usr/bin/open", "/x/a.md" }, "mac default")
eq(I.app_command("Linux", true, "/x/a.md"), { "xdg-open", "/x/a.md" }, "linux default")
eq(
    I.app_command("Linux", "typora", "/x/a.md", function(n) return "/bin/" .. n end),
    { "/bin/sh", "-c", '"$0" "$1" >/dev/null 2>&1 &', "/bin/typora", "/x/a.md" },
    "linux app"
)
fails(
    I.app_command,
    "desktop app mode supports macOS and Linux",
    "other os",
    "FreeBSD",
    true,
    "/x/a.md"
)
fails(
    I.app_command,
    "markdown app not found: typora",
    "linux missing app",
    "Linux",
    "typora",
    "/x/a.md",
    function() return nil end
)

-- has_local_app_client: is someone watching on the server's machine?
local function client(kind, transport, state)
    return {
        connection_state = state or "connected",
        info = { kind = kind },
        principal = { transport = transport },
    }
end
eq(
    I.has_local_app_client({ clients = { client("cli", "unix"), client("app", "unix") } }),
    true,
    "local app"
)
eq(I.has_local_app_client({ clients = { client("cli", "unix") } }), false, "cli only")
eq(I.has_local_app_client({ clients = { client("app", "tcp") } }), false, "remote app")
eq(
    I.has_local_app_client({ clients = { client("app", "unix", "disconnected") } }),
    false,
    "disconnected app"
)
eq(I.has_local_app_client({ clients = { { connection_state = "connected" } } }), false, "no info")

-- check_config: bad or unknown options warn and keep their defaults.
local function config_of(opts)
    local warnings = {}
    local config = I.check_config(opts, function(m) warnings[#warnings + 1] = m end)
    return config, warnings
end
local c, w = config_of(nil)
eq({ c, w }, { { keys = {}, place = "right", ratio = 45 }, {} }, "no options")
c, w = config_of({ ratio = 30, place = "below", keys = { pick_markdown = "ctrl+m" } })
eq(
    { c, w },
    { { keys = { pick_markdown = "ctrl+m" }, place = "below", ratio = 30 }, {} },
    "good options"
)
c, w = config_of({ markdown_veiwer = { "glow" } })
eq(w, { "unknown option markdown_veiwer" }, "typo warns")
c, w = config_of({ place = "rigth", ratio = 150 })
eq({ c.place, c.ratio, #w }, { "right", 45, 2 }, "bad place and ratio fall back")
c, w = config_of({ markdown_viewer = "glow" })
eq({ c.markdown_viewer == nil, #w }, { true, 1 }, "viewer must be a list")
c, w = config_of({ markdown_viewer = { app = "Marked 2" } })
eq({ c.markdown_viewer, w }, { { app = "Marked 2" }, {} }, "viewer app")
c, w = config_of({ keys = { close_side_panes = 1, nope = "x" } })
eq({ c.keys, #w }, { {}, 2 }, "bad keys warn")
c, w = config_of("x")
eq(w, { "setup takes a table of options" }, "not a table")

-- pick_items: name, folder, untracked marker, and the picker's limit.
local items, title = I.pick_items("/r", { "README.md", "docs/a/b.md" }, { ["docs/a/b.md"] = true })
eq(title, "Show Markdown Beside", "pick title")
eq(items, {
    { icon = "document", id = "/r/README.md", title = "README.md" },
    {
        detail = "??",
        icon = "document",
        id = "/r/docs/a/b.md",
        subtitle = "docs/a",
        title = "b.md",
    },
}, "pick items")
local many = {}
for i = 1, I.pick_limit + 5 do
    many[i] = ("f%d.md"):format(i)
end
items, title = I.pick_items("/r", many, {})
eq({ #items, title }, { I.pick_limit, "Show Markdown Beside (first 2000 of 2005)" }, "pick limit")

return "ok"
