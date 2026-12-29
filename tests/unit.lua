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
eq(I.split_params("below", 30), { direction = "vertical", ratio = 0.7, side = "after" }, "below")
fails(I.split_params, "place must be right or below", "bad place", "left", 45)

-- decode_argv: the wrapper's JSON array.
eq(I.decode_argv('["ls","-la","a b"]'), { "ls", "-la", "a b" }, "decode")
fails(I.decode_argv, "argv must be a JSON array of strings", "not an array", '"ls"')
fails(I.decode_argv, "argv must be a JSON array of strings", "empty array", "[]")
fails(I.decode_argv, "argv must be a JSON array of strings", "non-string", "[1]")

-- words: $EDITOR-style commands.
eq(I.words("code  -w"), { "code", "-w" }, "words")
eq({ I.words("  "), I.words(nil) }, {}, "no words")
eq(I.words("emacsclient -a ''"), { "emacsclient", "-a", "" }, "an empty quoted word")
eq(
    I.words([['/Applications/My Editor/bin/ed' --wait "a \"b\" \\c" d\ e x'y'"z"]]),
    { "/Applications/My Editor/bin/ed", "--wait", 'a "b" \\c', "d e", "xyz" },
    "shell quoting"
)
eq(I.words([[code "unclosed arg]]), { "code", "unclosed arg" }, "an unclosed quote")

-- viewer_argv: {file} token or path appended.
eq(I.viewer_argv({ "glow", "-t" }, "/x/a.md"), { "glow", "-t", "/x/a.md" }, "append")
eq(
    I.viewer_argv({ "mdcat", "{file}", "--paginate" }, "/x/a.md"),
    { "mdcat", "/x/a.md", "--paginate" },
    "token"
)

-- resolve_viewer: setup's viewer, else the first installed.
local function finder(installed)
    local set = {}
    for _, name in ipairs(installed) do
        set[name] = true
    end
    return function(name) return set[name] and ("/bin/" .. name) or nil end
end
local all = finder({ "leaf", "glow", "bat", "less", "mdcat" })
eq(I.resolve_viewer({ "mdcat", "{file}" }, all), { "/bin/mdcat", "{file}" }, "config viewer")
eq(I.resolve_viewer({ "/opt/x/mdv" }, finder({})), { "/opt/x/mdv" }, "absolute path kept")
fails(I.resolve_viewer, "markdown viewer not found: mdfoo", "missing viewer", { "mdfoo" }, all)
-- probe: what leaf --help prints, for each kind of leaf.
local function old_leaf() return "Usage:  leaf [OPTIONS] [file.md|directory|keyword]\n" end
local function reader_leaf() return "Usage: leaf [open] [file.pdf | file.epub | file.md]\n" end
local function no_help() return nil end
eq(I.resolve_viewer(nil, all, old_leaf), { "/bin/leaf", "-w" }, "auto picks leaf first")
eq(
    I.resolve_viewer(nil, all, no_help),
    { "/bin/leaf", "-w" },
    "a leaf that prints no help is the old one"
)
eq(I.resolve_viewer(nil, all, reader_leaf), { "/bin/leaf", "open" }, "the leaf reader opens files")
eq(I.resolve_viewer(nil, finder({ "glow" })), { "/bin/glow", "-t" }, "auto glow")
eq(
    I.resolve_viewer(nil, finder({ "bat" })),
    { "/bin/bat", "--paging=always", "-l", "md" },
    "auto bat"
)
eq(I.resolve_viewer(nil, finder({})), { "/usr/bin/less" }, "auto less fallback")

-- reader_argv: boards and designs in their own leaf commands, --type
-- through leaf open, setup's file_viewer untouched.
local rd = { "/bin/leaf", "open" }
eq(I.reader_argv(rd, "/a/b.pdf", {}), { "/bin/leaf", "open", "/a/b.pdf" }, "reader pdf")
eq(
    I.reader_argv(rd, "/a/S.Excalidraw", {}),
    { "/bin/leaf", "board", "/a/S.Excalidraw" },
    "reader board"
)
eq(
    I.reader_argv(rd, "/a/home.leaf", { caller = "block:1" }),
    { "/bin/leaf", "design", "/a/home.leaf", "--reply-to", "block:1" },
    "reader design"
)
eq(
    I.reader_argv(rd, "/a/home.leaf", {}),
    { "/bin/leaf", "design", "/a/home.leaf" },
    "design, no caller"
)
eq(
    I.reader_argv(rd, "/a/NOTES", { type = "md" }),
    { "/bin/leaf", "open", "--type", "md", "/a/NOTES" },
    "reader --type"
)
fails(I.reader_argv, "takes md, rst", "bad type", rd, "/a/NOTES", { type = "md x" })
fails(I.reader_argv, "setup sets file_viewer", "type with file_viewer", { "/bin/z" }, "/a/N", {
    type = "md",
    configured = true,
})
eq(
    I.reader_argv({ "/bin/z" }, "/a/b.leaf", { configured = true }),
    { "/bin/z", "/a/b.leaf" },
    "file_viewer design"
)

-- heading_slug and at_heading: --heading for Markdown, in a leaf that has it.
local function heading_leaf() return reader_leaf() .. "  leaf [open] --heading <slug> <file>\n" end
eq(I.heading_slug(nil, "/a/b.pdf"), nil, "no heading, any file")
eq(I.heading_slug("#setup-1", "/a/B.MD"), "setup-1", "the # is dropped")
eq(I.heading_slug("uvod", "/a/NOTES", "md"), "uvod", "--type md decides")
for _, slug in ipairs({ "", "#", "a b", "a\nb" }) do
    fails(I.heading_slug, "takes a heading's link", "slug " .. slug, slug, "/a/b.md")
end
fails(I.heading_slug, "needs a Markdown file", "a PDF", "x", "/a/b.pdf")
fails(I.heading_slug, "needs a Markdown file", "a folder's dot", "x", "/a.md/b")
fails(I.heading_slug, "needs a Markdown file", "--type html", "x", "/a/b.md", "html")
fails(I.heading_slug, "needs a Markdown file", "a web page", "x", "https://example.org/a.md")
local function at_heading(...) return { I.at_heading(...) } end
eq(at_heading({ "/bin/less", "/a.md" }, nil), { { "/bin/less", "/a.md" } }, "no slug")
eq(
    at_heading({ "/bin/leaf", "open", "--type", "md", "/a" }, "-x", heading_leaf),
    { { "/bin/leaf", "open", "--heading=-x", "--type", "md", "/a" } },
    "leaf open at a heading"
)
local top, why = I.at_heading({ "/bin/leaf", "open", "/a.md" }, "x", reader_leaf)
eq(top, { "/bin/leaf", "open", "/a.md" }, "an older leaf opens the file")
assert(why:find("needs leaf 0.22.2", 1, true), "older leaf note: " .. why)
top, why = I.at_heading({ "/bin/glow", "-t", "/a.md" }, "x", heading_leaf)
eq(top, { "/bin/glow", "-t", "/a.md" }, "another viewer opens the file")
assert(why:find("needs the leaf reader", 1, true), "other viewer note: " .. why)

-- resolve_reader: setup's file_viewer, else only the leaf reader.
eq(I.resolve_reader({ "zathura" }, finder({ "zathura" })), { "/bin/zathura" }, "config file viewer")
fails(I.resolve_reader, "file viewer not found: zathura", "missing file viewer", { "zathura" }, all)
eq(I.resolve_reader(nil, all, reader_leaf), { "/bin/leaf", "open" }, "reader is the leaf reader")
fails(
    I.resolve_reader,
    "needs the leaf from leaf.dipxsy.app",
    "old leaf is no reader",
    nil,
    all,
    old_leaf
)
fails(
    I.resolve_reader,
    "needs the leaf from leaf.dipxsy.app",
    "no leaf",
    nil,
    finder({ "glow" }),
    reader_leaf
)

-- reader_detail: what --status says a viewer pane shows.
eq(I.reader_detail("https://x.org/a", "/h"), "Showing https://x.org/a", "url detail")
eq(I.reader_detail("/h/p.pdf", "/h"), "Showing ~/p.pdf", "file detail")
eq(
    { I.is_url("http://a"), I.is_url("https://a"), I.is_url("/a"), I.is_url("ftp://a") },
    { true, true, false, false },
    "is_url"
)

eq({
    I.is_database_url("postgres://a/b"),
    I.is_database_url("postgresql://a/b"),
    I.is_database_url("postgresl://a"),
    I.is_database_url("/db.sqlite"),
}, { true, true, false, false }, "is_database_url")
eq(
    I.redact_database_url("postgresql://u:p@ss:w@h:5432/db?sslmode=require&password=x"),
    "postgresql://u@h:5432/db",
    "redact drops the password and query"
)
eq(I.redact_database_url("postgres://h/db#x"), "postgres://h/db", "redact without a user")
eq({
    I.redact_database_url("postgres://bob:s3cr?t@db/app"),
    I.redact_database_url("postgres://bob:p#ss@db/app?x=1"),
    I.redact_database_url("postgres://bob:p/ss@db/app"),
    I.redact_database_url("postgres://h/db?u=a@b"),
}, {
    "postgres://bob@db/app",
    "postgres://bob@db/app",
    "postgres://bob@db/app",
    "postgres://h/db",
}, "redact a password with ?, # or / in it, and an @ after the host")
eq(I.reader_detail("postgres://u:p@h/db", "/h"), "Showing postgres://u@h/db", "database detail")

-- check_config: bad or unknown options warn and keep their defaults.
local function config_of(opts)
    local warnings = {}
    local config = I.check_config(opts, function(m) warnings[#warnings + 1] = m end)
    return config, warnings
end
local c, w = config_of(nil)
eq({ c, w }, { { ratio = 45 }, {} }, "no options")
c, w = config_of({ ratio = 30, markdown_viewer = { "glow" } })
eq({ c, w }, { { markdown_viewer = { "glow" }, ratio = 30 }, {} }, "good options")
c, w = config_of({ markdown_veiwer = { "glow" } })
eq(w, { "unknown option markdown_veiwer" }, "typo warns")
c, w = config_of({ ratio = 150 })
eq({ c.ratio, #w }, { 45, 1 }, "bad ratio falls back")
c, w = config_of({ ratio = 0.3 })
eq({ c.ratio, #w }, { 45, 1 }, "a ratio that rounds to no pane falls back")
c, w = config_of({ review_ratio = 70 })
eq({ c, w }, { { ratio = 45, review_ratio = 70 }, {} }, "review ratio")
c, w = config_of({ review_ratio = 100 })
eq(
    { c.review_ratio, w },
    { nil, { "review_ratio must be a number from 1 to 99; using ratio" } },
    "bad review ratio falls back to ratio"
)
c, w = config_of({ markdown_viewer = "glow" })
eq({ c.markdown_viewer == nil, #w }, { true, 1 }, "viewer must be a list")
c, w = config_of({ file_viewer = { "zathura" } })
eq({ c.file_viewer, w }, { { "zathura" }, {} }, "file viewer")
c, w = config_of({ file_viewer = "zathura" })
eq(
    { c.file_viewer == nil, w },
    { true, { "file_viewer must be a list of strings; ignoring it" } },
    "file viewer must be a list"
)
c, w = config_of("x")
eq(w, { "setup takes a table of options" }, "not a table")

-- agent: features agents use on their own, all on unless turned off.
c, w = config_of({ agent = { slow_work = false, plans = true } })
eq({ c.agent, w }, { { slow_work = false, plans = true }, {} }, "agent features")
c, w = config_of({ agent = { slow = false, plans = "no" } })
table.sort(w)
eq(
    { c.agent, w },
    { {}, { "agent.plans must be true or false; leaving it on", "unknown agent feature slow" } },
    "bad agent features warn"
)
c, w = config_of({ agent = 1 })
eq(
    { c.agent, w },
    { nil, { "agent must be a table of features; leaving all on" } },
    "agent not a table"
)
eq(
    I.features_report({ agent = { hidden = false } }),
    table.concat({
        "changes\ton\tshow your changes and diffs with beside review",
        "plans\ton\tplans and reports you write in the Markdown pane",
        "output\ton\tdev servers, tests and logs in a pane to watch",
        "slow_work\ton\ta pane for work that takes a while (-w --timeout, beside watch)",
        "hidden\toff\tbackground work only you read, in a minimized float (-p hidden)",
        "prompts\ton\tcommands that ask the user (y/N, passwords, logins) run in a pane they answer",
        "cowork\ton\twork with the user in a shared shell for deploys and production changes",
        "files\ton\topen files for the user with beside edit or view",
        "agents\ton\tcheck for other agents before editing; clean up worktrees",
        "threads\ton\thand off a conversation or resume a captured thread",
        "wake\toff\twakes an idle Claude Code session when a pane it opened ends",
    }, "\n"),
    "features report"
)
eq(
    I.features_off({ agent = { files = false, prompts = false, slow_work = false } }),
    { "slow_work", "prompts", "files" },
    "features off"
)
eq(I.features_off({}), {}, "no features off")
-- wake is the one feature that is off until setup turns it on.
eq({
    I.feature_on(nil, "wake"),
    I.feature_on({ agent = { wake = true } }, "wake"),
    I.feature_on({ agent = { plans = false } }, "plans"),
    I.feature_on(nil, "plans"),
}, { false, true, false, true }, "feature_on")
c, w = config_of({ agent = { wake = 1 } })
eq(w, { "agent.wake must be true or false; leaving it off" }, "bad wake")

-- News of an ended pane, as beside news prints it.
eq({
    I.line("tests", "error", "Exit 1 after 3s"),
    I.line("build", "done", "Finished in 9s"),
    I.line("review", "done", "Finished in 9s"),
}, {
    "- tests: error, Exit 1 after 3s; beside wait tests prints its output",
    "- build: done, Finished in 9s",
    "- review: closed; read it with beside review --comments",
}, "news lines")

-- pick_items: name, folder, and the picker's limit.
eq(I.pick_items("/r", { "README.md", "docs/a/b.md" }), {
    { icon = "document", id = "/r/README.md", title = "README.md" },
    { icon = "document", id = "/r/docs/a/b.md", subtitle = "docs/a", title = "b.md" },
}, "pick items")
local many = {}
for i = 1, I.pick_limit + 5 do
    many[i] = ("f%d.md"):format(i)
end
eq(#I.pick_items("/r", many), I.pick_limit, "pick limit")
eq(I.pick_items("/r", { "a.md", "b.md" }, { ["a.md"] = 1000 - 300 }, 1000), {
    { detail = "5 min ago", icon = "document", id = "/r/a.md", title = "a.md" },
    { icon = "document", id = "/r/b.md", title = "b.md" },
}, "pick items with times")

-- ago: how long ago, in a few characters.
eq({
    I.ago(5),
    I.ago(59),
    I.ago(60),
    I.ago(3599),
    I.ago(3600),
    I.ago(86399),
    I.ago(86400 * 2),
    I.ago(86400 * 45),
    I.ago(86400 * 90),
    I.ago(86400 * 800),
}, {
    "just now",
    "just now",
    "1 min ago",
    "59 min ago",
    "1 h ago",
    "23 h ago",
    "2 d ago",
    "45 d ago",
    "3 mo ago",
    "2 y ago",
}, "ago")

-- pane_items: icons by kind of pane.
eq(
    I.pane_items({
        { id = "1", label = "markdown", detail = "", state = "running" },
        { id = "2", label = "editor", detail = "a.lua", state = "editing" },
        { id = "3", label = "tests", detail = "", state = "done" },
    }),
    {
        { detail = "running", icon = "document", id = "1", title = "markdown" },
        { detail = "editing", icon = "code", id = "2", subtitle = "a.lua", title = "editor" },
        { detail = "done", icon = "terminal", id = "3", title = "tests" },
    },
    "pane items"
)

-- pane_action_items: closing a running command says it stops it.
local function close_title(pane) return I.pane_action_items(pane)[3].title end
eq({
    close_title({ label = "tests", state = "working" }),
    close_title({ label = "server", state = "running" }),
    close_title({ label = "markdown", state = "running" }),
    close_title({ label = "tests", state = "done" }),
}, { "Stop and close", "Stop and close", "Close", "Close" }, "pane actions")

-- agent_items: where each agent works and how it relates to the caller.
eq(
    I.agent_items({
        {
            program = "codex",
            state = "working",
            folder = "~/p/app",
            branch = "main",
            relation = "SAME CHECKOUT",
            block_id = "b1",
        },
        {
            program = "claude",
            state = "idle",
            folder = "",
            branch = "",
            relation = "",
            block_id = "b2",
        },
    }),
    {
        {
            detail = "same checkout",
            icon = "person",
            id = "b1",
            subtitle = "~/p/app (main)",
            title = "codex",
        },
        { detail = "idle", icon = "person", id = "b2", title = "claude" },
    },
    "agent items"
)

-- close_items: the two bulk choices, then each pane by label.
local close = I.close_items({ { id = "x", label = "tests", detail = "", state = "done" } })
eq({ close[1].id, close[2].id, close[3].id, close[3].title, #close }, {
    "finished",
    "all",
    "pane:tests",
    "tests",
    3,
}, "close items")

-- review_scope_items: staged only when the tool can, the branch only with a base.
local function scope_ids(tool, base)
    local ids = {}
    for _, item in ipairs(I.review_scope_items(tool, base, "topic")) do
        ids[#ids + 1] = item.id
    end
    return table.concat(ids, ",")
end
local tuicr_like = { scopes = { worktree = { "-w" }, commits = { "-r", "{revset}" } } }
local with_staged = { scopes = { worktree = {}, staged = {}, commits = {} } }
eq({
    scope_ids(tuicr_like, "main"),
    scope_ids(tuicr_like, nil),
    scope_ids(with_staged, "master"),
}, { "worktree,commits", "worktree", "worktree,staged,commits" }, "review scope items")
local leaf_like = { scopes = { worktree = {}, staged = {}, commits = {}, branch = {}, base = {} } }
eq(
    { scope_ids(leaf_like, "main"), scope_ids(leaf_like, nil) },
    { "worktree,staged,branch", "worktree,staged" },
    "review scope items with a branch scope"
)
eq(I.review_scope_items(tuicr_like, nil, nil, true)[2].id, "turn", "last turn offered")
eq(#I.review_scope_items({ scopes = { worktree = {} } }, nil, nil, true), 1, "no commits, no turn")
eq(
    I.review_scope_items(tuicr_like, "main", "topic")[2].title,
    "This branch vs main",
    "branch item title"
)

-- cowork: is the login shell at its prompt?
local login = { pid = 1, name = "login" }
eq(I.shell_idle({ child = { pid = 5, name = "sh" }, foreground = { pid = 5 } }), true, "idle sh")
eq(I.shell_idle({ child = { pid = 5, name = "sh" } }), false, "unknown foreground isn't idle")
eq(
    I.shell_idle({ child = login, foreground = { pid = 2, name = "fish" }, ancestors = { login } }),
    true,
    "idle under login"
)
eq(
    I.shell_idle({
        child = login,
        foreground = { pid = 3, name = "ssh" },
        ancestors = { { pid = 2 }, login },
    }),
    false,
    "ssh"
)
eq(I.has_control("kubectl get pods"), false, "plain")
eq({
    I.has_control("ls\n"),
    I.has_control("ls\r"),
    I.has_control("a\27[A"),
    I.has_control("x\127"),
}, { true, true, true, true }, "controls")
eq({ I.cursor_from_vt("\27[2;1Hfoo\27[5;12H") }, { 5, 12 }, "cursor")
-- The text before the cursor and the cell under it, counting columns as
-- the terminal does: wide characters take two, joiners and selectors none.
eq({ I.split_at_cursor("~/p ❯ ls", 7) }, { "~/p ❯ ", "l" }, "split at cursor")
eq({ I.split_at_cursor("~/p ❯ ", 7) }, { "~/p ❯ ", "" }, "cursor past the text")
eq({ I.split_at_cursor("👨‍💻 $ x", 8) }, { "👨‍💻 $ ", "x" }, "emoji with a joiner")
eq({ I.split_at_cursor("日本 $ x", 8) }, { "日本 $ ", "x" }, "wide characters")
eq(
    I.vt_line("\27[0mone\r\n\27[1;32m~/p\27[0m ❯ \27]8;;\7ls\r\n\27[2;8H", 2),
    "~/p ❯ ls",
    "vt line without escapes"
)
eq(I.vt_line("a\27[3Cb\27(Bc", 1), "a   bc", "cursor-forward is blanks; charset escapes go")
eq(I.vt_line("one\r\n", 5), nil, "vt line past the end")
eq(I.vt_line("old\r\nolder\r\nrow1\r\nrow2\27[2;3H", 1, 2), "row1", "screen row below scrollback")
eq(I.vt_shows("old\r\n$ kubectl get\27[2;14H", 2, "$ kubectl get"), true, "typed text on one row")
eq(
    I.vt_shows(
        "old\r\n$ kubectl rollout restart deploy\r\n/envoy-gateway\27[3;15H",
        3,
        "$ kubectl rollout restart deploy/envoy-gateway"
    ),
    true,
    "typed text wrapped onto the next row"
)
eq(
    I.vt_shows(
        "old\r\n$ kubectl rollout restart deploy\r\n/envoy-gatewa\27[3;14H",
        3,
        "$ kubectl rollout restart deploy/envoy-gateway"
    ),
    false,
    "wrapped text with a character missing"
)
eq(
    I.vt_shows("$ \r\n/envoy-gateway\27[2;15H", 2, "$ deploy/envoy-gateway"),
    false,
    "a row above that doesn't match"
)
eq(
    {
        I.line_is_empty("~/p ❯ "),
        I.line_is_empty("$ "),
        I.line_is_empty("sh-3.2$ "),
        I.line_is_empty("~/p> "),
        I.line_is_empty("❯ "),
        I.line_is_empty("\239\144\178 "),
        I.line_is_empty("~/p \243\176\128\128 "),
    },
    { true, true, true, true, true, true, true },
    "prompts with nothing typed, Nerd Font icon prompts"
)
eq({
    I.line_is_empty("\239\144\178 ls"),
    I.line_is_empty("\239\144\178"),
    I.line_is_empty("é "),
    I.line_is_empty("\243\176\128 "),
}, {
    false,
    false,
    false,
    false,
}, "icon prompt with text, no space after it, a non-icon character, a cut-off icon")
eq({
    I.line_is_empty("~/p ❯ ls"),
    I.line_is_empty(""),
    I.line_is_empty("$ kubectl get pods > "),
    I.line_is_empty("> "),
    I.line_is_empty("read> "),
}, { false, false, false, false, false }, "typed text, redirects, continuation and read prompts")
eq({
    I.line_is_empty("$ echo hi >> "),
    I.line_is_empty("$ make 2> "),
    I.line_is_empty("$ make &> "),
    I.line_is_empty("$ make 1>> "),
}, { false, false, false, false }, "redirects after >, a digit or &")
eq({
    I.line_is_empty("~ $ ", "~ $ "),
    I.line_is_empty("~ $ echo $ ", "~ $ "),
    I.line_is_empty("~ $ printf % ", "~ $ "),
    I.line_is_empty("~/p $ ", "~ $ "),
    I.line_is_empty("~/p $ ls", "~ $ "),
    I.line_is_empty("host1> ", "host1> "),
}, { true, false, false, true, false, true }, "with the prompt seen before")
eq(
    {
        I.line_is_empty("~/p $ echo 50% ", "~ $ "),
        I.line_is_empty("[12:01] ~ $ ls # ", "[12:00] ~ $ "),
        I.line_is_empty("~/p $ echo $ ", "~ $ "),
        I.line_is_empty("[12:01] ~/p $ ", "[12:00] ~ $ "),
        I.line_is_empty("~/p (main) ❯ ", "~ ❯ "),
        I.line_is_empty("~/p ❯ ls ❯ ", "~ ❯ "),
    },
    { false, false, false, true, true, false },
    "a changed prompt: typed text that ends like a prompt"
)
eq(I.cursor_ready("$ ", ""), true, "empty line, nothing under the cursor")
eq(I.cursor_ready("$ ", " "), true, "a blank under the cursor")
eq(I.cursor_ready("$ ", "k"), false, "the user's text after the cursor")
-- What --suggest sends: a bracketed paste when the shell asked for one.
eq(I.suggest_data("ls -l", true), "\27[200~ls -l\27[201~", "bracketed paste")
eq(I.suggest_data("ls -l", false), "ls -l", "plain typing")
-- What --next reports: lines after the byte offset seen, done lines only.
eq({ I.unseen("a\nb\n$ ", 0, 0, false) }, { { "a", "b" }, 4, false, true }, "unseen from the start")
eq({ I.unseen("a\nb\n$ ", 0, 2, false) }, { { "b" }, 4, false, true }, "unseen after seen")
eq({ I.unseen("a\nb\n$ ", 0, 50, false) }, { { "a", "b" }, 4, false, true }, "unseen after clear")
eq({ I.unseen("tial\nc\n$ ", 100, 50, false) }, { { "c" }, 107, true, true }, "unseen from a tail")
eq(
    { I.unseen("$ run\nstart", 0, 0, true) },
    { { "$ run", "start" }, 11, false, true },
    "while running"
)
eq(
    { I.unseen("$ run\nstart\nmore", 0, 11, true) },
    { { "more" }, 16, false, true },
    "after a running report"
)
eq(
    { I.unseen("a\ntwo\n", 0, 0, false) },
    { {}, 0, false, false },
    "idle before the prompt is drawn"
)
eq({ I.unseen("$ ", 0, 0, false) }, { {}, 0, false, true }, "nothing new")
-- Finding where the last report ended after the scrollback dropped lines.
eq(I.seen_anchor("a\nb\n$ ", 0, 4), "a\nb\n", "anchor")
eq(I.seen_anchor("xa\nb\n$ ", 10, 15), "xa\nb\n", "anchor in a tail")
eq(I.seen_anchor("a\n", 0, 0), "", "nothing seen")
eq(I.find_seen("a\nb\n$ ls\nc\n$ ", 0, 4, "a\nb\n"), 4, "anchor in place")
eq(I.find_seen("b\n$ ls\nc\n$ ", 0, 4, "a\nb\n"), nil, "anchor dropped")
-- "zz\n" dropped, then "$ pwd\n/\n" came.
eq(I.find_seen("$ ls\nb\n$ pwd\n/\n$ ", 0, 10, "$ ls\nb\n"), 7, "moved back")
eq(I.find_seen("b\nb\nb\nb\n", 0, 6, "b\n"), 6, "repeated lines, in place")
eq(I.find_seen("b\nb\nb\n", 0, 9, "b\nb\n"), 6, "repeated lines, moved")
eq(I.find_seen("$ ", 0, 50, "gone\n"), nil, "cleared")
eq(I.find_seen("a\n", 0, 2, nil), 2, "no anchor: an older entry")
eq(I.cancelled({ "$ kubectl delete pod api-1^C", "$" }), true, "a line ending in ^C")
eq(I.cancelled({ "$ ls", "a.txt" }), false, "no ^C")
eq({ I.cap_lines({ 1, 2, 3, 4, 5 }, 3) }, { { 3, 4, 5 }, 2 }, "cap to the last lines")
eq({ I.cap_lines({ 1, 2 }, 3) }, { { 1, 2 }, 0 }, "under the cap")

-- side_place: by the caller's shape in pixels, whatever the display.
eq({
    I.side_place(200, 60, 8, 16), -- 1600x960 px: wide
    I.side_place(120, 50, 8, 16), -- 960x800 px: nearly square
    I.side_place(120, 50, 16, 32), -- the same on a 2x display
    I.side_place(120, 50, 10, 16), -- a wider font: 1200x800 px
    I.side_place(100, 80, 9, 18), -- a portrait display
    I.side_place(300, 70, 7, 15), -- a 4K display with a small font
    I.side_place(120, 50), -- no cell size: cells taken as 1x2
    I.side_place(nil, nil),
}, { "right", "below", "below", "right", "below", "right", "below", "right" }, "side place")
-- new_pane_size: the cells a new pane gets, starting or joining a stack.
local full, win = { 0, 0, 1, 1 }, { 80, 24 }
eq({ I.new_pane_size("right", win, full, {}, 45) }, { 36, 24 }, "start a column")
eq({ I.new_pane_size("below", win, full, {}, 50) }, { 80, 12 }, "start a row")
local left = { 0, 0, 0.5, 1 }
eq({ I.new_pane_size("right", win, left, { { 0.5, 0, 0.5, 1 } }, 45) }, { 40, 12 }, "join a column")
eq(
    { I.new_pane_size("below", win, left, { { 0, 0.5, 0.25, 0.5 }, { 0.25, 0.5, 0.25, 0.5 } }, 45) },
    { 40 / 3, 12 },
    "join a row"
)

-- roomy_place: the wanted place unless only the other one has room.
local function sizes(t)
    return function(p) return t[p][1], t[p][2] end
end
eq(I.roomy_place("right", sizes({ right = { 36, 24 }, below = { 80, 10 } })), "right", "room")
eq(I.roomy_place("right", sizes({ right = { 20, 40 }, below = { 60, 18 } })), "below", "too narrow")
eq(I.roomy_place("below", sizes({ right = { 36, 24 }, below = { 80, 4 } })), "right", "too short")
eq(
    I.roomy_place("right", sizes({ right = { 20, 9 }, below = { 50, 4 } })),
    "right",
    "no room anywhere"
)

-- tab_place: the place of the tab's most recently opened pane.
local st = {
    entries = {
        { block_id = "a", place = "right" },
        { block_id = "b", place = "below" },
        { block_id = "other-tab", place = "right" },
    },
    tab = { a = true, b = true },
}
eq(I.tab_place(st), "below", "last place in the tab")
eq(I.tab_place({ entries = {}, tab = {} }), nil, "no panes, no place")
eq(
    I.tab_place({ entries = { { block_id = "old", place = "left" } }, tab = { old = true } }),
    nil,
    "places older versions saved are ignored"
)
eq({ I.valid_place("right"), I.valid_place("above"), I.valid_place(nil) }, { "right" }, "valid")
eq(
    { I.stack_direction("right"), I.stack_direction("below") },
    { "vertical", "horizontal" },
    "stack"
)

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
eq(I.balance_steps(tree, { "a", "b" }, "horizontal"), {}, "wrong direction finds no split")

-- wrap_command: run.sh around a command.
eq(
    I.wrap_command("tests", { "npm", "test" }),
    { "/bin/sh", I.run_script, "tests", "", "npm", "test" },
    "wrapped command"
)
eq(I.run_script:match("/run%.sh$") ~= nil, true, "run.sh beside the module")
eq(
    I.wrap_command("w", { "make" }, "Watching make"),
    { "/bin/sh", I.run_script, "w", "Watching make", "make" },
    "wrapped command with a message"
)
eq(
    I.wrap_command("x", { "-m", "foo" }, nil, "/opt/bin:/usr/bin"),
    { "/usr/bin/env", "PATH=/opt/bin:/usr/bin", "/bin/sh", I.run_script, "x", "", "-m", "foo" },
    "wrapped command with the caller's PATH, starting with -m"
)

-- watch_argv: watch.sh around a status command, with checked options.
do
    local argv, message = I.watch_argv(
        "tf",
        { "kubectl", "get", "pods" },
        { until_check = "grep -q ok" }
    )
    eq(argv, {
        "/bin/sh",
        I.watch_script,
        "tf",
        "5",
        "1800",
        "grep -q ok",
        "",
        "",
        "",
        "--",
        "kubectl",
        "get",
        "pods",
    }, "watch defaults")
    eq(message, "Watching kubectl get pods", "watch message")
    eq((I.watch_argv("x", { "true" }, { every = "2", timeout = "60" }))[4], "2", "watch every")
    local bar = I.watch_argv("x", { "true" }, { progress_check = "grep step", bar = "1" })
    eq({ bar[8], bar[9], bar[10] }, { "grep step", "1", "--" }, "watch progress and bar")
    fails(I.watch_argv, "every must be a whole number", "every 0", "x", { "true" }, { every = "0" })
    fails(
        I.watch_argv,
        "timeout must be a whole number",
        "bad timeout",
        "x",
        { "true" },
        { timeout = "5m" }
    )
end

-- label_for: a short label for a command typed in the palette.
eq({
    I.label_for("npm run dev"),
    I.label_for("/usr/local/bin/redis-server --port 7000"),
    I.label_for("tail -f log/development.log"),
    I.label_for("   "),
}, { "npm", "redis-server", "tail", "cmd" }, "labels from commands")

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
    I.resolve_editor({ visual = "hx", editor = "nvim" }, nvim_find),
    { argv = { "/bin/hx" }, nvim = false },
    "VISUAL before EDITOR"
)
eq(
    I.resolve_editor({ editor = "nvim -u NONE" }, nvim_find),
    { argv = { "/bin/nvim", "-u", "NONE" }, nvim = true },
    "EDITOR with arguments"
)
eq(I.resolve_editor({}, nvim_find), { argv = { "/bin/nvim" }, nvim = true }, "nvim when unset")
eq(
    I.resolve_editor({}, finder({ "vi" })),
    { argv = { "/bin/vi" }, nvim = false },
    "vi without nvim"
)
fails(I.resolve_editor, "editor not found: ed2", "missing editor", { visual = "ed2" }, nvim_find)
eq(
    I.nvim_start_argv({ "/bin/nvim" }, "/s/sock", { { path = "/p/a b.md", line = 3 } }),
    { "/bin/nvim", "--listen", "/s/sock", "+3", "/p/a b.md" },
    "start at a line"
)
eq(
    I.nvim_start_argv({ "/bin/nvim" }, "/s/sock", { { path = "/p/x", line = 42, col = 7 } }),
    { "/bin/nvim", "--listen", "/s/sock", "+call cursor(42, 7)", "/p/x" },
    "start at a line and column"
)
eq(
    I.plain_editor_argv({ "/bin/hx" }, { { path = "/p/x", line = 9 }, { path = "/p/y" } }),
    { "/bin/hx", "+9", "/p/x", "/p/y" },
    "plain +line and every file"
)
eq(I.plain_editor_argv({ "/bin/hx" }, { { path = "/p/x" } }), { "/bin/hx", "/p/x" }, "no line")
eq(
    I.plain_editor_argv(
        { "/bin/code", "--wait" },
        { { path = "/p/x", line = 9, col = 2 }, { path = "/p/y" } }
    ),
    { "/bin/code", "--wait", "-g", "/p/x:9:2", "/p/y" },
    "VS Code takes -g FILE:LINE:COL, not +LINE"
)
eq(
    I.plain_editor_argv({ "/bin/zed", "--wait" }, { { path = "/p/x", line = 9 } }),
    { "/bin/zed", "--wait", "/p/x:9" },
    "Zed takes FILE:LINE"
)
eq(
    I.plain_editor_argv({ "/bin/code" }, { { path = "/p/x" } }),
    { "/bin/code", "/p/x" },
    "VS Code, no line"
)
local expr = I.nvim_open_expr({ path = "/p/my notes #1.md", line = 4, col = 2 })
eq(
    expr:find("fnameescape", 1, true) ~= nil and expr:find("drop", 1, true) ~= nil,
    true,
    "drop with fnameescape"
)

-- stale_sockets: only sockets no entry uses and that don't answer.
eq(
    I.stale_sockets(
        "/d",
        {
            "nvim-1000-111111.sock", -- unused, dead
            "nvim-1000-222222.sock", -- used
            "nvim-1950-333333.sock", -- another tab's, not recorded yet but answering
            "other.sock",
            "panes.json",
        },
        { { socket = "/d/nvim-1000-222222.sock" }, { block_id = "b" } },
        function(path) return path == "/d/nvim-1950-333333.sock" end
    ),
    { "/d/nvim-1000-111111.sock" },
    "stale sockets"
)

eq(I.parse_target("./x.txt:2", "/p", no), { line = 2, path = "/p/x.txt" }, "./ is dropped")
eq(I.parse_target("a/../b/./x", "/p/", no), { path = "/p/b/x" }, ".. and . are resolved")
eq(I.parse_target("../x", "/p/q", no), { path = "/p/x" }, ".. above cwd")

-- Agents: which panes run one, and whether they share the caller's checkout.
local proc = function(argv0) return { foreground = { argv0 = argv0, name = "2.1.0" } } end
eq(I.agent_name(proc("claude")), "claude", "agent by argv0")
eq(I.agent_name(proc("-claude")), "claude", "login-style argv0")
eq(I.agent_name(proc("/Users/x/.local/bin/codex")), "codex", "argv0 with a folder")
eq(I.agent_name(proc("fish")), nil, "not an agent")
eq(I.agent_name({}), nil, "no foreground")
eq(I.agent_name(proc("agy")), "agy", "Antigravity CLI")
eq(I.agent_name(proc("/x/node_modules/opencode-ai/bin/.opencode")), "opencode", "an alias")
local login = { argv0 = "login", name = "login" }
local claude = { argv0 = "claude", name = "2.1.0", cwd = "/r" }
local _, found = I.pane_agent({
    foreground = { argv0 = "git" },
    ancestors = { { argv0 = "-fish" }, claude, login },
})
eq(found, claude, "the agent a pane's foreground runs under")
eq(
    I.pane_agent({ foreground = { argv0 = "git" }, ancestors = { { argv0 = "-fish" }, claude } }),
    "claude",
    "its name"
)
eq(
    I.pane_agent({ foreground = { argv0 = "codex" }, ancestors = { claude } }),
    "codex",
    "nearest first"
)
eq(
    I.pane_agent({ foreground = { argv0 = "vim" }, ancestors = { { argv0 = "-zsh" }, login } }),
    nil,
    "none"
)
eq(I.pane_agent(nil), nil, "no process report")
local repo_a = { top = "/r", common = "/r/.git" }
eq(
    I.checkout_relation(repo_a, { top = "/r", common = "/r/.git" }),
    "SAME CHECKOUT",
    "same checkout"
)
eq(
    I.checkout_relation(repo_a, { top = "/r-wt", common = "/r/.git" }),
    "same repo, own worktree",
    "worktree"
)
eq(I.checkout_relation(repo_a, { top = "/o", common = "/o/.git" }), nil, "other repo")
eq(I.checkout_relation(nil, repo_a), nil, "caller not in a repo")
eq(I.checkout_relation(repo_a, nil), nil, "agent not in a repo")

eq(
    I.agent_in_args("/opt/homebrew/bin/node /opt/x/gemini-cli/bundle/gemini.js --yolo"),
    "gemini",
    "node script"
)
eq(
    I.agent_in_args("/usr/bin/python3 /Users/x/.local/bin/aider --model y"),
    "aider",
    "python script"
)
eq(I.agent_in_args("node /srv/app/server.js"), nil, "a script that isn't an agent")
eq(I.agent_in_args("node server.js --theme codex"), nil, "an agent's name as an argument")
eq(I.agent_in_args("python3 pi.py"), nil, "a Python script named after a node agent")
eq(I.agent_in_args("node --no-warnings /usr/local/bin/codex"), "codex", "after node's options")
eq(I.agent_in_args("python3 -m aider --model y"), "aider", "python -m")
eq(I.agent_in_args("node /usr/local/bin/npx @google/gemini-cli"), "gemini", "npx")
eq(I.agent_in_args("npx -y @google/gemini-cli@latest --yolo"), "gemini", "npx with a version")
eq(I.agent_in_args("npm exec @openai/codex"), "codex", "npm exec")
eq(I.agent_in_args("npx cowsay codex"), nil, "npx of another package")
eq(
    I.agent_in_args("node /opt/lib/node_modules/@anthropic-ai/claude-code/cli.js"),
    "claude",
    "a script in an agent's package"
)

-- format_review: a summary line, then comments: the review's, then by file
-- and line, file comments before line comments.
local review = I.check_review_result({
    status = "ok",
    reviewed_files = 3,
    files = 10,
    comments = {
        {
            path = "src/b.rs",
            start_line = 88,
            end_line = 91,
            side = "old",
            body = "Why was this removed?",
        },
        {
            path = "src/a.rs",
            start_line = 42,
            side = "new",
            type = "issue",
            body = "Handle the empty case here.",
        },
        { path = "README.md", body = "Mention the new flag." },
        { body = "Looks good otherwise." },
    },
})
eq(
    I.format_review(review),
    "Reviewed 3 of 10 files, 4 comments.\n\n"
        .. "(review)\nLooks good otherwise.\n\n"
        .. "(file) README.md\nMention the new flag.\n\n"
        .. "src/a.rs:42 (new) [issue]\nHandle the empty case here.\n\n"
        .. "src/b.rs:88-91 (old)\nWhy was this removed?\n",
    "full review"
)
eq(
    I.format_review(
        I.check_review_result({ status = "ok", reviewed_files = 10, files = 10, comments = {} })
    ),
    "Reviewed 10 of 10 files, no comments.\n",
    "approved"
)
eq(
    I.format_review(I.check_review_result({ status = "ok", comments = { { body = "x" } } })),
    "1 comment.\n\n(review)\nx\n",
    "no counts"
)
eq(
    I.format_review(I.check_review_result({ status = "nothing_reviewed", comments = {} })),
    "Nothing reviewed: the review was closed without comments or reviewed files.\n",
    "nothing reviewed"
)
eq(
    I.format_review(I.check_review_result({
        status = "ok",
        comments = {
            { path = "a", start_line = 1, end_line = 1, type = "none", body = "y" },
            { path = "a", body = "file" },
        },
    })),
    "2 comments.\n\n(file) a\nfile\n\na:1\ny\n",
    "untyped, one-line range, file first"
)
eq(
    { I.check_review_result({ status = "maybe", comments = {} }) },
    { nil, "status must be ok or nothing_reviewed" },
    "bad status"
)
eq({ I.check_review_result({ status = "ok" }) }, { nil, "comments must be a list" }, "no comments")
eq(
    { I.check_review_result({ status = "ok", comments = { { path = "a" } } }) },
    { nil, "comment 1 has no body" },
    "no body"
)
eq({ I.check_review_result("x") }, { nil, "not a JSON object" }, "not a table")
-- review_json: comments stay an array when empty, counts null when unknown.
eq(
    I.review_json(I.check_review_result({ status = "nothing_reviewed", comments = {} })),
    '{"status":"nothing_reviewed","reviewed_files":null,"files":null,"verdict":null,"review":null,"comments":[]}',
    "json, nothing reviewed"
)

-- resolve_review_tool: the setting, else the first built-in installed.
eq(I.resolve_review_tool(nil, finder({ "tuicr" })).name, "tuicr", "auto tuicr")
eq(
    I.resolve_review_tool(nil, finder({ "leaf", "tuicr" }), reader_leaf).name,
    "leaf",
    "auto leaf first"
)
eq(
    I.resolve_review_tool(nil, finder({ "leaf", "tuicr" }), old_leaf).name,
    "tuicr",
    "old leaf skipped"
)
fails(
    I.resolve_review_tool,
    "leaf at /bin/leaf isn't the one that reviews",
    "named old leaf",
    "leaf",
    finder({ "leaf" }),
    old_leaf
)
fails(
    I.resolve_review_tool,
    "no review tool found; install leaf (brew install deepanshumishraa/tap/leaf) or tuicr",
    "no review tool",
    nil,
    finder({})
)
fails(I.resolve_review_tool, "review tool not found: tuicr", "named, missing", "tuicr", finder({}))
fails(I.resolve_review_tool, "unknown review tool: difft", "unknown name", "difft", finder({}))

-- review_open_argv: the scope's args spliced in, the revset filled.
local tuicr = I.resolve_review_tool("tuicr", finder({ "tuicr" }))
eq(tuicr.path, "/bin/tuicr", "tuicr path")
eq(I.review_open_argv(tuicr, "worktree"), { "/bin/tuicr", "--no-update-check", "-w" }, "worktree")
eq(
    I.review_open_argv(tuicr, "commits", "main..HEAD"),
    { "/bin/tuicr", "--no-update-check", "-r", "main..HEAD" },
    "commits"
)
fails(I.review_open_argv, "tuicr can't review staged changes", "staged", tuicr, "staged")
fails(I.review_open_argv, "--commits needs a revset", "commits without revset", tuicr, "commits")
local leaf = I.resolve_review_tool("leaf", finder({ "leaf" }), reader_leaf)
eq(I.review_open_argv(leaf, "worktree"), { "/bin/leaf", "diff" }, "leaf worktree")
eq(I.review_open_argv(leaf, "staged"), { "/bin/leaf", "diff", "--staged" }, "leaf staged")
eq(
    I.review_open_argv(leaf, "commits", "main..HEAD"),
    { "/bin/leaf", "diff", "--range", "main..HEAD" },
    "leaf commits"
)
eq(I.review_open_argv(leaf, "branch"), { "/bin/leaf", "diff", "--branch" }, "leaf branch")
eq(
    I.review_open_argv(leaf, "branch", nil, "main"),
    { "/bin/leaf", "diff", "--base", "main" },
    "leaf branch with a base"
)
fails(I.review_open_argv, "tuicr can't review branch changes", "tuicr branch", tuicr, "branch")
fails(
    I.review_open_argv,
    "tuicr can't review a branch against a base it's given",
    "tuicr base",
    tuicr,
    "branch",
    nil,
    "main"
)
fails(
    I.review_open_argv,
    "a base is only for a branch review",
    "base off branch",
    leaf,
    "worktree",
    nil,
    "main"
)
-- open_argv: leaf review with its result file, when the record has one.
eq(
    leaf:open_argv({ "/bin/leaf", "diff", "--staged" }, { result_file = "/s/r/result.json" }),
    { "/bin/leaf", "review", "--result", "/s/r/result.json", "--staged" },
    "leaf review argv"
)
eq(leaf:open_argv({ "/bin/leaf", "diff" }, {}), { "/bin/leaf", "diff" }, "leaf diff argv kept")

-- leaf_outcome: leaf review's result file as the result's fields.
eq(
    I.leaf_outcome({ outcome = "sent", verdict = "request_changes", text = "# Review\n" }),
    { verdict = "changes_requested", review = "# Review\n" },
    "leaf outcome sent"
)
eq(I.leaf_outcome({ outcome = "closed" }), {}, "leaf outcome closed")
eq(I.leaf_outcome(nil), {}, "leaf outcome missing")
eq(
    { I.leaf_outcome({ outcome = "sent", verdict = "maybe", text = "" }) },
    { nil, "leaf's review result has no verdict" },
    "leaf outcome bad verdict"
)
eq(
    { I.leaf_outcome("not json") },
    { nil, "leaf's review result isn't a JSON object" },
    "leaf outcome not json"
)

-- leaf's comments: this review's diff, written since it opened.
local leaf_comments = {
    {
        key = "diff:git:/r:working",
        id = 3,
        file = "a.lua",
        side = "new",
        start_line = 4,
        end_line = 4,
        state = "draft",
        body = "old",
    },
    {
        key = "diff:git:/real/r:working",
        id = 7,
        file = "b.lua",
        side = "old",
        start_line = 2,
        end_line = 5,
        state = "agent",
        body = "Why?",
    },
    {
        key = "diff:git:/real/r:staged",
        id = 8,
        file = "c.lua",
        side = "new",
        start_line = 1,
        end_line = 1,
        state = "draft",
        body = "staged",
    },
    {
        key = "diff:git:/other:working",
        id = 9,
        file = "d.lua",
        side = "new",
        start_line = 1,
        end_line = 1,
        state = "draft",
        body = "other repo",
    },
    {
        key = "diff:git:/r:range:main..HEAD",
        id = 10,
        file = "e.lua",
        side = "new",
        start_line = 6,
        end_line = 6,
        state = "draft",
        body = "range",
    },
}
eq(
    { I.leaf_last_id(leaf_comments), I.leaf_last_id({}), I.leaf_last_id(nil) },
    { 10, 0, 0 },
    "leaf last id"
)
local roots = { "/r", "/real/r" }
local lres = I.leaf_result(leaf_comments, roots, { scope = "worktree", leaf_last_id = 5 }, false)
eq(lres.status, "ok", "leaf status")
eq(
    lres.comments,
    { { path = "b.lua", start_line = 2, end_line = 5, side = "old", body = "Why?" } },
    "leaf new comments"
)
eq(
    #I.leaf_result(leaf_comments, roots, { scope = "worktree", leaf_last_id = 5 }, true).comments,
    2,
    "leaf all"
)
eq(
    I.leaf_result(leaf_comments, roots, { scope = "staged" }, false).comments[1].body,
    "staged",
    "leaf staged"
)
eq(
    I.leaf_result(
        leaf_comments,
        roots,
        { scope = "commits", revset = "main..HEAD", leaf_last_id = 9 },
        false
    ).comments[1].body,
    "range",
    "leaf commits"
)
eq(#I.leaf_result({}, roots, { scope = "worktree" }, false).comments, 0, "leaf no comments")
-- A branch review's key ends with the base leaf resolved.
eq(
    I.leaf_result({
        { key = "diff:git:/r:branch:origin/main", id = 12, file = "f.lua", body = "branch" },
        { key = "diff:git:/r:branchy", id = 13, file = "g.lua", body = "not it" },
    }, roots, { scope = "branch", leaf_last_id = 10 }, false).comments,
    { { path = "f.lua", body = "branch" } },
    "leaf branch comments"
)
-- With leaf review's outcome: a verdict and its text; closed without a
-- verdict or a comment is nothing reviewed.
local sent = I.leaf_result(
    leaf_comments,
    roots,
    { scope = "worktree", leaf_last_id = 5 },
    false,
    { verdict = "approved_with_notes", review = "# Review: approved with notes\n\n1. b.lua\n" }
)
eq({ sent.status, sent.verdict, #sent.comments }, { "ok", "approved_with_notes", 1 }, "leaf sent")
eq(
    I.format_review(sent),
    "Verdict: approved with notes.\n\n# Review: approved with notes\n\n1. b.lua\n",
    "leaf sent text"
)
eq(
    I.leaf_result(leaf_comments, roots, { scope = "staged", leaf_last_id = 8 }, false, {}).status,
    "nothing_reviewed",
    "leaf closed without anything"
)
eq(
    I.leaf_result(leaf_comments, roots, { scope = "worktree", leaf_last_id = 5 }, false, {}).status,
    "ok",
    "leaf closed with a comment"
)
eq(
    I.leaf_result(
        leaf_comments,
        roots,
        { scope = "worktree", leaf_last_id = "unknown" },
        false,
        { verdict = "approved", review = "ok" }
    ).verdict,
    "approved",
    "leaf verdict despite unknown ids"
)
eq(
    { I.check_review_result({ status = "ok", verdict = "lgtm", comments = {} }) },
    { nil, "verdict must be approved, approved_with_notes or changes_requested" },
    "bad verdict"
)
eq(
    { I.leaf_result({ "x" }, roots, { scope = "worktree" }, false) },
    { nil, "leaf printed a comment that isn't a JSON object" },
    "leaf bad comment"
)

-- custom_review_tool: argv lists from setup.
local custom = assert(I.custom_review_tool({
    open = { "mytool", "{scope}" },
    comments = { "mytool-c", "{repo}" },
    scopes = { worktree = { "--uncommitted" } },
}))
eq(custom.name, "mytool", "custom name")
eq(
    I.review_open_argv(I.resolve_review_tool(custom, finder({ "mytool" })), "worktree"),
    { "/bin/mytool", "--uncommitted" },
    "custom open"
)
eq(
    { I.custom_review_tool({ open = { "x" } }) },
    { nil, "review_tool needs open, comments and scopes" },
    "custom incomplete"
)
eq({ I.custom_review_tool({ open = { "x" }, comments = { "y" }, scopes = { worktree = "-w" } }) }, {
    nil,
    "review_tool scopes must map worktree, staged, commits, branch or base to lists of strings",
}, "custom bad scopes")

-- tuicr: the review's session is the newest one touched since it opened,
-- for its scope; only comments created since it opened unless all.
local rows = {
    {
        slug = "spike@master/staged-and-unstaged/7881787",
        kind = "local",
        updated_at = "2026-11-29T17:16:58.397825+00:00",
        reviewed_count = 1,
        file_count = 3,
    },
    {
        slug = "spike@master/commits/2504a65..2504a65",
        kind = "local",
        updated_at = "2026-11-29T17:20:00.000000+00:00",
        reviewed_count = 0,
        file_count = 1,
    },
    {
        slug = "spike@master/staged-and-unstaged/1111111",
        kind = "local",
        updated_at = "2026-11-29T16:00:00.000000+00:00",
        reviewed_count = 0,
        file_count = 1,
    },
}
local tuicr_comments = {
    {
        id = "r1",
        location = "review",
        content = "Review comment",
        comment_type = "none",
        created_at = "2026-11-29T17:05:00.000000+00:00",
    },
    {
        id = "o1",
        path = "f.txt",
        start_line = 2,
        end_line = 2,
        side = "old",
        content = "Old side",
        comment_type = "none",
        created_at = "2026-11-29T17:10:00.500000+00:00",
    },
    {
        id = "l1",
        path = "f.txt",
        start_line = 2,
        end_line = 2,
        side = "new",
        content = "Line comment",
        comment_type = "none",
    },
    { id = "g1", path = "g.txt", content = "File comment", comment_type = "issue" },
}
local record = { scope = "worktree", opened_at = "2026-11-29T17:10:00" }
eq(I.tuicr_session(rows, record).slug, rows[1].slug, "session for the scope")
eq(
    I.tuicr_session(rows, { scope = "commits", opened_at = "2026-11-29T17:10:00" }).slug,
    rows[2].slug,
    "commits session"
)
eq(
    I.tuicr_session(rows, { scope = "worktree", opened_at = "2026-11-29T17:30:00" }),
    nil,
    "no session touched since"
)
local res = I.tuicr_result(rows[1], tuicr_comments, record, false)
eq({ res.status, #res.comments, res.reviewed_files, res.files }, { "ok", 3, 1, 3 }, "new only")
eq(
    res.comments[3],
    { path = "g.txt", type = "issue", body = "File comment" },
    "file comment mapped"
)
eq(#I.tuicr_result(rows[1], tuicr_comments, record, true).comments, 4, "all comments")
eq(I.tuicr_result(nil, nil, record, false).status, "nothing_reviewed", "session gone")

-- tuicr output of an unexpected shape is reported, never raised.
eq(
    I.tuicr_session({ 7, { slug = "r/staged-and-unstaged/abc" }, rows[1] }, { scope = "worktree" }).slug,
    rows[1].slug,
    "rows that aren't objects or lack updated_at are skipped"
)
eq(
    { I.tuicr_result(rows[1], { "x" }, record, false) },
    { nil, "tuicr printed a comment that isn't a JSON object" },
    "comment that isn't an object"
)
local tuicr_tool = I.review_tools[2]
eq({ I.review_tools[1].name, tuicr_tool.name }, { "leaf", "tuicr" }, "leaf, then tuicr")
local function fake_run(list, comments)
    return function(argv)
        if argv[3] == "list" then return true, list, "" end
        return true, comments, ""
    end
end
-- result: the review's session, then its comments, from tuicr's own CLI.
local rows_json = '[{"slug":"s/staged-and-unstaged/abc","updated_at":"2026-11-29T17:11:00"}]'
local got = tuicr_tool:result(
    "/r",
    { scope = "worktree", opened_at = "2026-11-29T17:10:00" },
    fake_run(rows_json, '[{"id":"a","content":"new","created_at":"2026-11-29T17:12:00+00:00"}]'),
    false
)
eq({ got.status, got.comments[1].body }, { "ok", "new" }, "result reads the session's comments")
eq(
    { tuicr_tool:result("/r", record, fake_run(rows_json, '"nope"'), false) },
    { nil, "tuicr review comments printed no JSON" },
    "result with comments that aren't a list"
)

-- leaf's result: its comments for the repo by either path, after the
-- newest id when the review opened; before_open records that id.
local leaf_tool = I.resolve_review_tool("leaf", finder({ "leaf" }), reader_leaf)
local function leaf_run(comments)
    return function(argv)
        if argv[1] == "/bin/pwd" then return true, "/real/r\n", "" end
        return true, comments, ""
    end
end
local leaf_json = '[{"key":"diff:git:/real/r:working","id":4,"file":"a","side":"new",'
    .. '"start_line":1,"end_line":1,"state":"draft","body":"old"},'
    .. '{"key":"diff:git:/real/r:working","id":6,"file":"a","side":"new",'
    .. '"start_line":2,"end_line":2,"state":"draft","body":"new"}]'
eq(leaf_tool:before_open("/r", leaf_run(leaf_json)), { leaf_last_id = 6 }, "leaf before_open")
eq(
    leaf_tool:before_open("/r", function() return false, "", "no store" end),
    { leaf_last_id = "unknown" },
    "leaf before_open fails"
)
-- Not knowing the newest id at open, it passes no older comment off as new.
local lunknown = {
    leaf_tool:result(
        "/r",
        { scope = "worktree", leaf_last_id = "unknown" },
        leaf_run(leaf_json),
        false
    ),
}
eq(lunknown[1], nil, "leaf result, id unknown")
assert(
    tostring(lunknown[2]):find("--all", 1, true),
    "leaf result, id unknown: " .. tostring(lunknown[2])
)
eq(
    #leaf_tool:result(
        "/r",
        { scope = "worktree", leaf_last_id = "unknown" },
        leaf_run(leaf_json),
        true
    ).comments,
    2,
    "leaf result, id unknown, all"
)
local lgot =
    leaf_tool:result("/r", { scope = "worktree", leaf_last_id = 4 }, leaf_run(leaf_json), false)
eq({ lgot.status, #lgot.comments, lgot.comments[1].body }, { "ok", 1, "new" }, "leaf result")
eq(
    { leaf_tool:result("/r", { scope = "worktree" }, leaf_run('"nope"'), false) },
    { nil, "leaf comments printed no JSON" },
    "leaf result without a list"
)

-- check_config: review_tool by name or table; anything else warns.
c, w = config_of({ review_tool = "tuicr" })
eq({ c.review_tool, w }, { "tuicr", {} }, "review_tool name")
c, w = config_of({ review_tool = 3 })
eq({ c.review_tool, w }, {
    nil,
    {
        "review_tool must be a tool name or a table with open, comments and scopes; ignoring it",
    },
}, "bad review_tool")

-- merge_state: this session's changes merged into what the file holds now.
do
    local function e(session, block, extra)
        local t = { session_id = session, block_id = block }
        for k, v in pairs(extra or {}) do
            t[k] = v
        end
        return t
    end
    local week = I.state_max_age
    local fresh = {
        e("s1", "a", { at = 1 }), -- live: kept, at refreshed
        e("s1", "b"), -- written by a call running at the same time: kept
        e("s1", "gone"), -- its pane closed: dropped
        e("s1", "rev", { review = { repo = "/r" } }), -- review: kept though gone
        e("s1", "closed"), -- closed by this call: dropped
        e("s2", "x", { at = 100 }), -- known session: kept however old
        e("s3", "y", { at = 100 }), -- unknown and old: dropped
        e("s3", "z", { at = 200 + week }), -- unknown, recent: kept
        e("s4", "w"), -- no at yet: gets one
    }
    local out = I.merge_state(fresh, {
        session_id = "s1",
        live = { a = true, b = true, closed = true, c = true },
        removed = { closed = true },
        changed = { e("s1", "a", { detail = "new" }), e("s1", "c") },
        sessions = { s1 = true, s2 = true },
        now = 300 + week,
    })
    local now = 300 + week
    eq(out, {
        e("s1", "a", { detail = "new", at = now }),
        e("s1", "b", { at = now }),
        e("s1", "rev", { review = { repo = "/r" } }),
        e("s2", "x", { at = 100 }),
        e("s3", "z", { at = 200 + week }),
        e("s4", "w", { at = now }),
        e("s1", "c", { at = now }),
    }, "merge_state")
    -- Without the session list nothing of another session's is dropped.
    out = I.merge_state(
        { e("s3", "y", { at = 1 }) },
        { session_id = "s1", live = {}, now = 2 * week }
    )
    eq(#out, 1, "merge_state without sessions")
end

-- utc_stamp: tuicr's times, however written, as comparable UTC strings.
eq(I.utc_stamp("2026-11-29T17:10:05Z"), "2026-11-29T17:10:05", "utc Z")
eq(I.utc_stamp("2026-11-29 17:10:05.123456"), "2026-11-29T17:10:05", "space and fraction")
eq(I.utc_stamp("2026-11-30T01:10:05+02:00"), "2026-11-29T23:10:05", "positive offset")
eq(I.utc_stamp("2026-12-31T23:30:00-0130"), "2027-01-01T01:00:00", "negative offset")
eq(I.utc_stamp("2024-02-29T00:00:00"), "2024-02-29T00:00:00", "leap day")
eq(
    { I.utc_stamp("yesterday"), I.utc_stamp(5), I.utc_stamp("2026-11-29T17:10:05 PST") },
    {},
    "not times"
)

-- threads: Atuin's agent threads, the caller's one, and how to resume one.
eq({
    I.harness_for("claude"),
    I.harness_for("claude-code"),
    I.harness_for("codex"),
    I.harness_for("agy"),
    I.harness_for("antigravity"),
    I.harness_for("vim"),
}, { "claude-code", "claude-code", "codex", "antigravity", "antigravity" }, "harness_for")
eq(
    { I.harness_agent("claude-code"), I.harness_agent("antigravity"), I.harness_agent("pi") },
    { "claude", "agy", "pi" },
    "agent name of a harness"
)
eq(
    { I.can_fork("claude-code"), I.can_fork("codex"), I.can_fork("antigravity"), I.can_fork("pi") },
    { true, true, true, false },
    "can_fork"
)
eq(
    I.brief_argv("/bin/claude", "claude-code", "hi", "/p"),
    { "/usr/bin/env", "PATH=/p", "/bin/claude", "hi" },
    "brief_argv claude"
)
eq(
    I.brief_argv("/bin/agy", "antigravity", "hi", "/p"),
    { "/usr/bin/env", "PATH=/p", "/bin/agy", "--prompt-interactive", "hi" },
    "brief_argv agy"
)
do
    local ndjson = table.concat({
        '{"atuin_id":"c2","harness":"codex","cwd":"/r","updated_at":"2026-11-30T11:59:00Z"}',
        '{"atuin_id":"s1","harness":"claude-code","cwd":"/r","parent_kind":"subagent"}',
        '{"atuin_id":"c1","harness":"claude-code","cwd":"/r","session_id":"uuid-1","updated_at":"2026-11-30T11:58:00Z"}',
        "not json",
        '{"atuin_id":"o1","harness":"claude-code","cwd":"/other"}',
    }, "\n")
    local ids = function(list)
        local out = {}
        for i, t in ipairs(list) do
            out[i] = t.atuin_id
        end
        return out
    end
    local all = I.parse_threads(ndjson)
    eq(ids(all), { "c2", "c1", "o1" }, "parse skips subagents and junk")
    eq(ids(I.parse_threads(ndjson, nil, 2)), { "c2", "c1" }, "parse limit")
    -- here_first: this folder's first, then cut, so an old one from here stays.
    local recent = {
        { atuin_id = "n1", cwd = "/o" },
        { atuin_id = "n2", cwd = "/o" },
        { atuin_id = "h1", cwd = "/h" },
        { atuin_id = "n3", cwd = "/o" },
        { atuin_id = "h2", cwd = "/h" },
    }
    eq(ids(I.here_first(recent, "/h", 3)), { "h1", "h2", "n1" }, "here first, then cut")
    eq(ids(I.here_first(recent, "/h", 1)), { "h1" }, "cut within here")
    eq(#I.here_first(recent, "/h"), 5, "no limit")
    eq(
        ids(I.parse_threads(ndjson, function(l) return l:find("/other", 1, true) end)),
        { "o1" },
        "parse keep"
    )
    eq(
        ids(I.parse_threads('{"session":{"atuin_id":"x1","harness":"pi","cwd":"/r"}}')),
        { "x1" },
        "search lines"
    )
    local now = I.epoch("2026-11-30T12:00:00Z")
    eq(I.pane_conversation(all, "/r", "claude-code", { now = now }).atuin_id, "c1", "by harness")
    eq(
        I.pane_conversation(all, "/r", nil, { started = now - 90, now = now }).atuin_id,
        "c2",
        "of any harness"
    )
    eq(I.pane_conversation(all, "/none", nil, { now = now }), nil, "no pane thread")
    eq({
        I.find_thread(all, "c1").atuin_id,
        I.find_thread(all, "uuid-1").atuin_id,
        I.find_thread(all, "o").atuin_id,
    }, { "c1", "c1", "o1" }, "find by id, session id and prefix")
    -- The id found, else why not.
    local function find(threads, id)
        local t, why = I.find_thread(threads, id)
        return t and t.atuin_id or "nil: " .. why
    end
    eq(find(all, "zz"), "nil: atuin has no thread zz", "find nothing")
    eq(find(all, "c"), "nil: ambiguous id c, give more of it", "ambiguous prefix")
    eq(find(all, ""), "nil: give a thread id", "empty id")
    eq(find(all, nil), "nil: give a thread id", "no id")
    -- An exact id wins over the longer ids it starts.
    eq(find({ { atuin_id = "ab1" }, { atuin_id = "ab" } }, "ab"), "ab", "exact id first")
end
-- Which conversation a pane's agent has, with two of the same kind in /r.
do
    local threads = {
        {
            atuin_id = "new",
            session_id = "s-new",
            harness = "codex",
            cwd = "/r",
            updated_at = "2026-11-30T11:59:00.000+00:00",
        },
        {
            atuin_id = "mine",
            session_id = "s-mine",
            harness = "codex",
            cwd = "/r",
            updated_at = "2026-11-30T12:58:00+01:00",
        },
        {
            atuin_id = "old",
            session_id = "s-old",
            harness = "codex",
            cwd = "/r",
            updated_at = "2026-11-29T09:00:00Z",
        },
    }
    local now = I.epoch("2026-11-30T12:00:00Z")
    eq(I.epoch("1970-01-02T00:00:01Z"), 86401, "iso time")
    eq(I.epoch("2026-11-30T12:00:00.313+00:00"), now, "atuin's time with fractions")
    eq(I.epoch("2026-11-30T12:58:00+01:00"), now - 120, "iso time with an offset")
    eq(I.lstart_time("Mon Nov 30 12:00:00 2026"), now, "ps start time")
    eq(I.lstart_time("Tue Dec  1 00:00:00 2026"), now + 12 * 3600, "padded day")
    eq(I.lstart_time("junk"), nil, "not a start time")
    eq(
        I.pane_conversation(threads, "/r", "codex", { session_id = "s-mine" }).atuin_id,
        "mine",
        "the session the agent names"
    )
    local t, why = I.pane_conversation(threads, "/r", "codex", { session_id = "s-gone" })
    assert(t == nil and why:find("no thread for this pane's conversation"), "named but missing")
    t, why = I.pane_conversation(threads, "/r", "codex", { now = now })
    assert(
        t == nil and why:find("2 conversations") and why:find("--thread"),
        "ambiguous: " .. tostring(why)
    )
    eq(
        I.pane_conversation(threads, "/r", "codex", { started = now - 90, now = now }).atuin_id,
        "new",
        "only one updated since the agent started"
    )
    t, why = I.pane_conversation(threads, "/r", "codex", { now = now + 86400 })
    assert(
        t == nil and why:find("no conversation of this pane's agent") and why:find("new"),
        "none active: refused, naming the newest: " .. tostring(why)
    )
end
eq(
    I.resume_argv("/bin/atuin", "c1", "codex", "/p"),
    { "/usr/bin/env", "PATH=/p", "/bin/atuin", "resume", "c1", "--in", "codex" },
    "resume in another agent"
)
eq(
    I.resume_argv("/bin/atuin", "c1", "antigravity", "/p"),
    { "/usr/bin/env", "PATH=/p", "/bin/atuin", "resume", "c1", "--in", "antigravity" },
    "resume in agy"
)
eq(I.resume_argv("/bin/atuin", "c1"), { "/bin/atuin", "resume", "c1" }, "resume in its own agent")
eq(I.thread_title({ title = "  a\n b " }), " a b ", "title on one line")
eq(
    I.thread_title({ preview = string.rep("x", 80) }),
    string.rep("x", 69) .. "…",
    "long title cut"
)
eq(
    I.thread_title({ preview = string.rep("é", 80) }),
    string.rep("é", 69) .. "…",
    "long title cut between characters"
)
eq(I.thread_title({ title = string.rep("é", 70) }), string.rep("é", 70), "70 characters fit")
eq(I.thread_title({}), "(no messages)", "no title")

-- epoch: an RFC 3339 time (Rex's updated_at) as seconds since 1970.
eq(I.epoch("2026-12-01T14:31:20.805825+01:00"), 1796131880, "epoch with offset")
eq(I.epoch("2026-12-01T13:31:20Z"), 1796131880, "epoch UTC")
eq(I.epoch("yesterday"), nil, "not a time")

-- one_line: whitespace (tabs, newlines) as single spaces, cut by characters.
eq(I.one_line("a\tb\n c", 60), "a b c", "one line")
eq(I.one_line(string.rep("é", 61), 60), string.rep("é", 59) .. "…", "cut between characters")
eq(I.one_line(string.rep("x", 60), 60), string.rep("x", 60), "60 fit")
eq(I.one_line("a\27]0;title\7b\194\155c\127", 60), "a]0;titlebc", "no control characters")

-- since: how long ago a status was reported, in its largest whole unit.
local t0 = 1796131880
local at = "2026-12-01T13:31:20Z"
eq(I.since(at, t0 + 5), "5s", "seconds")
eq(I.since(at, t0 + 125), "2m", "minutes")
eq(I.since(at, t0 + 7300), "2h", "hours")
eq(I.since(at, t0 + 3 * 86400 + 5), "3d", "days")
eq(I.since(at, t0 - 3), "0s", "a server clock ahead")
eq(I.since(nil, t0), "", "no time")

return "ok"
