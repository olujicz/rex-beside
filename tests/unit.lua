-- Unit tests for rex-beside's pure helpers. Run: rex do tests/unit.lua
-- Prints "ok" when every assertion holds; any failure raises an error.
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
local repo = here:gsub("/tests$", "")
package.path = repo .. "/lua/?.lua;" .. repo .. "/lua/?/init.lua;" .. package.path

local I = require("rex-beside")._internal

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
eq(
    I.resolve_viewer({}, all),
    { argv = { "/bin/sh", I.leaf_script, "/bin/leaf", "-w" }, kind = "terminal" },
    "auto picks leaf first"
)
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
eq({ c, w }, { { keys = {}, layout = "auto", place = "right", ratio = 45 }, {} }, "no options")
c, w = config_of({ ratio = 30, place = "below", keys = { pick_markdown = "ctrl+m" } })
eq(
    { c, w },
    { { keys = { pick_markdown = "ctrl+m" }, layout = "auto", place = "below", ratio = 30 }, {} },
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
c, w = config_of({ layout = "mixed" })
eq({ c.layout, w }, { "mixed", {} }, "layout option")
c, w = config_of({ layout = "grid" })
eq({ c.layout, #w }, { "auto", 1 }, "bad layout falls back")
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

-- auto_layout: mixed on very large panes, column when wide, row when tall.
eq({
    I.auto_layout(220, 60),
    I.auto_layout(193, 54),
    I.auto_layout(120, 50),
    I.auto_layout(100, 24),
    I.auto_layout(nil, nil),
}, { "mixed", "column", "row", "column", "column" }, "auto layout")

-- group_for: which group a pane joins, and where that group sits.
eq({ I.group_for("column", "tests") }, { "side", "right" }, "column")
eq({ I.group_for("column", "tests", "left") }, { "side", "left" }, "column left")
eq({ I.group_for("column", "tests", "below") }, { "side", "right" }, "column ignores below")
eq({ I.group_for("row", "tests") }, { "side", "below" }, "row")
eq({ I.group_for("row", "tests", "above") }, { "side", "above" }, "row above")
eq({ I.group_for("mixed", "markdown") }, { "docs", "right", true }, "mixed docs")
eq({ I.group_for("mixed", "tests") }, { "commands", "below" }, "mixed commands")

-- leaf_rects and balance_steps on a caller with a column of three panes,
-- built by splitting the last pane each time.
local function leaf(id, y, h) return { block_id = id, rect = { 0.55, y, 0.45, h } } end
local tree = {
    split = {
        direction = "horizontal",
        before = { block_id = "me", rect = { 0, 0, 0.55, 1 } },
        after = {
            split = {
                direction = "vertical",
                before = leaf("a", 0, 0.5),
                after = {
                    split = {
                        direction = "vertical",
                        before = leaf("b", 0.5, 0.3),
                        after = leaf("c", 0.8, 0.2),
                    },
                },
            },
        },
    },
}
local rects = I.leaf_rects(tree)
eq({ rects.me[1], rects.a[2], rects.c[2] }, { 0, 0, 0.8 }, "leaf rects")
eq(I.balance_steps(tree, { "a", "b", "c" }, "vertical"), {
    { after = "b", before = "a", ratio = 1 / 3 },
    { after = "c", before = "b", ratio = 0.5 },
}, "balance a column of three")
eq(I.balance_steps(tree, { "a" }, "vertical"), {}, "one pane needs no balancing")
tree.split.split_id = "outer"
tree.split.after.split.split_id = "column"
tree.split.after.split.after.split.split_id = "inner"
eq(I.enclosing_split(tree, { "b", "c" }), "inner", "enclosing two neighbours")
eq(I.enclosing_split(tree, { "a", "c" }), "column", "enclosing the column")
eq(I.enclosing_split(tree, { "me", "b" }), "outer", "enclosing caller and a pane")
eq(I.enclosing_split(tree, { "me", "zz" }), nil, "enclosing a missing block")
eq(I.balance_steps(tree, { "a", "b" }, "horizontal"), {}, "wrong direction finds no split")

-- wrap_command: run.sh around a command, unless status is off.
local mod = require("rex-beside")
local wrapped = I.wrap_command("tests", { "npm", "test" })
eq(
    { wrapped[1], wrapped[2], wrapped[3], wrapped[5], wrapped[6] },
    { "/bin/sh", I.run_script, "tests", "npm", "test" },
    "wrapped command"
)
eq(I.run_script:match("/run%.sh$") ~= nil, true, "run.sh beside the module")
local before = mod.config
mod.config = { status = false }
eq(I.wrap_command("tests", { "npm", "test" }), { "npm", "test" }, "status off")
mod.config = before
c, w = config_of({ status = false })
eq({ c.status, w }, { false, {} }, "status option")
c, w = config_of({ status = "no" })
eq({ c.status, #w }, { nil, 1 }, "bad status warns")

-- label_for: a short label for a command typed in the palette.
eq(
    {
        I.label_for("npm run dev"),
        I.label_for("cargo test --release"),
        I.label_for("python3 -m http.server 8000"),
        I.label_for("go run ./cmd/api"),
        I.label_for("/usr/local/bin/redis-server --port 7000"),
        I.label_for("tail -f log/development.log"),
        I.label_for("make"),
        I.label_for("   "),
    },
    { "dev", "test", "http.server", "api", "redis-server", "tail", "make", "cmd" },
    "labels from commands"
)

-- pane_items: label, detail and state; Markdown gets the document icon.
eq(
    I.pane_items({
        { label = "tests", state = "error", detail = "Exit 1 after 3s", id = "b1" },
        { label = "markdown", state = "running", detail = "", id = "b2" },
    }),
    {
        {
            detail = "error",
            icon = "terminal",
            id = "b1",
            subtitle = "Exit 1 after 3s",
            title = "tests",
        },
        { detail = "running", icon = "document", id = "b2", title = "markdown" },
    },
    "pane items"
)

-- layout_items: the current layout is marked, and auto says what it picks.
local layouts = I.layout_items("row", "column")
eq(
    { layouts[2].id, layouts[2].detail, layouts[1].detail },
    { "row", "current", nil },
    "current layout"
)
eq(layouts[4].subtitle, "Pick for this pane's size (now column)", "auto's pick")

-- markdown_detail: the file a Markdown pane shows, for --status.
eq(
    {
        I.markdown_detail("/home/z/proj/PLAN.md", "/home/z"),
        I.markdown_detail("/srv/docs/a.md", "/home/z"),
        I.markdown_detail("/tmp/rex-beside-501/stdin-block_1.md", "/home/z"),
    },
    { "Showing ~/proj/PLAN.md", "Showing /srv/docs/a.md", "Showing piped Markdown" },
    "markdown detail"
)

-- resolve_viewer: an auto-picked leaf starts through leaf.sh, which picks
-- its theme; an explicit viewer is used as given.
eq(I.resolve_viewer({}, all).argv, { "/bin/sh", I.leaf_script, "/bin/leaf", "-w" }, "auto leaf")
eq(I.leaf_script:match("/leaf%.sh$") ~= nil, true, "leaf.sh beside the module")
eq(
    I.resolve_viewer({ config = { "leaf", "-w" } }, all).argv,
    { "/bin/leaf", "-w" },
    "explicit leaf untouched"
)

-- Editing: targets, which editor, and the commands that open files.
local no = function() return false end
eq(I.parse_target("src/app.ts:42", "/p", no), { line = 42, path = "/p/src/app.ts" }, "file:line")
eq(
    I.parse_target("app.ts:42:7", "/p", no),
    { col = 7, line = 42, path = "/p/app.ts" },
    "file:line:col"
)
eq(I.parse_target("/abs/x.md", "/p", no), { path = "/abs/x.md" }, "absolute, no line")
eq(
    I.parse_target("a:12", "/p", function(p) return p == "/p/a:12" end),
    { path = "/p/a:12" },
    "existing name with a colon"
)
eq(
    I.parse_target("notes.md:", "/p", no),
    { path = "/p/notes.md:" },
    "trailing colon is part of the name"
)
local nvim_find = finder({ "nvim", "vi", "hx" })
eq(
    I.resolve_editor({ env = "hx", config = { "vi" }, visual = "nvim" }, nvim_find),
    { argv = { "/bin/hx" }, nvim = false },
    "env wins"
)
eq(
    I.resolve_editor({ config = { "nvim", "-u", "NONE" }, visual = "vi" }, nvim_find),
    { argv = { "/bin/nvim", "-u", "NONE" }, nvim = true },
    "config next"
)
eq(
    I.resolve_editor({ visual = "nvim", editor = "vi" }, nvim_find).nvim,
    true,
    "VISUAL before EDITOR"
)
eq(
    I.resolve_editor({}, nvim_find),
    { argv = { "/bin/nvim" }, nvim = true },
    "nvim when nothing is set"
)
eq(
    I.resolve_editor({}, finder({ "vi" })),
    { argv = { "/bin/vi" }, nvim = false },
    "vi without nvim"
)
eq(
    I.nvim_start_argv({ "/bin/nvim" }, "/s/sock", { { path = "/p/a b.md", line = 3 } }),
    { "/bin/nvim", "--listen", "/s/sock", "+3", "/p/a b.md" },
    "start at a line"
)
eq(
    I.plain_editor_argv({ "/bin/hx" }, { path = "/p/x", line = 9 }),
    { "/bin/hx", "+9", "/p/x" },
    "plain +line"
)
eq(I.plain_editor_argv({ "/bin/hx" }, { path = "/p/x" }), { "/bin/hx", "/p/x" }, "plain, no line")
local expr = I.nvim_open_expr({ path = "/p/my notes #1.md", line = 4, col = 2 })
eq(
    expr:find("fnameescape", 1, true) ~= nil and expr:find("drop", 1, true) ~= nil,
    true,
    "drop with fnameescape"
)
eq(I.edit_label("/p/a/app.ts", {}), "edit:app.ts", "label")
eq(
    I.edit_label("/p/b/app.ts", { ["edit:app.ts"] = true }),
    "edit:app.ts~b",
    "label with the parent folder when taken"
)
c, w = config_of({ editor = { "nvim" } })
eq({ c.editor, w }, { { "nvim" }, {} }, "editor option")
c, w = config_of({ editor = "nvim" })
eq({ c.editor == nil, #w }, { true, 1 }, "editor must be a list")

eq({ I.group_for("mixed", "editor") }, { "docs", "right", true }, "editor joins docs")
eq({ I.group_for("mixed", "edit:x") }, { "docs", "right", true }, "per-file editor joins docs")

return "ok"
