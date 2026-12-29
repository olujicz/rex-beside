-- Tests of rex-beside's pane logic (placement, replacing, closing, the
-- state file, the cowork shell) against tests/fake_rex.lua, a stand-in for
-- Rex's Lua API, so they run without a Rex server. Needs no Rex.
-- Usage: luajit tests/unit_fake.lua REPO. Prints "ok" when every test
-- passes, else each failure.
local repo = assert(arg and arg[1], "usage: unit_fake.lua REPO")
package.path = repo .. "/lua/?.lua;" .. repo .. "/lua/?/init.lua;" .. package.path

local Fake = dofile(repo .. "/tests/fake_rex.lua")
local json = Fake.json

-- The module needs rex while it loads and sets up.
local fake = Fake.new()
local M = require("rex-beside")
local I = M._internal
fake:cleanup()

local function eq(actual, expected, what)
    local a, e = json.encode(actual), json.encode(expected)
    if a ~= e then error((what or "value") .. ": expected " .. e .. ", got " .. a, 2) end
end

local function fails(fn, pattern, what)
    local ok, err = pcall(fn)
    if ok then error(what .. ": expected an error", 2) end
    if pattern and not tostring(err):find(pattern, 1, true) then
        error(what .. ": error " .. tostring(err) .. " lacks " .. pattern, 2)
    end
end

-- The state file's entries.
local function state_file()
    local f = io.open(I.state_path(), "r")
    if not f then return {} end
    local text = f:read("*a")
    f:close()
    return json.decode(text)
end

local function write_state(entries)
    local f = assert(io.open(I.state_path(), "w"))
    f:write(#entries > 0 and json.encode(entries) or "[]")
    f:close()
end

-- Opens a command pane like beside_run does; returns its block ID and note.
local function open(ctx, label, opts)
    opts = opts or {}
    return I.open_beside(ctx, {
        label = label,
        argv = opts.argv or { "sleep", "60" },
        wrap = opts.wrap ~= false,
        place = opts.place,
        force = opts.force,
        fields = opts.fields,
        detail = opts.detail,
        keep = opts.keep,
        hideable = opts.hideable,
        bar_rows = opts.bar_rows,
        hidden_keep = opts.hidden_keep,
    })
end

local tests, names = {}, {}
-- The registered actions: setup registers them once, with the first fake.
local actions
local function test(name, fn)
    names[#names + 1] = name
    tests[name] = fn
end

---------------------------------------------------------------------------
-- The fake itself.

test("fake json round-trips the state file's shapes", function()
    local v = {
        { session_id = "s", block_id = "b", at = 1700000000, place = "right", cowork = true },
        { review = { scope = "worktree", argv = { "a b", 'q"\\\n\t\1' } }, seen = 0.5 },
    }
    eq(json.decode(json.encode(v)), v, "round trip")
    eq(json.decode(' [ 1 , -2.5e1, "\\u00e9\\ud83d\\ude00", true, false ] '), {
        1,
        -25,
        "é😀",
        true,
        false,
    }, "decode")
    eq(json.decode('{"a":null}'), {}, "null")
    eq(json.encode({}), "{}", "empty table")
    fails(function() json.decode("[1,") end, "json.decode", "truncated")
    fails(function() json.decode("[1] x") end, "trailing", "trailing")
end)

test("fake exec runs programs and reports status", function()
    local r = assert(rex.exec({ "/bin/sh", "-c", "printf 'a b'; echo err >&2; exit 3" }))
    eq({ r.ok, r.code, r.stdout, r.stderr }, { false, 3, "a b", "err\n" }, "exit 3")
    r = assert(
        rex.exec({ "/bin/sh", "-c", 'printf %s "$X"; pwd' }, { env = { X = "it's" }, cwd = "/" })
    )
    eq({ r.ok, r.stdout }, { true, "it's/\n" }, "env and cwd")
    eq(rex.exec({ "/bin/cat" }, { stdin = "in" }).stdout, "in", "stdin")
end)

test("fake splits, resizes and closes like Rex", function()
    local ctx = fake:session()
    local a = fake:split(ctx.block_id, { direction = "horizontal", ratio = 0.6, label = "a" })
    local b = fake:split(a.id, { direction = "vertical", ratio = 0.5, label = "b" })
    eq(fake:geometry(ctx.block_id), "0 0 60 100", "caller")
    eq(fake:geometry(b.id), "60 50 40 50", "b")
    eq(
        fake:size_of(a),
        { cell_height_px = 16, cell_width_px = 8, columns = 120, rows = 30 },
        "size"
    )
    assert(rex.call("session.resize_pane", {
        session_id = ctx.session_id,
        direction = "vertical",
        before_block_id = a.id,
        after_block_id = b.id,
        ratio = 0.25,
    }))
    eq(fake:geometry(a.id), "60 0 40 25", "resized")
    assert(rex.call("block.close", { session_id = ctx.session_id, block_id = a.id }))
    eq(fake:geometry(b.id), "60 0 40 100", "collapsed")
    local _, err = rex.call("block.close", { session_id = ctx.session_id, block_id = a.id })
    assert(err, "closing twice fails")
end)

local function floating_layers(session_id)
    local view = assert(rex.call("session.view", { session_id = session_id }))
    local out = {}
    for _, layer in ipairs(view.windows[1].layers) do
        if layer.kind == "floating" then out[#out + 1] = layer end
    end
    return out
end

test("fake floats a new layer, minimizes and closes it", function()
    local ctx = fake:session()
    local reply = assert(rex.call("session.new_layer", {
        session_id = ctx.session_id,
        window_id = fake:block(ctx.block_id).window.id,
        bounds = { 0.1, 0.1, 0.5, 0.5 },
        focus = false,
        layout = { block = { label = "hid" } },
    }))
    local id = reply.block_ids[1]
    assert(reply.layer_id and id, "layer and block")
    eq(fake:block(id).label, "hid", "label")
    eq(fake:layer_of(id).id, reply.layer_id, "layer_of")
    local layers = floating_layers(ctx.session_id)
    eq(#layers, 1, "one layer")
    eq(
        { layers[1].layer_id, layers[1].kind, layers[1].state, layers[1].layout },
        { reply.layer_id, "floating", nil, nil },
        "floating"
    )
    eq(layers[1].blocks, { { block_id = id, label = "hid" } }, "blocks")
    assert(rex.call("session.set_layer_state", {
        session_id = ctx.session_id,
        layer_id = reply.layer_id,
        state = "minimized",
    }))
    eq(floating_layers(ctx.session_id)[1].state, "minimized", "minimized")
    local listed
    for _, b in ipairs(rex.call("session.list_blocks", { session_id = ctx.session_id }).blocks) do
        if b.block_id == id then listed = b end
    end
    eq(listed and listed.window_id, fake:block(ctx.block_id).window.id, "listed")
    assert(rex.call("block.close", { session_id = ctx.session_id, block_id = id }))
    eq(#floating_layers(ctx.session_id), 0, "layer gone")
    eq(fake:layer_of(id), nil, "no layer_of")
    assert(fake:block(ctx.block_id), "caller survives")
end)

test("fake moves a block into a float and back", function()
    local ctx = fake:session()
    local a = fake:split(ctx.block_id, { label = "a" })
    local reply = assert(rex.call("session.float_block", {
        session_id = ctx.session_id,
        block_id = a.id,
        bounds = { 0.2, 0.2, 0.4, 0.4 },
    }))
    assert(reply.layer_id, "layer_id")
    eq(fake:rects(ctx.block_id)[a.id], nil, "left the tiled layout")
    eq(fake:geometry(ctx.block_id), "0 0 100 100", "caller fills the tab")
    eq(#floating_layers(ctx.session_id), 1, "floating")
    assert(rex.call("session.move_block", {
        session_id = ctx.session_id,
        block_id = a.id,
        anchor_block_id = ctx.block_id,
        direction = "horizontal",
        side = "after",
        ratio = 0.5,
    }))
    assert(fake:rects(ctx.block_id)[a.id], "back in the tiled layout")
    eq(fake:geometry(a.id), "50 0 50 100", "right half")
    eq(#floating_layers(ctx.session_id), 0, "empty layer removed")
    eq(fake:layer_of(a.id), nil, "no layer_of")
end)

---------------------------------------------------------------------------
-- Where panes go.

test("first pane goes right of a wide caller", function()
    local ctx = fake:session({ cols = 300, rows = 60 })
    local id, note = open(ctx, "a")
    eq(note, nil, "note")
    eq(fake:block(id).label, "a", "label")
    eq(fake:geometry(ctx.block_id), "0 0 55 100", "caller")
    eq(fake:geometry(id), "55 0 45 100", "a")
    local split = fake:calls_of("session.new_split")[1]
    eq(
        { split.anchor_id, split.direction, split.side, split.ratio, split.focus },
        { ctx.block_id, "horizontal", "after", 0.55, false },
        "split"
    )
    local command = fake:block(id).options.command
    eq(
        { command[1], command[2], command[3], command[4]:match("run%.sh$"), command[5] },
        { "/usr/bin/env", "BESIDE_CLOSE_UNLESS_FAILED=1", "/bin/sh", "run.sh", "a" },
        "wrap"
    )
    local saved = state_file()
    eq(#saved, 1, "one entry")
    eq(
        { saved[1].session_id, saved[1].block_id, saved[1].place, saved[1].window_id },
        { ctx.session_id, id, "right", fake:block(ctx.block_id).window.id },
        "entry"
    )
    assert(type(saved[1].at) == "number", "at is set")
end)

test("first pane goes below a nearly square caller", function()
    -- 960 x 800 px in 8 x 16 cells.
    local ctx = fake:session({ cols = 120, rows = 50 })
    local id = open(ctx, "a")
    eq(fake:geometry(id), "0 55 100 45", "a")
    eq(state_file()[1].place, "below", "place")
end)

test("the shape is measured in pixels, not cells", function()
    -- 100 x 50 cells is wide in cells but tall in pixels with 8 x 32 cells.
    local ctx = fake:session({ cols = 100, rows = 50, cw = 8, ch = 32 })
    eq(fake:geometry(open(ctx, "a")), "0 55 100 45", "tall cells")
    ctx = fake:session({ cols = 100, rows = 50, cw = 16, ch = 16 })
    eq(fake:geometry(open(ctx, "a")), "55 0 45 100", "square cells")
end)

test("a pane's own ratio sizes a new stack, not a stack it joins", function()
    local ctx = fake:session()
    local review = I.open_beside(ctx, { label = "review", argv = { "sleep", "60" }, ratio = 70 })
    eq(fake:geometry(review), "30 0 70 100", "review starts the column at 70%")
    local other = open(ctx, "b")
    eq(fake:geometry(other), "30 50 70 50", "a later pane shares the column")
end)

test("a review opens at review_ratio", function()
    local seen
    local open_beside, resolve, config = I.open_beside, I.resolve_review_tool, M.config
    I.open_beside = function(_, opts)
        seen = opts
        return "block:review"
    end
    I.resolve_review_tool = function()
        return { name = "fake", path = "/bin/true", open = { "true" }, scopes = { worktree = {} } }
    end
    local dir = fake.tmp .. "/review-repo"
    os.execute("mkdir -p '" .. dir .. "' && git -C '" .. dir .. "' init -q")
    local ok, err = pcall(function()
        local ctx = fake:session()
        M.config = { ratio = 45, review_ratio = 70 }
        I.open_review(ctx, { cwd = dir })
        eq(seen.ratio, 70, "with review_ratio")
        M.config = { ratio = 45 }
        I.open_review(ctx, { cwd = dir })
        eq(seen.ratio, nil, "without it, setup's ratio")
    end)
    I.open_beside, I.resolve_review_tool, M.config = open_beside, resolve, config
    assert(ok, err)
end)

test("a progress bar is a short row below the caller, outside the stacks", function()
    local ctx = fake:session()
    local function bar(label)
        return I.open_beside(ctx, { label = label, argv = { "sleep", "60" }, bar_rows = 4 })
    end
    local b = bar("ci")
    eq(fake:geometry(b), "0 93 100 7", "4 of 60 rows, below the caller")
    -- Other panes still pick their place by the caller's shape and keep
    -- their own stack; the bar keeps its height.
    local a = open(ctx, "a")
    eq(fake:geometry(a), "55 0 45 93", "a column beside the caller, not below")
    eq(fake:geometry(b), "0 93 100 7", "the bar is not evened out")
    -- Replaced, it stays as high.
    local b2 = bar("ci")
    eq(fake:geometry(b2), "0 93 100 7", "in the old bar's slot, as high")
end)

test("music plays in the smaller of a strip below and a column beside", function()
    local dir = os.tmpname()
    os.remove(dir)
    os.execute("mkdir -p " .. dir)
    local leaf = assert(io.open(dir .. "/leaf", "w"))
    leaf:write(
        "#!/bin/sh\necho 'Usage: leaf [open] [file.pdf]'; echo '       leaf play <file | link | words>'\n"
    )
    leaf:close()
    os.execute("chmod +x " .. dir .. "/leaf")
    local function play(ctx, place)
        return I.play(ctx, { target = "some song", search_path = dir, place = place }).block_id
    end
    -- 300 by 60: 33 columns are a smaller share than 12 rows.
    local wide = fake:session()
    eq(fake:geometry(play(wide)), "89 0 11 100", "a 33-column column")
    eq(fake:geometry(play(wide)), "89 0 11 100", "replaced in its slot, as wide")
    -- 100 by 60: 12 rows are the smaller share.
    local tall = fake:session({ cols = 100 })
    eq(fake:geometry(play(tall)), "0 79 100 21", "a 12-row strip")
    eq(fake:geometry(play(tall)), "0 79 100 21", "replaced in its slot, as high")
    eq(fake:geometry(play(fake:session(), "below")), "0 79 100 21", "-p below: the strip")
    eq(
        fake:geometry(play(fake:session({ cols = 100 }), "right")),
        "67 0 34 100",
        "-p right: the column"
    )
    -- Too small for either: an ordinary pane.
    eq(
        fake:geometry(play(fake:session({ cols = 60, rows = 15 }))),
        "0 55 100 45",
        "an ordinary pane"
    )
    os.execute("rm -rf " .. dir)
end)

test("a pane that replaces a progress bar picks its own place", function()
    local ctx = fake:session()
    I.open_beside(ctx, { label = "ci", argv = { "sleep", "60" }, bar_rows = 4 })
    local a = open(ctx, "ci")
    eq(fake:geometry(a), "55 0 45 100", "a column beside the caller, not the bar's slot")
end)

test("later panes join the stack and share it evenly", function()
    local ctx = fake:session()
    local a, b, c = open(ctx, "a"), open(ctx, "b"), open(ctx, "c")
    eq(fake:geometry(ctx.block_id), "0 0 55 100", "caller keeps its size")
    eq(fake:geometry(a), "55 0 45 33", "a")
    eq(fake:geometry(b), "55 33 45 33", "b")
    eq(fake:geometry(c), "55 67 45 33", "c")
    -- Replacing keeps the place; closing evens out the rest. (Force: b's
    -- command still runs.)
    local b2 = open(ctx, "b", { force = true })
    assert(b2 ~= b and fake:block(b) == nil, "old b closed")
    eq(fake:geometry(b2), "55 33 45 33", "replace in place")
    eq(I.close_side_panes(ctx, "a"), 1, "closed a")
    eq(fake:geometry(b2), "55 0 45 50", "b after close")
    eq(fake:geometry(c), "55 50 45 50", "c after close")
end)

test("a column and a row, each balanced on its own", function()
    local ctx = fake:session()
    local plan = open(ctx, "plan", { place = "right" })
    local logs = open(ctx, "logs", { place = "below" })
    local tests_ = open(ctx, "tests", { place = "below" })
    local more = open(ctx, "more")
    eq(fake:geometry(ctx.block_id), "0 0 55 55", "caller")
    eq(fake:geometry(plan), "55 0 45 100", "plan")
    eq(fake:geometry(logs), "0 55 18 45", "logs")
    eq(fake:geometry(tests_), "18 55 18 45", "tests")
    eq(fake:geometry(more), "37 55 18 45", "a pane without a place joins the last one used")
    -- Replacing with another place moves the pane there.
    plan = open(ctx, "plan", { place = "below", force = true })
    eq(fake:geometry(ctx.block_id), "0 0 100 55", "caller after move")
    eq(fake:geometry(plan), "75 55 25 45", "plan moved below")
    fails(function() open(ctx, "x", { place = "left" }) end, "place must be right or below", "left")
end)

test("a pane goes to the other stack when there is no room", function()
    -- 50 columns: 45% of them is too narrow for a pane on the right.
    local ctx = fake:session({ cols = 50, rows = 60 })
    local id, note = open(ctx, "x", { place = "right" })
    eq(note, "not enough room on the right; opened x below", "note")
    eq(fake:geometry(id), "0 55 100 45", "below")
    eq(state_file()[1].place, "below", "recorded place")
end)

test("a zoomed caller measures the window by its own cells", function()
    local ctx = fake:session({ cols = 300, rows = 60 })
    open(ctx, "a")
    rex.call("session.zoom_block", { session_id = ctx.session_id, block_id = ctx.block_id })
    -- Zoomed, the caller fills the 300 x 60 window; unzoomed it would make
    -- the window seem 545 columns wide. Either way b joins the column.
    local b = open(ctx, "b")
    eq(fake:geometry(b), "55 50 45 50", "b")
end)

---------------------------------------------------------------------------
-- Replacing.

test("a pane with the same label is replaced", function()
    local ctx = fake:session()
    local first = open(ctx, "logs")
    fake:block(first).records = { { app = "beside", state = "done" } }
    local second = open(ctx, "logs")
    assert(first ~= second, "a new pane")
    assert(fake:block(first) == nil, "old pane closed")
    local saved = state_file()
    eq(#saved, 1, "one entry")
    eq(saved[1].block_id, second, "the new pane recorded")
    -- Only labels in this tab count.
    local other = fake:window(ctx.session_id)
    local other_ctx = { session_id = ctx.session_id, block_id = other }
    local there = open(other_ctx, "logs")
    assert(fake:block(second), "this tab's pane stays")
    eq(#state_file(), 2, "two entries")
    assert(fake:block(there).window ~= fake:block(second).window, "different tabs")
end)

test("a running command is replaced only with force", function()
    local ctx = fake:session()
    local id = open(ctx, "tests")
    fake:block(id).records = { { app = "beside", state = "working", msg = "npm test" } }
    fails(function() open(ctx, "tests") end, "still running", "running")
    assert(fake:block(id), "still open")
    eq(#fake:calls_of("session.new_split"), 1, "no pane opened")
    -- A status record with an id belongs to something else.
    fake:block(id).records = { { id = "x", state = "working" }, { state = "done", app = "beside" } }
    local done = open(ctx, "tests")
    fake:block(done).records = { { app = "beside", state = "working" } }
    local forced = open(ctx, "tests", { force = true })
    assert(fake:block(done) == nil and fake:block(forced), "forced")
end)

test("a status the command reports itself doesn't end it", function()
    local ctx = fake:session()
    local id = open(ctx, "tests")
    for _, state in ipairs({ "blocked", "done", "error", "idle" }) do
        fake:block(id).records = { { state = state, app = "terraform", msg = "Apply?" } }
        fails(function() open(ctx, "tests") end, "still running", "replaced while " .. state)
        eq(I.close_side_panes(ctx, nil, false), 0, "closed while " .. state)
        -- beside wait goes by this: only blocked is shown as reported.
        local shown, detail = I.pane_state(ctx, id, { wrapped = true })
        eq({ shown, detail }, { state == "blocked" and "blocked" or "running", "Apply?" }, state)
    end
    -- run.sh gone without a last report (killed): the process decides.
    fake:block(id).process.child = nil
    eq(I.close_side_panes(ctx, nil, false), 1, "closed once it exited")
end)

test("a pane that asks the user counts as running and stays in view", function()
    local ctx = fake:session()
    local id = I.open_beside(ctx, { label = "login", argv = { "gh" }, wrap = true, asks = true })
    local argv = fake:block(id).options.command
    local asks = false
    for _, word in ipairs(argv) do
        asks = asks or word == "BESIDE_ASKS=1"
    end
    assert(asks, "run.sh told that it asks")
    fake:block(id).records = { { app = "beside", state = "blocked", msg = "Waiting" } }
    fails(function() open(ctx, "login") end, "still running", "replaced while it asks")
    eq(I.close_side_panes(ctx, nil, false), 0, "closed while it asks")
end)

test("news goes to the pane that opened the one that ended", function()
    local ctx = fake:session()
    local other = { session_id = ctx.session_id, block_id = fake:window(ctx.session_id) }
    open(ctx, "quiet")
    eq(I.news(ctx, {}).enabled, false, "off by default")
    M.config = { ratio = 45, agent = { wake = true } }
    local ok, err = pcall(function()
        local id = open(ctx, "tests")
        local got = I.news(ctx, {})
        eq({ got.pending, got.text }, { true, "" }, "running, nothing yet")
        eq(I.news(other, {}).pending, false, "not the other pane's")
        local function ended()
            local f = assert(io.open(got.dir .. "/" .. id:gsub("[^%w-]", "_"), "w"))
            f:write("tests\terror\tExit 1 after 3s\n")
            f:close()
        end
        ended()
        eq(I.news(other, {}).text, "", "not the other pane's news")
        local line = "- tests: error, Exit 1 after 3s; beside wait tests prints its output"
        eq(I.news(ctx, {}).text, line, "the news")
        eq(I.news(ctx, {}).text, "", "told once")
        ended()
        I.news(ctx, { seen = id })
        eq(I.news(ctx, {}).text, "", "dropped once its result was read")
    end)
    M.config = { ratio = 45 }
    if not ok then error(err, 0) end
end)

test("a command whose run.sh hasn't reported yet still runs", function()
    local ctx = fake:session()
    local id = open(ctx, "tests")
    eq(fake:block(id).records, {}, "no status yet")
    fails(function() open(ctx, "tests") end, "still running", "replaced before its first report")
    eq(I.close_side_panes(ctx, nil, false), 0, "closed as finished")
    -- Once its process is gone, it's finished.
    fake:block(id).process.child = nil
    eq(I.close_side_panes(ctx, nil, false), 1, "closed once it exited")
    -- A pane that isn't run.sh's (a viewer) has no status of its own and
    -- never counts as running.
    open(ctx, "markdown", { wrap = false })
    eq(I.close_side_panes(ctx, nil, false), 1, "viewer closed")
end)

test("panes rex-beside didn't open are never replaced", function()
    local ctx = fake:session()
    fake:split(ctx.block_id, { label = "mine" })
    fails(function() open(ctx, "mine") end, "can't replace", "user's pane")
    fake:block(ctx.block_id).label = "me"
    fails(function() open(ctx, "me") end, "can't replace", "the caller")
    open(ctx, "editor", { wrap = false, fields = { editor = "plain", file = "/x" } })
    fails(function() open(ctx, "editor") end, "is an editor", "editor")
    I.open_cowork(ctx, {})
    fails(function() open(ctx, "cowork") end, "shared shell", "cowork")
    local review = open(ctx, "review", { fields = { review = { repo = "/r" } } })
    fails(function() open(ctx, "review") end, "is a review", "review")
    open(ctx, "review", { fields = { review = { repo = "/r" } } })
    assert(not fake:block(review), "a new review replaces it")
    -- The replaced review's record stays for beside comments.
    eq(#state_file(), 4, "only rex-beside's panes recorded")
end)

test("replace_ids says why it refuses each kind of pane", function()
    local ctx = fake:session()
    local function refusal(entry, review)
        local st = {
            window = "w",
            blocks = { b = { block_id = "b", window_id = "w", label = "x" } },
            tab = { b = entry },
        }
        local ok, err = pcall(I.replace_ids, ctx, st, "x", review)
        return ok and "replaced" or err
    end
    eq({
        refusal(nil),
        refusal({ editor = "nvim" }),
        refusal({ review = {} }),
        refusal({ review = {} }, true),
        refusal({ agent = "codex" }),
        refusal({ cowork = true }),
        refusal({}),
    }, {
        'a pane labelled "x" that rex-beside can\'t replace is already in this tab'
            .. " (one it didn't open, or the one you're running in); use another label",
        "the x pane is an editor, which rex-beside never replaces; use another label",
        "the x pane is a review, which only a new review replaces; use another label",
        "replaced",
        "the x pane holds an agent conversation, which rex-beside never replaces; close it first",
        "the x pane is the shared shell, which rex-beside never replaces; use another label",
        "replaced",
    }, "refusals")
end)

test("a pane that can't be recorded is closed again", function()
    local ctx = fake:session()
    local before = #fake:calls_of("session.new_split")
    -- The state folder can't be made: its parent is a file.
    local file = fake.tmp .. "/afile"
    assert(io.open(file, "w")):close()
    M.ctx = { data_dir = file .. "/state" }
    fails(function() open(ctx, "a") end, "can't save rex-beside's state", "unwritable")
    eq(#fake:calls_of("session.new_split"), before + 1, "a pane was opened")
    eq(#fake:calls_of("block.close"), 1, "and closed again")
    eq(#rex.call("session.list_blocks", ctx).blocks, 1, "only the caller is left")
end)

---------------------------------------------------------------------------
-- Closing and status.

test("closing skips running commands, the editor and the cowork shell", function()
    local ctx = fake:session()
    local running = open(ctx, "running")
    fake:block(running).records = { { app = "beside", state = "working" } }
    local done = open(ctx, "done")
    fake:block(done).records = { { app = "beside", state = "done" } }
    local viewer = open(ctx, "plan", { wrap = false })
    local editor = open(ctx, "editor", { wrap = false, fields = { editor = "plain", file = "/x" } })
    local cowork = I.open_cowork(ctx, {})
    local user = fake:split(ctx.block_id, { label = "user" }).id
    eq(I.close_side_panes(ctx), 2, "closed done and plan")
    assert(not fake:block(done) and not fake:block(viewer), "finished ones closed")
    assert(fake:block(running) and fake:block(editor), "running and editor stay")
    assert(fake:block(cowork) and fake:block(user), "cowork and the user's pane stay")
    eq(I.close_side_panes(ctx, nil, true), 1, "force closes the running one")
    assert(not fake:block(running), "running closed")
    assert(fake:block(editor) and fake:block(cowork), "force leaves the editor and cowork")
    fails(function() I.close_side_panes(ctx, "editor") end, "can't check", "plain editor")
    eq(I.close_side_panes(ctx, "cowork"), 1, "naming cowork closes it")
    eq(I.close_side_panes(ctx, "user"), 0, "never the user's pane")
    local left = {}
    for _, e in ipairs(state_file()) do
        left[#left + 1] = e.block_id
    end
    eq(left, { editor }, "state file")
end)

test("a bare close leaves agent conversations", function()
    local ctx = fake:session()
    local agent = open(ctx, "codex", { wrap = false, fields = { agent = true } })
    local done = open(ctx, "done")
    fake:block(done).records = { { app = "beside", state = "done" } }
    eq(I.close_side_panes(ctx), 1, "closed done")
    eq(I.close_side_panes(ctx, nil, true), 0, "force leaves it too")
    assert(fake:block(agent), "the agent stays")
    eq(I.close_side_panes(ctx, "codex"), 1, "naming it closes it")
end)

test("finished panes don't include an open review", function()
    local ctx = fake:session()
    local id = open(ctx, "review", { fields = { review = { repo = "/r" } } })
    fake:block(id).records = { { app = "beside", state = "working" } }
    eq(I.close_side_panes(ctx), 0, "closed while the tool runs")
    local call = rex.call
    rawset(rex, "call", function(method, params)
        if method:find("%.process$") then return nil, "timeout" end
        return call(method, params)
    end)
    local ok, closed = pcall(I.close_side_panes, ctx)
    rawset(rex, "call", call)
    eq({ ok, closed }, { true, 0 }, "closed while Rex doesn't say")
    -- A new review still replaces it, and force or its name closes it.
    local new = open(ctx, "review", { fields = { review = { repo = "/r" } } })
    assert(not fake:block(id) and fake:block(new), "replaced by a review")
    eq(I.close_side_panes(ctx, nil, true), 1, "force closes it")
    new = open(ctx, "review", { fields = { review = { repo = "/r" } } })
    fake:block(new).process.child = nil
    eq(I.close_side_panes(ctx), 1, "closed once its tool ended")
end)

test("a command Rex says nothing about counts as running", function()
    local ctx = fake:session()
    local id = open(ctx, "apply")
    fake:block(id).records = { { app = "beside", state = "working" } }
    local call = rex.call
    rawset(rex, "call", function(method, params)
        if method:find("%.process$") or method:find("%.program_status$") then
            return nil, "timeout"
        end
        return call(method, params)
    end)
    local ok, err = pcall(function()
        fails(function() open(ctx, "apply") end, "didn't say whether", "replaced")
        eq(I.close_side_panes(ctx), 0, "closed as finished")
        eq((I.command_running(ctx, id, { wrapped = true })), true, "running")
    end)
    rawset(rex, "call", call)
    assert(ok, err)
    assert(fake:block(id), "the command still runs")
end)

test("two cowork calls at once open one shell", function()
    local ctx = fake:session()
    local save, other = I.save_state, nil
    assert(os.execute("mkdir -p '" .. I.state_path():gsub("/[^/]*$", "") .. "'"))
    I.save_state = function(c, st, changed, settle)
        -- The other call's shell is recorded just before this one's.
        other = fake:split(ctx.block_id, { label = "cowork" }).id
        write_state({
            {
                session_id = ctx.session_id,
                block_id = other,
                window_id = st.window,
                place = "right",
                cowork = true,
            },
        })
        return save(c, st, changed, settle)
    end
    local ok, id, new = pcall(I.open_cowork, ctx, {})
    I.save_state = save
    eq({ ok, id, new }, { true, other, false }, "the first shell")
    eq(#rex.call("session.list_blocks", ctx).blocks, 2, "one shell")
    eq(#state_file(), 1, "one entry")
end)

test("cowork doesn't open beside another pane labelled cowork", function()
    local ctx = fake:session()
    open(ctx, "cowork")
    fails(function() I.open_cowork(ctx, {}) end, "isn't the shared shell", "a second cowork pane")
    eq(#rex.call("session.list_blocks", ctx).blocks, 2, "nothing opened")
end)

test("a review that opened isn't a failure when old records can't go", function()
    local ctx = fake:session()
    local repo_dir = fake.tmp .. "/review-repo"
    assert(os.execute("git init -q '" .. repo_dir .. "'"))
    local resolve, tab_state, calls = I.resolve_review_tool, I.tab_state, 0
    I.resolve_review_tool = function()
        return { name = "fake", path = "/bin/true", open = { "true" }, scopes = { worktree = {} } }
    end
    I.tab_state = function(c)
        calls = calls + 1
        if calls > 1 then error("listing failed", 0) end
        return tab_state(c)
    end
    local ok, got = pcall(I.open_review, ctx, { cwd = repo_dir })
    I.resolve_review_tool, I.tab_state = resolve, tab_state
    assert(ok, got)
    assert(fake:block(got.block_id), "the review's block ID")
    assert(got.note:find("listing failed", 1, true), "noted: " .. tostring(got.note))
    eq(state_file()[1].block_id, got.block_id, "recorded")
end)

test("folders are refused before a pane opens", function()
    local ctx = fake:session()
    local dir = fake.tmp .. "/folder.md"
    assert(os.execute("mkdir -p '" .. dir .. "'"))
    for name, run in pairs({
        show = function() I.show_markdown(ctx, { path = dir }) end,
        view = function() I.view(ctx, { target = dir }) end,
        play = function() I.play(ctx, { target = dir }) end,
    }) do
        fails(run, "is a folder, not a file", name)
    end
    eq(#rex.call("session.list_blocks", ctx).blocks, 1, "nothing opened")
    local empty = fake.tmp .. "/empty.md"
    assert(io.open(empty, "w")):close()
    eq(I.unreadable(empty), nil, "an empty file can be read")
end)

test("news folders nobody used for long are removed", function()
    local ctx = fake:session()
    M.config = { ratio = 45, agent = { wake = true } }
    local ok, err = pcall(function()
        local old, recent = I.dir("old"), I.dir("recent")
        assert(os.execute(("mkdir -p '%s' '%s'"):format(old, recent)))
        assert(os.execute(("touch '%s/.waiter'; touch -t 202001010000 '%s'"):format(old, old)))
        open(ctx, "tests")
        assert(not os.rename(old, old), "the old folder is still there")
        assert(os.rename(recent, recent), "the recent folder is gone")
        assert(os.rename(I.dir(ctx.block_id), I.dir(ctx.block_id)), "no folder for the caller")
    end)
    M.config = { ratio = 45 }
    assert(ok, err)
end)

test("atuin's JSON lines and help are read however they are spaced", function()
    eq(I.line_has('{"a":"x","cwd": "/r/a b"}', "cwd", "/r/a b"), true, "a space")
    eq(I.line_has('{"cwd":"/r"}', "cwd", "/r"), true, "none")
    eq(I.line_has('{"cwd":"/r/sub"}', "cwd", "/r"), false, "a longer path")
    eq(I.line_has('{"old_cwd":"/r"}', "cwd", "/r"), false, "another key")
    eq(I.lists_option("Options:\n      --fork  Fork it\n", "fork"), true, "long only")
    eq(I.lists_option("  -f, --fork  Fork it\n", "fork"), true, "after a short form")
    eq(I.lists_option("  --in X  not with --fork\n  --forked\n", "fork"), false, "only mentioned")
end)

test("closing by label closes a running command", function()
    local ctx = fake:session()
    local id = open(ctx, "server")
    fake:block(id).records = { { app = "beside", state = "working" } }
    eq(I.close_side_panes(ctx, "server"), 1, "closed")
    eq(state_file(), {}, "state file empty")
end)

test("status lists the tab's panes in reading order", function()
    local ctx = fake:session()
    local a = open(ctx, "a", { detail = "Running a" })
    local b = open(ctx, "b")
    fake:block(a).records = { { app = "beside", state = "working", msg = "building" } }
    fake:block(b).records = {}
    fake:block(b).process = { last_exit = { error = "exit status 2", exit_code = 2 } }
    fake:split(ctx.block_id, { label = "user" })
    eq(
        I.status(ctx),
        table.concat({
            "a\tworking\tbuilding\t" .. a .. "\tright\t\t",
            "b\texited\texit 2\t" .. b .. "\tright\t\t",
        }, "\n"),
        "status"
    )
    fake:block(b).process = { last_exit = { error = "signal: killed" } }
    eq(I.pane_list(ctx, "b")[1].detail, "signal: killed", "killed by a signal")
    fake:block(a).records = {}
    eq(I.pane_list(ctx, "a")[1].state, "running", "running from its process")
    eq(I.pane_list(ctx, "a")[1].detail, "Running a", "detail")
end)

---------------------------------------------------------------------------
-- Hidden panes: minimized floats.

local function has(list, value)
    for _, v in ipairs(list) do
        if v == value then return true end
    end
    return false
end

test("Rex keeps a wrapped pane and run.sh closes it unless it failed", function()
    local ctx = fake:session()
    local id = open(ctx, "build")
    eq(fake:block(id).options.exit, { on_completion = false }, "Rex keeps it after exit")
    local command = fake:block(id).options.command
    eq(command[1], "/usr/bin/env", "env first")
    assert(has(command, "BESIDE_CLOSE_UNLESS_FAILED=1"), "flag: " .. json.encode(command))
    -- With keep, the pane stays anyway: run.sh is not told to close it.
    local kept = open(ctx, "other", { keep = true })
    assert(not has(fake:block(kept).options.command, "BESIDE_CLOSE_UNLESS_FAILED=1"), "kept")
    -- A viewer isn't run.sh's: Rex closes it when it exits.
    local viewer = open(ctx, "markdown", { wrap = false })
    eq(fake:block(viewer).options.exit, nil, "Rex closes a viewer")
end)

test("a hidden pane opens in a minimized float, out of the stacks", function()
    local ctx = fake:session()
    local id = open(ctx, "build", { place = "hidden", hideable = true })
    local layer = fake:layer_of(id)
    assert(layer, "in a float")
    eq(layer.state, "minimized", "minimized")
    eq(fake:rects(ctx.block_id)[id], nil, "not in the tiled layout")
    eq(fake:geometry(ctx.block_id), "0 0 100 100", "caller keeps the tab")
    local call = fake:calls_of("session.new_layer")[1]
    eq(
        { call.focus, call.bounds, call.window_id },
        { false, I.hidden_bounds, fake:block(ctx.block_id).window.id },
        "new_layer"
    )
    eq(call.layout.block.options.exit, { on_completion = false }, "Rex keeps it after exit")
    local command = fake:block(id).options.command
    eq(command[1], "/usr/bin/env", "env first")
    assert(has(command, "BESIDE_HIDDEN=1"), "BESIDE_HIDDEN: " .. json.encode(command))
    assert(has(command, "BESIDE_SESSION=" .. ctx.session_id), "BESIDE_SESSION")
    assert(has(command, "BESIDE_KEEP="), "BESIDE_KEEP empty")
    local saved = state_file()
    eq(#saved, 1, "one entry")
    eq(
        { saved[1].block_id, saved[1].place, saved[1].hidden, saved[1].layer_id },
        { id, "hidden", true, layer.id },
        "entry"
    )
    eq(#fake:calls_of("session.resize_pane"), 0, "nothing evened out")
end)

test("a kept hidden pane tells run.sh so", function()
    local ctx = fake:session()
    local id = open(ctx, "build", { place = "hidden", hideable = true, hidden_keep = true })
    assert(has(fake:block(id).options.command, "BESIDE_KEEP=1"), "BESIDE_KEEP=1")
end)

test("the next pane still picks its stack after a hidden one", function()
    local ctx = fake:session()
    open(ctx, "build", { place = "hidden", hideable = true })
    local id = open(ctx, "logs")
    eq(fake:geometry(id), "55 0 45 100", "as in a fresh tab")
    eq(state_file()[2].place, "right", "place")
end)

test("replacing a hidden pane by label keeps it hidden", function()
    local ctx = fake:session()
    local old = open(ctx, "build", { place = "hidden", hideable = true })
    local id = open(ctx, "build", { hideable = true, force = true })
    assert(id ~= old, "a new pane")
    assert(fake:block(old) == nil, "the old one closed")
    eq(fake:layer_of(id) and fake:layer_of(id).state, "minimized", "in a minimized float")
    local saved = state_file()
    eq(#saved, 1, "one build entry")
    eq({ saved[1].block_id, saved[1].place }, { id, "hidden" }, "entry")
end)

test("only run and watch can be hidden", function()
    local ctx = fake:session()
    fails(
        function() open(ctx, "x", { place = "hidden" }) end,
        "only run and watch can be hidden",
        "not hideable"
    )
    fails(
        function() open(ctx, "x", { place = "hidden", hideable = true, bar_rows = 4 }) end,
        "a progress bar can't be hidden",
        "bar"
    )
    eq(#fake:calls_of("session.new_layer"), 0, "nothing opened")
    eq(state_file(), {}, "nothing recorded")
end)

test("a hidden pane that can't be minimized is closed again", function()
    local ctx = fake:session()
    fake.refuse = { ["session.set_layer_state"] = "refused" }
    local ok, err = pcall(open, ctx, "build", { place = "hidden", hideable = true })
    fake.refuse = nil
    assert(not ok, "fails")
    assert(tostring(err):find("refused", 1, true), tostring(err))
    eq(#fake:calls_of("session.close_layer"), 1, "layer closed")
    eq(fake:labelled(ctx, "build"), nil, "no pane left")
    eq(state_file(), {}, "nothing recorded")
end)

test("a Rex without floating layers says hidden panes need a newer one", function()
    local ctx = fake:session()
    fake.refuse =
        { ["session.new_layer"] = "netapi: no handler (status=404 code=method_not_found)" }
    local ok, err = pcall(open, ctx, "build", { place = "hidden", hideable = true })
    fake.refuse = nil
    assert(not ok, "fails")
    assert(tostring(err):find("need a newer Rex", 1, true), tostring(err))
    eq(state_file(), {}, "nothing recorded")
end)

test("status reports a hidden pane's place", function()
    local ctx = fake:session()
    local id = open(ctx, "build", { place = "hidden", hideable = true })
    local line = I.status(ctx)
    local suffix = "\t" .. id .. "\thidden\thidden\t"
    eq(line:sub(-#suffix), suffix, "ends in the place and started hidden")
    -- Moved into view, it is still a pane started hidden.
    I.move_pane(ctx, "build", "right")
    suffix = "\t" .. id .. "\tright\thidden\t"
    eq(I.status(ctx):sub(-#suffix), suffix, "in view, started hidden")
end)

test("move brings a hidden pane into view and hides it again", function()
    local ctx = fake:session()
    local id = open(ctx, "build", { place = "hidden", hideable = true })
    local moved, note = I.move_pane(ctx, "build", "right")
    eq({ moved, note }, { id }, "the same pane, no note")
    assert(fake:rects(ctx.block_id)[id], "in the tiled layout")
    eq(fake:geometry(id), "55 0 45 100", "on the right")
    eq(fake:layer_of(id), nil, "no float left")
    local saved = state_file()
    eq(#saved, 1, "one entry")
    eq(
        { saved[1].block_id, saved[1].place, saved[1].hidden, saved[1].layer_id },
        { id, "right", true },
        "entry in view"
    )
    -- Already there: nothing changes.
    eq(I.move_pane(ctx, "build", "right"), id, "already right")
    eq(#fake:calls_of("session.move_block"), 1, "moved once")
    eq(I.move_pane(ctx, "build", "hidden"), id, "hidden again")
    local layer = fake:layer_of(id)
    assert(layer, "in a float")
    eq(layer.state, "minimized", "minimized")
    eq(layer.bounds, I.hidden_bounds, "bounds")
    eq(fake:rects(ctx.block_id)[id], nil, "out of the tiled layout")
    eq(fake:geometry(ctx.block_id), "0 0 100 100", "caller has the tab back")
    saved = state_file()
    eq(
        { saved[1].block_id, saved[1].place, saved[1].hidden, saved[1].layer_id },
        { id, "hidden", true, layer.id },
        "entry hidden"
    )
    eq(I.move_pane(ctx, "build", "hidden"), id, "already hidden")
    eq(#fake:calls_of("session.float_block"), 1, "floated once")
    -- Into view again from the minimized float.
    eq(I.move_pane(ctx, "build", "below"), id, "below")
    eq(fake:geometry(id), "0 55 100 45", "below")
    eq(state_file()[1].place, "below", "entry below")
end)

test("a moved pane Rex can't minimize stays recorded as hidden, with a note", function()
    local ctx = fake:session()
    local id = open(ctx, "build", { place = "hidden", hideable = true })
    I.move_pane(ctx, "build", "right")
    fake.refuse = { ["session.set_layer_state"] = "refused" }
    local ok, moved, note = pcall(I.move_pane, ctx, "build", "hidden")
    fake.refuse = nil
    assert(ok, "doesn't raise: " .. tostring(moved))
    eq(moved, id, "the block")
    eq(note, "Rex couldn't minimize the build pane; it floats in view", "note")
    local layer = fake:layer_of(id)
    assert(layer, "in a float")
    eq(layer.state, "normal", "in view")
    local saved = state_file()[1]
    eq({ saved.place, saved.layer_id }, { "hidden", layer.id }, "recorded hidden")
end)

test("move hides a hidden pane that came into view after a failure", function()
    local ctx = fake:session()
    local id = open(ctx, "build", { place = "hidden", hideable = true })
    -- What reveal.lua does: the float in view, the state file untouched.
    fake:layer_of(id).state = "normal"
    eq({ I.move_pane(ctx, "build", "hidden") }, { id }, "the block, no note")
    eq(fake:layer_of(id).state, "minimized", "minimized again")
    eq(#fake:calls_of("session.float_block"), 0, "the same float")
    eq(state_file()[1].place, "hidden", "still hidden")
end)

test("move refuses panes not started hidden", function()
    local ctx = fake:session()
    open(ctx, "logs")
    for _, place in ipairs({ "hidden", "below" }) do
        fails(
            function() I.move_pane(ctx, "logs", place) end,
            "only panes started with -p hidden can be moved",
            place
        )
    end
    eq(#fake:calls_of("session.float_block"), 0, "not floated")
    eq(#fake:calls_of("session.move_block"), 0, "not moved")
end)

test("move to a full place goes to the other with a note", function()
    -- 50 columns: 45% of them is too narrow for a pane on the right.
    local ctx = fake:session({ cols = 50, rows = 60 })
    local id = open(ctx, "build", { place = "hidden", hideable = true })
    local moved, note = I.move_pane(ctx, "build", "right")
    eq(moved, id, "same pane")
    eq(note, "not enough room on the right; opened build below", "note")
    eq(fake:geometry(id), "0 55 100 45", "below")
    eq(state_file()[1].place, "below", "recorded place")
    -- Asked right again with still no room: it stays below, never moved
    -- beside itself.
    local before = #fake:calls_of("session.move_block")
    moved, note = I.move_pane(ctx, "build", "right")
    eq(moved, id, "same pane again")
    eq(note, "not enough room on the right; build stays below", "stays note")
    eq(#fake:calls_of("session.move_block"), before, "not moved")
    eq(fake:geometry(id), "0 55 100 45", "still below")
end)

test("close doesn't fail when only recording it fails", function()
    local ctx = fake:session()
    open(ctx, "a")
    local save = I.save_state
    I.save_state = function() error("can't save rex-beside's state: disk full", 0) end
    local ok, closed = pcall(I.close_side_panes, ctx, "a")
    I.save_state = save
    assert(ok, "doesn't raise: " .. tostring(closed))
    eq(closed, 1, "closed")
end)

test("move goes by where Rex shows the pane when recording a move failed", function()
    local ctx = fake:session()
    local id = open(ctx, "build", { place = "hidden", hideable = true })
    local save = I.save_state
    local function failing() error("can't save rex-beside's state: disk full", 0) end
    -- Into view, unrecorded: the file still says hidden.
    I.save_state = failing
    local _, note = I.move_pane(ctx, "build", "right")
    I.save_state = save
    assert(tostring(note):find("couldn't record", 1, true), "warned: " .. tostring(note))
    eq(state_file()[1].place, "hidden", "file lags")
    eq(I.move_pane(ctx, "build", "hidden"), id, "hidden again")
    assert(fake:layer_of(id), "floated, not taken for hidden already")
    eq(fake:layer_of(id).state, "minimized", "minimized")
    -- Hidden, unrecorded: the file still says right.
    I.move_pane(ctx, "build", "right")
    I.save_state = failing
    I.move_pane(ctx, "build", "hidden")
    I.save_state = save
    eq(state_file()[1].place, "right", "file lags again")
    eq(#I.hidden_items(ctx), 1, "Show Hidden Pane lists it")
    I.move_pane(ctx, "build", "right")
    eq(fake:layer_of(id), nil, "back in view, not taken for right already")
    eq(fake:geometry(id), "55 0 45 100", "on the right")
end)

test("close passes on a warning when recording fails", function()
    local ctx = fake:session()
    open(ctx, "a")
    local save = I.save_state
    I.save_state = function() error("can't save rex-beside's state: disk full", 0) end
    local closed, warning = I.close_side_panes(ctx, "a")
    I.save_state = save
    eq(closed, 1, "closed")
    assert(tostring(warning):find("disk full", 1, true), "warning: " .. tostring(warning))
end)

test("move of a pane that isn't there", function()
    local ctx = fake:session()
    fails(
        function() I.move_pane(ctx, "nope", "right") end,
        "no pane labelled nope that rex-beside opened in this tab",
        "unknown"
    )
    open(ctx, "build", { place = "hidden", hideable = true })
    fails(
        function() I.move_pane(ctx, "build", "left") end,
        "place must be right, below or hidden",
        "bad place"
    )
end)

---------------------------------------------------------------------------
-- The state file.

test("saving keeps entries another call wrote meanwhile", function()
    local ctx = fake:session()
    local mine = open(ctx, "a")
    -- Another beside call (another agent in the same session, and one in
    -- another session) saves between this call's read and its save.
    local theirs = fake:split(ctx.block_id, { label = "b" }).id
    local save = I.save_state
    I.save_state = function(...)
        local entries = state_file()
        entries[#entries + 1] = { session_id = ctx.session_id, block_id = theirs, place = "right" }
        entries[#entries + 1] = { session_id = "other-session", block_id = "x", at = os.time() }
        write_state(entries)
        return save(...)
    end
    local ok, err = pcall(open, ctx, "c")
    I.save_state = save
    assert(ok, err)
    local ids = {}
    for _, e in ipairs(state_file()) do
        ids[e.block_id] = true
    end
    assert(ids[mine], "this call's earlier pane kept")
    assert(ids[theirs], "the other call's pane kept")
    assert(ids.x, "the other session's entry kept")
    eq(#state_file(), 4, "four entries")
end)

test("saving drops gone panes and stale sessions, keeps reviews", function()
    local ctx = fake:session()
    local a = open(ctx, "a")
    local review = open(ctx, "review", { wrap = false, fields = { review = { root = "/r" } } })
    local week = 7 * 24 * 3600
    local entries = state_file()
    entries[#entries + 1] = { session_id = "gone", block_id = "old", at = os.time() - week - 10 }
    entries[#entries + 1] = { session_id = "gone", block_id = "new", at = os.time() - 10 }
    entries[#entries + 1] = { session_id = "gone", block_id = "undated" }
    write_state(entries)
    -- Both panes close outside rex-beside.
    rex.call("block.close", { session_id = ctx.session_id, block_id = a })
    rex.call("block.close", { session_id = ctx.session_id, block_id = review })
    open(ctx, "b")
    local ids = {}
    for _, e in ipairs(state_file()) do
        ids[e.block_id] = e
    end
    assert(not ids[a], "gone pane dropped")
    assert(ids[review], "review kept after its pane closed")
    assert(not ids.old, "a week-old unknown session dropped")
    assert(ids.new, "a recent unknown session kept")
    assert(ids.undated and ids.undated.at, "an undated entry gets at")
end)

test("a state file left unreadable is moved aside and started afresh", function()
    local ctx = fake:session()
    os.execute("mkdir -p '" .. fake.tmp .. "/state'")
    local f = assert(io.open(I.state_path(), "w"))
    f:write("{not json")
    f:close()
    local entries, why = I.read_state()
    eq({ entries, why ~= nil }, { {}, true }, "read as none, with why")
    eq(I.state_error(), why, "doctor sees why")
    local id = open(ctx, "a")
    eq(#state_file(), 1, "one entry")
    eq(state_file()[1].block_id, id, "the new pane")
    local pipe = assert(io.popen("cat '" .. I.state_path() .. "'.bad.* 2>/dev/null"))
    eq(pipe:read("*a"), "{not json", "the bad file is kept aside")
    pipe:close()
    local warned = false
    for _, log in ipairs(fake.logs) do
        if log[1] == "warn" and log[2]:find("moved it to", 1, true) then warned = true end
    end
    assert(warned, "a warning says where it went")
end)

test("a lock whose owner never changes is broken once", function()
    local ctx = fake:session()
    local lock = I.state_path() .. ".lock"
    os.execute("mkdir -p '" .. lock .. "'")
    local f = assert(io.open(lock .. "/owner", "w"))
    f:write("dead")
    f:close()
    local stale = I.lock_stale
    I.lock_stale = 1
    local ok, err = pcall(open, ctx, "a")
    I.lock_stale = stale
    assert(ok, err)
    eq(#state_file(), 1, "saved")
    eq(io.open(lock .. "/owner", "r"), nil, "the lock is gone after")
end)

test("a call never removes a lock it no longer owns", function()
    fake:session()
    local lock = I.state_path() .. ".lock"
    I.with_lock(function()
        -- Another call broke this lock and took it.
        local f = assert(io.open(lock .. "/owner", "w"))
        f:write("other")
        f:close()
    end)
    local f = io.open(lock .. "/owner", "r")
    assert(f, "the other call's lock stays")
    eq(f:read("*a"), "other", "its token")
    f:close()
end)

test("a slow call whose lock was taken stops and leaves the new holder's lock", function()
    fake:session()
    local lock = I.state_path() .. ".lock"
    local ok, err = pcall(I.with_lock, function()
        -- A waiter took this call for a dead one and holds the lock now.
        local f = assert(io.open(lock .. "/owner", "w"))
        f:write("other")
        f:close()
        I.lock_beat()
    end)
    assert(
        not ok and tostring(err):find("took its lock", 1, true),
        "the beat raises: " .. tostring(err)
    )
    local f = io.open(lock .. "/owner", "r")
    assert(f, "the other call's lock stays")
    eq(f:read("*a"), "other", "its token, not rewritten")
    f:close()
    os.remove(lock .. "/owner")
    os.remove(lock)
end)

test("a save that lost its lock after settle tries again without settling twice", function()
    local ctx = fake:session()
    open(ctx, "a")
    local st = I.tab_state(ctx)
    local lock = I.state_path() .. ".lock"
    local settled = 0
    local stale = I.lock_stale
    I.lock_stale = 1
    local ok, err = pcall(I.save_state, ctx, st, {}, function()
        settled = settled + 1
        -- A waiter took this call for a dead one, and then died itself.
        local f = assert(io.open(lock .. "/owner", "w"))
        f:write("other")
        f:close()
        return {}
    end)
    I.lock_stale = stale
    assert(ok, "saved on the second try: " .. tostring(err))
    eq(settled, 1, "settle ran once")
    eq(#state_file(), 1, "recorded")
    eq(io.open(lock, "r"), nil, "no lock left")
end)

test("a call's beat never touches the lock another coroutine holds", function()
    fake:session()
    local lock = I.state_path() .. ".lock"
    local co = coroutine.create(function()
        I.with_lock(function() coroutine.yield() end)
    end)
    assert(coroutine.resume(co))
    local f = assert(io.open(lock .. "/owner", "r"))
    local before = f:read("*a")
    f:close()
    I.lock_beat()
    f = assert(io.open(lock .. "/owner", "r"))
    eq(f:read("*a"), before, "owner file unchanged")
    f:close()
    assert(coroutine.resume(co))
    eq(io.open(lock, "r"), nil, "released")
end)

test("a JSON object or an entry with a bad time doesn't stop saving", function()
    local ctx = fake:session()
    os.execute("mkdir -p '" .. fake.tmp .. "/state'")
    local f = assert(io.open(I.state_path(), "w"))
    f:write('{"session_id":"s","block_id":"b"}')
    f:close()
    local _, why = I.read_state()
    assert(why and why:find("JSON array"), "an object isn't read as no entries: " .. tostring(why))
    open(ctx, "a")
    eq(#state_file(), 1, "saved afresh")
    write_state({ { session_id = "other", block_id = "x", at = "yesterday" } })
    open(ctx, "b")
    local at
    for _, e in ipairs(state_file()) do
        if e.block_id == "x" then at = e.at end
    end
    eq(type(at), "number", "the bad time is replaced")
end)

test("a .lock.break left by a call that died is removed", function()
    local ctx = fake:session()
    local lock = I.state_path() .. ".lock"
    os.execute("mkdir -p '" .. lock .. ".break' '" .. lock .. "'")
    local f = assert(io.open(lock .. "/owner", "w"))
    f:write("dead")
    f:close()
    local stale = I.lock_stale
    I.lock_stale = 1
    local ok, err = pcall(open, ctx, "a")
    I.lock_stale = stale
    assert(ok, err)
    eq(#state_file(), 1, "saved")
    eq(io.open(lock .. ".break", "r"), nil, "the leftover break lock is gone")
end)

test("a call holding the lock says it is still working", function()
    fake:session()
    local lock = I.state_path() .. ".lock"
    local owners = {}
    local function owner()
        local f = assert(io.open(lock .. "/owner", "r"))
        local t = f:read("*a")
        f:close()
        return t
    end
    I.with_lock(function()
        owners[1] = owner()
        I.lock_beat()
        owners[2] = owner()
    end)
    assert(owners[1] ~= owners[2], "the owner file changes: " .. owners[1])
    eq(owners[2]:sub(1, #owners[1]), owners[1], "and keeps the token")
    eq(io.open(lock, "r"), nil, "the lock is still removed after beats")
end)

test("_internal overrides of call, exec_ok and list_blocks reach every module", function()
    local ctx = fake:session()
    local call, exec_ok, list_blocks = I.call, I.exec_ok, I.list_blocks
    local seen = {}
    I.call = function(...)
        seen.call = true
        return call(...)
    end
    I.exec_ok = function(...)
        seen.exec_ok = true
        return exec_ok(...)
    end
    I.list_blocks = function(...)
        seen.list_blocks = true
        return list_blocks(...)
    end
    local ok, err = pcall(function()
        open(ctx, "a") -- panes and layout: call; state: list_blocks
        I.find_executable("sh") -- viewer: exec_ok
    end)
    I.call, I.exec_ok, I.list_blocks = call, exec_ok, list_blocks
    assert(ok, err)
    eq(seen, { call = true, exec_ok = true, list_blocks = true }, "overrides seen")
end)

test("a failure after the split never leaves an unrecorded pane", function()
    local ctx = fake:session()
    local close_blocks = I.close_blocks
    I.close_blocks = function() error("listing failed", 0) end
    fails(function() open(ctx, "a") end, "listing failed", "open")
    I.close_blocks = close_blocks
    eq(#rex.call("session.list_blocks", ctx).blocks, 1, "the new pane was closed again")
    eq(state_file(), {}, "nothing recorded")
end)

test("evening out failing doesn't fail an action that took place", function()
    local ctx = fake:session()
    local balance_now = I.balance_now
    I.balance_now = function() error("no view", 0) end
    local ok, id = pcall(open, ctx, "a")
    I.balance_now = balance_now
    assert(ok, id)
    eq(state_file()[1].block_id, id, "recorded")
    local warned = false
    for _, log in ipairs(fake.logs) do
        if log[1] == "warn" and log[2]:find("no view", 1, true) then warned = true end
    end
    assert(warned, "logged")
end)

test("a cowork shell that can't be recorded fails with why, even when it won't close", function()
    local ctx = fake:session()
    local save = I.save_state
    I.save_state = function(_, _, changed)
        fake:block(changed[1].block_id).refuse_close = true
        error("disk full", 0)
    end
    local ok, err = pcall(I.open_cowork, ctx, {})
    I.save_state = save
    eq({ ok, err }, { false, "disk full" }, "the save's error")
end)

test("a resize Rex refuses while evening out is logged, and the rest still run", function()
    local ctx = fake:session()
    open(ctx, "a")
    open(ctx, "b")
    fake.refuse = { ["session.resize_pane"] = "refused" }
    local before = #fake.calls
    local ok, err = pcall(open, ctx, "c")
    fake.refuse = nil
    assert(ok, err)
    local resizes = 0
    for i = before + 1, #fake.calls do
        if fake.calls[i].method == "session.resize_pane" then resizes = resizes + 1 end
    end
    assert(resizes >= 2, "every step tried, not only the first: " .. resizes)
    local warned = false
    for _, log in ipairs(fake.logs) do
        if log[1] == "warn" and log[2]:find("refused", 1, true) then warned = true end
    end
    assert(warned, "logged")
end)

test("doctor_report compares the command with the module and counts failures", function()
    local function report(script_version, script_protocol)
        return I.doctor_report({}, {
            search_path = fake.tmp .. "/empty",
            script_version = script_version,
            script_protocol = script_protocol,
        })
    end
    local v, p = M.version, tostring(M.protocol)
    local lines, failed = report(v, p)
    eq(lines[1], "ok    module " .. v .. " loaded in Rex", "same version")
    eq(
        lines[#lines],
        "WARN  atuin not found; install it for captured threads, or use beside handoff --brief FILE AGENT",
        "no atuin"
    )
    local fails = 0
    for _, line in ipairs(lines) do
        if line:sub(1, 5) == "FAIL " then fails = fails + 1 end
    end
    eq(failed, fails, "the count of FAIL lines")
    eq(
        report("9.9.9", p)[1],
        "WARN  module " .. v .. " loaded in Rex, but this command is 9.9.9; fix: rex config reload",
        "another version"
    )
    local other, other_failed = report("9.9.9", "99")
    eq(
        other[1],
        "FAIL  module "
            .. v
            .. " loaded in Rex, but this command is 9.9.9; fix: rex config reload, or update the module",
        "another protocol"
    )
    eq(other_failed, failed + 1, "counted")
end)

test("status lines keep seven fields when a detail has tabs, newlines or escapes", function()
    local ctx = fake:session()
    local id = open(ctx, "a")
    fake:block(id).records =
        { { app = "beside", state = "working", msg = "a\tb\nc\27]52;c;eA==\7" } }
    local line = I.status(ctx)
    eq(select(2, line:gsub("\t", "")), 6, "six tabs: " .. line)
    assert(not line:find("[\n\27\7]"), "no newline or control: " .. line)
    eq(line:match("([^\t]+)\t[^\t]+\t\t$"), id, "the block ID fourth")
    eq(line:match("([^\t]+)\t\t$"), "right", "the place fifth")
    eq(line:sub(-2), "\t\t", "not started hidden, no ports: the last fields empty")
end)

test("a pane Rex can't close stays recorded", function()
    local ctx = fake:session()
    local a = open(ctx, "a")
    fake:block(a).records = { { app = "beside", state = "done" } }
    fake:block(a).refuse_close = true
    fails(function() I.close_side_panes(ctx) end, "couldn't close a; still open", "finished")
    fails(function() I.close_side_panes(ctx, "a") end, "couldn't close a; still open", "by label")
    eq(state_file()[1].block_id, a, "still recorded")
    -- One Rex closes and one it doesn't: closed, with a note.
    open(ctx, "viewer", { wrap = false })
    local closed, note = I.close_side_panes(ctx)
    eq({ closed, note }, { 1, "Rex couldn't close a; still open" }, "some closed")
    fails(function() open(ctx, "a") end, "couldn't close the a pane", "replacing it")
    eq(#rex.call("session.list_blocks", ctx).blocks, 2, "the new pane was closed again")
    eq(#state_file(), 1, "only the old one recorded")
    eq(state_file()[1].block_id, a, "the old one")
    fake:block(a).refuse_close = nil
    eq(I.close_side_panes(ctx, "a"), 1, "closes once Rex can")
    eq(state_file(), {}, "and is dropped")
end)

-- Runs fn while the next new pane is opened with another pane labelled
-- label appearing at the same time, as a second beside call running at
-- once would make it. Returns that other pane's block ID.
local function racing(ctx, label, fn, working)
    local call, other = rex.call, nil
    rawset(rex, "call", function(method, params)
        if method == "session.new_split" and not other then
            rawset(rex, "call", call)
            local b = fake:split(ctx.block_id, { label = label })
            if working then b.records = { { app = "beside", state = "working" } } end
            other = b.id
            os.execute("mkdir -p '" .. fake.tmp .. "/state'")
            local entries = state_file()
            entries[#entries + 1] = {
                session_id = ctx.session_id,
                block_id = other,
                place = "right",
                window_id = fake:block(ctx.block_id).window.id,
            }
            write_state(entries)
        end
        return call(method, params)
    end)
    local ok, err = pcall(fn)
    rawset(rex, "call", call)
    if not ok then error(err, 0) end
    return other
end

test("two runs of one label at once leave one pane", function()
    local ctx = fake:session()
    local id
    local other = racing(ctx, "build", function() id = open(ctx, "build") end)
    assert(fake:block(other) == nil, "the other pane was replaced")
    eq(fake:labelled(ctx, "build").id, id, "the new build pane is the one left")
    eq(#state_file(), 1, "one entry")
    eq(state_file()[1].block_id, id, "the new one")
end)

test("a racing run leaves the other pane while its command runs", function()
    local ctx = fake:session()
    local other
    fails(function()
        other = racing(ctx, "build", function() open(ctx, "build") end, true)
    end, "still running", "refused")
    local blocks = rex.call("session.list_blocks", ctx).blocks
    eq(#blocks, 2, "the caller and the other pane")
    eq(#state_file(), 1, "only the other pane recorded")
end)

---------------------------------------------------------------------------
-- The cowork shell.

-- A cowork shell at an empty prompt, with bracketed paste on.
local function cowork(ctx)
    local id = I.open_cowork(ctx, {})
    local b = fake:block(id)
    b.lines = { "Last login: today", "~ $ " }
    b.cursor = { 2, 5 }
    b.input = { canonical = false }
    b.modes = { modes = { { name = "bracketed_paste", number = 2004, set = true } } }
    return id, b
end

test("the cowork shell opens on the right once per tab", function()
    local ctx = fake:session()
    local id, new = I.open_cowork(ctx, {})
    assert(new, "new")
    eq(fake:geometry(id), "55 0 45 100", "right")
    eq(fake:block(id).label, "cowork", "label")
    local again, new2 = I.open_cowork(ctx, { focus = true })
    eq({ again, new2 }, { id, false }, "found again")
    eq(fake.sessions[ctx.session_id].focused, id, "focused")
    eq(state_file()[1].place, "right", "place")
    -- It isn't a stack: the next pane goes by the caller's shape, which
    -- is now 165 x 60 cells (1320 x 960 px), so below.
    local a = open(ctx, "a")
    eq(state_file()[2].place, "below", "a goes below")
    eq(fake:geometry(a), "0 55 55 45", "a below the caller")
    eq(fake:geometry(id), "55 0 45 100", "the shell keeps its size")
end)

test("remembering the prompt keeps what a cowork next saved meanwhile", function()
    local ctx = fake:session()
    I.open_cowork(ctx, {})
    local entry, st = I.cowork_entry(ctx)
    -- A cowork next saves its progress after the suggest read the entry.
    local saved = state_file()
    saved[1].seen, saved[1].pending = 7, { "make" }
    write_state(saved)
    I.remember_prompt(ctx, st, entry, "$ ")
    local e = state_file()[1]
    eq({ e.prompt, e.seen, e.pending }, { "$ ", 7, { "make" } }, "prompt set, progress kept")
end)

test("the right stack starts after the cowork shell", function()
    local ctx = fake:session()
    local id = I.open_cowork(ctx, {})
    local a = open(ctx, "a", { place = "right" })
    eq(state_file()[2].place, "right", "a on the right")
    eq(fake:geometry(ctx.block_id), "0 0 55 100", "the caller keeps its size")
    local sx = tonumber(fake:geometry(id):match("^%S+"))
    local ax = tonumber(fake:geometry(a):match("^%S+"))
    assert(
        sx == 55 and ax > sx,
        "caller | cowork | a: " .. fake:geometry(id) .. " / " .. fake:geometry(a)
    )
    -- The next one joins the stack after a, not the shell.
    local b = open(ctx, "b", { place = "right" })
    eq(fake:geometry(b):match("^%S+"), fake:geometry(a):match("^%S+"), "b stacks under a")
end)

test("a cowork shell opened after the stack goes between them", function()
    local ctx = fake:session()
    local a = open(ctx, "a", { place = "right" })
    local id = I.open_cowork(ctx, {})
    local sx = tonumber(fake:geometry(id):match("^%S+"))
    local ax = tonumber(fake:geometry(a):match("^%S+"))
    assert(ax > sx, "caller | cowork | a: " .. fake:geometry(id) .. " / " .. fake:geometry(a))
end)

test("suggest types into an empty line", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    eq(I.cowork_suggest(ctx, "git status"), { typed = true }, "typed")
    eq(b.writes, { "\27[200~git status\27[201~" }, "bracketed paste")
    eq(b.lines[2], "~ $ git status", "line")
    b.lines[2], b.cursor = "~ $ ", { 2, 5 }
    b.modes = { modes = {} }
    eq(I.cowork_suggest(ctx, "ls"), { typed = true }, "typed plain")
    eq(b.writes[2], "ls", "plain")
end)

test("suggest refuses a line that isn't empty", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    b.lines[2], b.cursor = "~ $ rm -rf build", { 2, 17 }
    eq(I.cowork_suggest(ctx, "ls").typed, false, "typed text")
    -- The user moved back to the start of what they typed.
    b.cursor = { 2, 5 }
    eq(I.cowork_suggest(ctx, "ls").reason, "the line isn't empty; suggest in chat", "under cursor")
    b.lines[2], b.cursor = "~ $ cat <<EOF", { 2, 14 }
    eq(I.cowork_suggest(ctx, "ls").typed, false, "heredoc")
    eq(b.writes, {}, "nothing written")
end)

test("suggest refuses a half-typed redirect", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    for _, typed in ipairs({ "echo hi >> ", "make 2> ", "make &> " }) do
        b.lines[2], b.cursor = "~ $ " .. typed, { 2, 5 + #typed }
        eq(I.cowork_suggest(ctx, "ls").typed, false, typed)
    end
    eq(b.writes, {}, "nothing written")
end)

test("suggest knows the prompt it saw and refuses text after it", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    I.cowork_next(ctx)
    eq(state_file()[1].prompt, "~ $ ", "prompt noted at the first look")
    -- "$ " ends the line, but it was typed after the prompt.
    b.lines[2], b.cursor = "~ $ echo $ ", { 2, 12 }
    eq(I.cowork_suggest(ctx, "ls").typed, false, "text after the prompt")
    b.lines[2], b.cursor = "~ $ ", { 2, 5 }
    eq(I.cowork_suggest(ctx, "ls").typed, true, "the prompt alone")
    -- After cd the prompt changes; the new one is learnt.
    b.lines[2], b.cursor = "~/p $ ", { 2, 7 }
    eq(I.cowork_suggest(ctx, "ls").typed, true, "a new prompt")
    eq(state_file()[1].prompt, "~/p $ ", "new prompt kept")
end)

test("suggest refuses when the shell isn't at its prompt", function()
    local ctx = fake:session()
    eq(I.cowork_suggest(ctx, "ls").reason, "no cowork shell in this tab", "no shell")
    local _, b = cowork(ctx)
    eq(I.cowork_suggest(ctx, "a\nb").typed, false, "newline")
    eq(I.cowork_suggest(ctx, "").typed, false, "empty")
    b.process = {
        child = { pid = 1, name = "zsh" },
        foreground = { pid = 2, name = "ssh", argv0 = "ssh" },
    }
    eq(I.cowork_suggest(ctx, "ls").typed, false, "ssh running")
    b.process = { child = { pid = 1, name = "zsh" }, foreground = { pid = 1, name = "zsh" } }
    b.input = { canonical = true }
    eq(
        I.cowork_suggest(ctx, "ls").reason,
        "the shell is reading a line (read or similar); suggest in chat",
        "canonical"
    )
    -- macOS: login between the terminal and the shell.
    b.input = { canonical = false }
    b.process = {
        child = { pid = 1, name = "login" },
        foreground = { pid = 2, name = "zsh" },
        ancestors = { { pid = 1 } },
    }
    eq(I.cowork_suggest(ctx, "ls"), { typed = true }, "under login")
end)

test("suggest warns when the line doesn't show the text", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    b.echo = false
    local r = I.cowork_suggest(ctx, "ls")
    eq(r.typed, true, "typed")
    assert(r.warning and r.warning:find("doesn't show"), "warning")
end)

test("next reports what is new once the prompt is back", function()
    local ctx = fake:session()
    eq(I.cowork_next(ctx), { ready = "missing" }, "no shell")
    local _, b = cowork(ctx)
    eq(I.cowork_next(ctx), { ready = "no" }, "first look only notes the banner")
    eq(I.cowork_next(ctx), { ready = "no" }, "nothing new")
    b.lines = { "Last login: today", "~ $ ls", "a  b", "~ $ " }
    eq(
        I.cowork_next(ctx),
        { header = "finished (exit unknown)", output = "~ $ ls\na  b", ready = "yes" },
        "reported"
    )
    eq(I.cowork_next(ctx), { ready = "no" }, "reported once")
    b.lines[4] = "~ $ sleep 1^C"
    b.lines[5] = "~ $ "
    local r = I.cowork_next(ctx)
    assert(r.header:find("cancelled"), "cancelled: " .. tostring(r.header))
end)

test("next keeps its place when the scrollback drops old lines", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    local long = ("x"):rep(300)
    b.lines = { "Last login: today", "old", long, "~ $ ls", "a  b", "~ $ " }
    I.cowork_next(ctx)
    -- The scrollback is full: the oldest lines go as new ones come.
    b.lines = { long, "~ $ ls", "a  b", "~ $ pwd", "/home", "~ $ " }
    eq(
        I.cowork_next(ctx),
        { header = "finished (exit unknown)", output = "~ $ pwd\n/home", ready = "yes" },
        "only the new lines"
    )
    eq(I.cowork_next(ctx), { ready = "no" }, "nothing re-reported")
    b.lines = { long, "~ $ ls", "a  b", "~ $ pwd", "/home", "~ $ echo hi", "hi", "~ $ " }
    eq(I.cowork_next(ctx).output, "~ $ echo hi\nhi", "again")
    -- clear: a shorter screen without what was reported is all new.
    b.lines = { "~ $ date", "today", "~ $ " }
    eq(I.cowork_next(ctx).output, "~ $ date\ntoday", "after clear")
end)

test("next reports a command run again after clear", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    b.lines = { "~ $ " }
    I.cowork_next(ctx)
    b.lines = { "~ $ ls", "a  b", "~ $ " }
    eq(I.cowork_next(ctx).output, "~ $ ls\na  b", "first run")
    b.lines = { "~ $ " }
    eq(I.cowork_next(ctx), { ready = "no" }, "cleared")
    b.lines = { "~ $ ls", "a  b", "~ $ " }
    eq(I.cowork_next(ctx).output, "~ $ ls\na  b", "the same command again")
    eq(I.cowork_next(ctx), { ready = "no" }, "once")
end)

test("agents sees a checkout in a repository without commits", function()
    local dir = fake.tmp .. "/unborn"
    os.execute("git init -q " .. dir)
    local info = I.git_info(dir)
    assert(info, "a checkout")
    eq(info.top:match("[^/]+$"), "unborn", "top")
    assert(info.branch and info.branch ~= "", "branch: " .. tostring(info.branch))
    eq(I.git_info(fake.tmp), nil, "not a checkout")
end)

-- Two agent panes beside ctx's: claude in folder a, blocked with a
-- message; codex in folder b, which reported nothing.
local function two_agents(ctx)
    os.execute("mkdir -p " .. fake.tmp .. "/a " .. fake.tmp .. "/b")
    local a = fake:split(ctx.block_id, { label = "a" })
    a.process.foreground = { pid = 901, name = "claude", argv0 = "claude", cwd = fake.tmp .. "/a" }
    local b = fake:split(ctx.block_id, { label = "b" })
    b.process.foreground = { pid = 902, name = "codex", argv0 = "codex", cwd = fake.tmp .. "/b" }
    return a, b
end

test("agents shows why an agent is blocked and since when", function()
    local ctx = fake:session()
    local a, b = two_agents(ctx)
    a.records = {
        {
            state = "blocked",
            kind = "permission",
            msg = "waiting for approval\tto run git checkout",
            updated_at = "2026-12-01T14:31:20.805825+01:00",
        },
        {
            id = "task",
            state = "working",
            msg = "not this one",
            updated_at = "2026-12-01T13:00:00Z",
        },
    }
    local lines = {}
    for line in (I.agents(ctx, fake.tmp) .. "\n"):gmatch("([^\n]*)\n") do
        local cols = {}
        for col in (line .. "\t"):gmatch("([^\t]*)\t") do
            cols[#cols + 1] = col
        end
        lines[#lines + 1] = cols
    end
    eq(#lines, 2, "two agents")
    eq(#lines[1], 8, "eight columns")
    eq({ lines[1][1], lines[1][2] }, { "claude", "blocked" }, "first columns stay")
    assert(lines[1][7]:match("^%d+[smhd]$"), "since: " .. lines[1][7])
    eq(lines[1][8], "waiting for approval to run git checkout", "detail on one line")
    eq(
        { lines[2][1], lines[2][2], lines[2][7], lines[2][8] },
        { "codex", "running", "", "" },
        "none reported"
    )
    eq(b.records, {}, "untouched")
end)

test("agents finds an agent under a foreground program, in its own folder", function()
    local ctx = fake:session()
    os.execute("mkdir -p " .. fake.tmp .. "/a " .. fake.tmp .. "/a/sub")
    local a = fake:split(ctx.block_id, { label = "a" })
    a.process.foreground = { pid = 903, name = "git", argv0 = "git", cwd = fake.tmp .. "/a/sub" }
    a.process.ancestors = {
        { pid = 901, name = "claude", argv0 = "claude", cwd = fake.tmp .. "/a" },
        { pid = 900, name = "fish", argv0 = "-fish", cwd = fake.tmp },
    }
    local rows = I.agent_list(ctx, fake.tmp)
    eq(#rows, 1, "one agent")
    eq(rows[1].program, "claude", "the agent, not git")
    eq(rows[1].folder, I.home_short(fake.tmp .. "/a"), "the agent's folder")
end)

test("agents in one folder keep their order by block ID", function()
    local ctx = fake:session()
    local a, b = two_agents(ctx)
    b.process.foreground.cwd = a.process.foreground.cwd
    -- Rex lists b first.
    local order = fake.sessions[ctx.session_id].order
    order[2], order[3] = order[3], order[2]
    local want = { a.id, b.id }
    table.sort(want)
    for _ = 1, 20 do
        local ids = {}
        for i, row in ipairs(I.agent_list(ctx, fake.tmp)) do
            ids[i] = row.block_id
        end
        eq(ids, want, "by block ID")
    end
end)

-- n lines of filler, about 100 bytes each, then more.
local function long_screen(n, more)
    local lines, filler = {}, ("x"):rep(95)
    for i = 1, n do
        lines[i] = ("%04d "):format(i % 10000) .. filler
    end
    for _, line in ipairs(more) do
        lines[#lines + 1] = line
    end
    return lines
end

test("next keeps its place in a scrollback longer than one read", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    b.lines = long_screen(12000, { "~ $ ls", "a  b", "~ $ " })
    I.cowork_next(ctx)
    -- The scrollback is full: the oldest lines go as new ones come.
    b.lines = long_screen(11000, { "~ $ ls", "a  b", "~ $ pwd", "/home", "~ $ " })
    for i = 1, 11000 do
        b.lines[i] = ("%04d "):format((i + 1000) % 10000) .. ("x"):rep(95)
    end
    eq(
        I.cowork_next(ctx),
        { header = "finished (exit unknown)", output = "~ $ pwd\n/home", ready = "yes" },
        "only the new lines"
    )
    eq(I.cowork_next(ctx), { ready = "no" }, "nothing re-reported")
    -- clear: a shorter screen without what was reported is all new.
    b.lines = { "~ $ date", "today", "~ $ " }
    eq(I.cowork_next(ctx).output, "~ $ date\ntoday", "after clear")
end)

test("agents --peek reads the end of a scrollback longer than one read", function()
    local ctx = fake:session()
    local _, b = two_agents(ctx)
    local tail = {}
    for i = 1, 20 do
        tail[i] = "end " .. i
    end
    b.lines = long_screen(12000, tail)
    b.lines[#b.lines + 1] = ""
    eq(I.agents_peek(ctx, fake.tmp, nil, b.id), table.concat(tail, "\n"), "the last 20 lines")
end)

test("next and agents --peek read the end of a long scrollback, not all of one read", function()
    local ctx = fake:session()
    local _, shell = cowork(ctx)
    shell.lines = long_screen(12000, { "~ $ ls", "a  b", "~ $ " })
    fake.bytes_read = 0
    I.cowork_next(ctx)
    assert(fake.bytes_read < 100000, "first look read " .. fake.bytes_read)
    shell.lines[#shell.lines] = "~ $ pwd"
    shell.lines[#shell.lines + 1] = "/home"
    shell.lines[#shell.lines + 1] = "~ $ "
    fake.bytes_read = 0
    eq(I.cowork_next(ctx).output, "~ $ pwd\n/home", "reported")
    assert(fake.bytes_read < 100000, "a look read " .. fake.bytes_read)
    local _, b = two_agents(ctx)
    b.lines = long_screen(12000, { "end" })
    fake.bytes_read = 0
    I.agents_peek(ctx, fake.tmp, nil, b.id)
    assert(fake.bytes_read < 100000, "peek read " .. fake.bytes_read)
end)

test("agents --peek prints the end of an agent's screen, read-only", function()
    local ctx = fake:session()
    local _, b = two_agents(ctx)
    for i = 1, 30 do
        b.lines[i] = "line " .. i
    end
    b.lines[31], b.lines[32] = "", ""
    local tail = {}
    for i = 11, 30 do
        tail[#tail + 1] = "line " .. i
    end
    local want = table.concat(tail, "\n")
    eq(I.agents_peek(ctx, fake.tmp, nil, "2"), want, "by row")
    eq(I.agents_peek(ctx, fake.tmp, nil, b.id), want, "by block ID")
    for _, target in ipairs({ "3", "0", "nope", ctx.block_id }) do
        local text, err = I.agents_peek(ctx, fake.tmp, nil, target)
        eq(text, nil, target .. " shows nothing")
        assert(err and err:find("no agent", 1, true), target .. ": " .. tostring(err))
    end
    eq(b.writes, {}, "nothing typed")
    eq(fake:calls_of("session.focus_block"), {}, "focus stays")
end)

test("project files under a hidden folder, from / or a trailing slash", function()
    local dir = fake.tmp .. "/.config/nvim"
    os.execute(
        ("mkdir -p %s/lua/.cache %s/.git-ish && touch %s/init.lua %s/lua/a.lua %s/lua/.cache/x %s/.hidden %s/.git-ish/y"):format(
            dir,
            dir,
            dir,
            dir,
            dir,
            dir,
            dir
        )
    )
    local root, files = I.project_files(dir)
    eq(root, dir, "root")
    eq(files, { "init.lua", "lua/a.lua" }, "files")
    eq(select(2, I.project_files(dir .. "/")), { "init.lua", "lua/a.lua" }, "trailing slash")
    eq(select(2, I.project_files(dir, "*.lua")), { "init.lua", "lua/a.lua" }, "glob")
    eq(I.relative("/", "/etc/hosts"), "etc/hosts", "from /")
    eq(I.relative("/a/", "/a/b"), "b", "trailing slash")
    eq(I.relative("/a", "/a/b"), "b", "plain")
end)

test("a Claude Code pane's conversation from its session file", function()
    local function run(cmd)
        local pipe = assert(io.popen(cmd))
        local line = pipe:read("*l")
        pipe:close()
        return line
    end
    -- This test's own process, which really runs.
    local pid = assert(tonumber(run("echo $PPID")))
    local lstart = run("TZ=UTC LC_ALL=C /bin/ps -o lstart= -p " .. pid)
    local home = fake.tmp .. "/home"
    os.execute("mkdir -p " .. home .. "/.claude/sessions")
    local function session_file(start)
        local f = assert(io.open(("%s/.claude/sessions/%d.json"):format(home, pid), "w"))
        f:write(json.encode({ pid = pid, sessionId = "s-mine", procStart = start }))
        f:close()
    end
    local process = { home = home, foreground = { pid = pid } }
    session_file(lstart)
    local info = I.pane_info(process, "claude-code")
    eq(info.session_id, "s-mine", "session")
    assert(info.started and math.abs(info.started - os.time()) < 3600, "started")
    eq(I.pane_info(process, "codex").session_id, nil, "only Claude Code's")
    session_file("Thu Jan  1 00:00:00 1970")
    eq(I.pane_info(process, "claude-code").session_id, nil, "another process with that pid")
    session_file(lstart)
    local under = { home = home, foreground = { pid = 1 } }
    eq(I.pane_info(under, "claude-code", { pid = pid }).session_id, "s-mine", "the agent's process")
    -- Claude Code keeps its files elsewhere with CLAUDE_CONFIG_DIR.
    local moved = fake.tmp .. "/claude files"
    os.execute(("mv '%s/.claude' '%s'"):format(home, moved))
    eq(I.pane_info(process, "claude-code").session_id, nil, "not in the home folder")
    eq(I.pane_info(process, "claude-code", nil, moved).session_id, "s-mine", "the caller's folder")
    os.execute(("mv '%s' '%s/.claude'"):format(moved, home))
    eq(I.pane_info(process, "claude-code", nil, moved).session_id, "s-mine", "else the home folder")
end)

test("resume opens a conversation again whose pane a restart left at a shell", function()
    local atuin = assert(io.open(fake.tmp .. "/atuin", "w"))
    atuin:write([[#!/bin/sh
echo '{"atuin_id":"cdx1","harness":"codex","cwd":"/tmp","title":"work"}'
]])
    atuin:close()
    os.execute("chmod +x '" .. fake.tmp .. "/atuin'")
    local ctx = fake:session()
    local function resume()
        return I.resume_thread(ctx, {
            thread = "cdx1",
            search_path = fake.tmp .. ":/usr/bin:/bin",
        })
    end
    local first = resume()
    eq(resume().note, "already open", "while it runs")
    fake:restart()
    local process = fake:block(first.block_id).process
    local shell = process.foreground
    process.foreground = { pid = "p", name = "codex", argv0 = "codex" }
    eq(resume().block_id, first.block_id, "an agent Rex resumed")
    process.foreground = shell
    local again = resume()
    assert(again.block_id ~= first.block_id, "a new pane, not the shell")
    assert(fake:block(first.block_id), "the shell stays")
    local third = resume()
    eq({ third.block_id, third.note }, { again.block_id, "already open" }, "the new one")
end)

test("next names a full-screen program once", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    I.cowork_next(ctx)
    b.process.foreground = { pid = 99, name = "less", argv0 = "less" }
    b.modes = { modes = {}, screen = "alternate" }
    eq(
        I.cowork_next(ctx).header,
        "full-screen program: less (not followed until it exits)",
        "named"
    )
    eq(I.cowork_next(ctx), { ready = "no" }, "once")
end)

test("next waits while a progress bar redraws in place", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    I.cowork_next(ctx)
    local now, time = 1000000, os.time
    rawset(os, "time", function(t) return t and time(t) or now end)
    local ok, err = pcall(function()
        b.process.foreground = { pid = 99, name = "curl", argv0 = "curl" }
        b.lines = { "Last login: today", "~ $ curl -O x", " 10%" }
        eq(I.cowork_next(ctx), { ready = "no" }, "output just came")
        now = now + 2
        -- \r redraws the bar: the same length, other text.
        b.lines[3] = " 50%"
        eq(I.cowork_next(ctx), { ready = "no" }, "the bar moved")
        now = now + 2
        eq(I.cowork_next(ctx), { ready = "no" }, "2s since it moved")
        now = now + 2
        eq(I.cowork_next(ctx).output, "~ $ curl -O x\n 50%", "quiet for 3s")
    end)
    rawset(os, "time", time)
    assert(ok, err)
end)

test("file_times stats files in batches", function()
    local dir = fake.tmp .. "/many"
    os.execute("mkdir -p '" .. dir .. "' && cd '" .. dir .. "' && touch f1 f2 f3 f4 f5 f6 f7")
    local files = { "f1", "f2", "f3", "f4", "f5", "f6", "f7" }
    local sizes, exec, batch = {}, rex.exec, I.stat_batch
    rawset(rex, "exec", function(argv, opts)
        sizes[#sizes + 1] = #argv - 4
        return exec(argv, opts)
    end)
    I.stat_batch.files = 3
    local ok, times = pcall(I.file_times, dir, files)
    rawset(rex, "exec", exec)
    batch.files = 1000
    assert(ok, times)
    for _, f in ipairs(files) do
        assert(times[f], "no time for " .. f)
    end
    for _, n in ipairs(sizes) do
        assert(n <= 3, "a stat call got " .. n .. " files")
    end
end)

test("hidden_items lists the tab's hidden panes", function()
    local ctx = fake:session()
    local a = open(ctx, "build", { place = "hidden", hideable = true })
    local b = open(ctx, "tests", { place = "hidden", hideable = true })
    open(ctx, "logs", { place = "right" })
    local items = I.hidden_items(ctx)
    eq(#items, 2, "two hidden")
    local titles, ids = {}, {}
    for _, item in ipairs(items) do
        titles[item.title], ids[item.id] = true, true
    end
    eq({ titles.build, titles.tests, ids[a], ids[b] }, { true, true, true, true }, "labels, ids")
    -- A pane another call recorded between the two reads is passed over.
    local pane_list = I.pane_list
    I.pane_list = function(...)
        local list = pane_list(...)
        list[#list + 1] = { id = "recorded-meanwhile", label = "late", state = "running" }
        return list
    end
    local ok, more = pcall(I.hidden_items, ctx)
    I.pane_list = pane_list
    assert(ok, "doesn't raise: " .. tostring(more))
    eq(#more, 2, "still two")
end)

test("a new Neovim that can't open the other files is a note, not an error", function()
    local ctx = fake:session()
    local bin = fake.tmp .. "/nvim-bin"
    os.execute(
        "mkdir -p '"
            .. bin
            .. "' && printf '#!/bin/sh\\n' >'"
            .. bin
            .. "/nvim' && chmod +x '"
            .. bin
            .. "/nvim'"
    )
    local nvim_expr = I.nvim_expr
    -- It answers, but every :drop fails.
    I.nvim_expr = function(_, _, expr)
        if expr == "1" then return true, "1" end
        return false
    end
    local ok, result = pcall(I.edit, ctx, {
        visual = "nvim",
        search_path = bin,
        cwd = fake.tmp,
        targets = { "a.txt", "b.txt" },
    })
    I.nvim_expr = nvim_expr
    assert(ok, "doesn't raise: " .. tostring(result))
    eq(#result.block_ids, 1, "the pane opened")
    assert(
        tostring(result.note):find("Neovim didn't open", 1, true),
        "note: " .. tostring(result.note)
    )
end)

test("the palette's view picker refuses a file_viewer from setup", function()
    local ctx = fake:session()
    local config = M.config
    M.config = { file_viewer = { "glow", "-p", "{file}" } }
    local ok, err = pcall(I.view_pick, ctx, {})
    M.config = config
    assert(not ok and tostring(err):find("setup sets file_viewer", 1, true), tostring(err))
end)

test("showing a hidden pane restores and focuses its float", function()
    local ctx = fake:session()
    ctx.origin = "palette"
    local id = open(ctx, "build", { place = "hidden", hideable = true })
    eq(fake:layer_of(id).state, "minimized", "minimized first")
    local pick = rex.ui.pick
    rawset(rex.ui, "pick", function(spec) return spec.items[1].id end)
    local ok, err = pcall(I.hidden_menu, ctx)
    rawset(rex.ui, "pick", pick)
    assert(ok, err)
    eq(fake:layer_of(id).state, "normal", "restored")
    eq(fake.sessions[ctx.session_id].focused, id, "focused")
end)

test("showing a hidden pane that closed meanwhile says so", function()
    local ctx = fake:session()
    ctx.origin = "palette"
    local id = open(ctx, "build", { place = "hidden", hideable = true })
    local pick = rex.ui.pick
    rawset(rex.ui, "pick", function(spec)
        fake:call("block.close", { session_id = ctx.session_id, block_id = id })
        return spec.items[1].id
    end)
    local ok, err = pcall(I.hidden_menu, ctx)
    rawset(rex.ui, "pick", pick)
    assert(not ok, "fails")
    assert(tostring(err):find("that hidden pane has closed", 1, true), tostring(err))
end)

test("show hidden with none", function()
    local ctx = fake:session()
    open(ctx, "logs", { place = "right" })
    fails(function() I.hidden_menu(ctx) end, "no hidden panes in this tab", "none")
end)

test("show hidden outside the palette says to use the palette", function()
    local ctx = fake:session()
    open(ctx, "build", { place = "hidden", hideable = true })
    local action = actions.beside_show_hidden
    fails(function() action.run(ctx, {}) end, "run it from the palette", "rex do")
end)

test("the run prompt returns its block and note as a table", function()
    local ctx = fake:session()
    ctx.origin = "palette"
    rawset(rex.ui, "input", function() return "sleep 60" end)
    local result = I.run_prompt(ctx)
    eq(type(result), "table", "result")
    eq(fake:block(result.block_id) ~= nil, true, "its block")
end)

test("next reports a running command's output after 3 quiet seconds", function()
    local ctx = fake:session()
    local _, b = cowork(ctx)
    I.cowork_next(ctx)
    local now, time = 1000000, os.time
    rawset(os, "time", function(t) return t and time(t) or now end)
    local ok, err = pcall(function()
        b.process.foreground = { pid = 99, name = "make", argv0 = "make" }
        b.lines = { "Last login: today", "~ $ make", "building" }
        eq(I.cowork_next(ctx), { ready = "no" }, "output just came")
        now = now + 2
        eq(I.cowork_next(ctx), { ready = "no" }, "not quiet for 3s yet")
        now = now + 2
        eq(I.cowork_next(ctx), {
            header = "still running: make (no new output for 3s)",
            output = "~ $ make\nbuilding",
            ready = "yes",
        }, "reported while running")
        b.process.foreground = b.process.child
        b.lines[4] = "~ $ "
        eq(I.cowork_next(ctx).header, "finished (exit unknown)", "finished")
    end)
    rawset(os, "time", time)
    assert(ok, err)
end)

---------------------------------------------------------------------------
-- After a restart of the Rex server, which leaves a shell in each pane.

test("a pane whose command a restart ended is restarted, and can go", function()
    local ctx = fake:session()
    local id = open(ctx, "dev")
    fake:block(id).records = { { app = "beside", state = "working", msg = "Running it" } }
    fake:restart()
    local pane = I.pane_list(ctx)[1]
    eq({ pane.state, pane.detail }, { "restarted", "Ended when the Rex server restarted" }, "state")
    local again = open(ctx, "dev")
    assert(again ~= id and fake:block(id) == nil, "replaced without --force")
    fake:restart()
    eq(I.close_side_panes(ctx), 1, "--finished closes it")
end)

test("a restarted pane in which something runs is left alone", function()
    local ctx = fake:session()
    local id = open(ctx, "dev")
    fake:restart()
    local process = fake:block(id).process
    process.foreground = { pid = "p", name = "make", argv0 = "make" }
    process.ancestors = { { pid = "q", name = "fish" }, process.child }
    eq(I.pane_list(ctx)[1].state, "running", "the user's command")
    fails(function() open(ctx, "dev") end, "still running", "replacing it")
    eq(I.close_side_panes(ctx), 0, "--finished leaves it")
    -- A program Rex resumed without a shell.
    process.foreground, process.ancestors = { pid = "n", name = "nvim" }, { process.child }
    eq(I.pane_list(ctx)[1].state, "running", "a resumed program")
end)

test("without a known restart a pane at a shell still runs", function()
    local ctx = fake:session()
    open(ctx, "sh")
    eq(I.pane_list(ctx)[1].state, "running", "the same server")
    -- An entry of an older rex-beside, and a Rex that doesn't answer.
    local entries = state_file()
    entries[1].instance = nil
    write_state(entries)
    fake:restart()
    eq(I.pane_list(ctx)[1].state, "running", "no instance recorded")
    entries[1].instance = "instance-1"
    write_state(entries)
    eq(I.pane_list(ctx)[1].state, "restarted", "recorded")
    fake.refuse = { ["server.status"] = "no" }
    eq(I.pane_list(ctx)[1].state, "running", "no answer")
end)

test("an editor and a review a restart ended can be replaced and closed", function()
    local ctx = fake:session()
    open(ctx, "editor", { wrap = false, fields = { editor = "plain", file = "/a" } })
    open(ctx, "review", { fields = { review = { scope = "worktree" } } })
    fails(function() I.close_side_panes(ctx, "editor") end, "can't check", "before")
    fake:restart()
    eq(I.pane_list(ctx, "editor")[1].state, "restarted", "editor")
    eq(I.pane_list(ctx, "review")[1].state, "restarted", "review")
    open(ctx, "review")
    eq(I.close_side_panes(ctx, "editor"), 1, "the editor closes")
end)

test("the shared shell and agents never count as restarted", function()
    local ctx = fake:session()
    I.open_cowork(ctx, {})
    open(ctx, "codex", { wrap = false, fields = { agent = "codex" } })
    fake:restart()
    eq(I.pane_list(ctx, "cowork")[1].state, "idle", "the shell works on")
    eq(I.pane_list(ctx, "codex")[1].state, "running", "the agent")
    eq(I.close_side_panes(ctx), 0, "both stay")
end)

---------------------------------------------------------------------------
-- Ports.

test("status shows the ports a command listens on", function()
    local ctx = fake:session()
    local id = open(ctx, "dev")
    local function ports(list)
        fake:block(id).ports = list
        return I.status(ctx):match("[^\t]*$")
    end
    local function tcp(port, address) return { port = port, address = address, protocol = "tcp" } end
    eq(ports({}), "", "none")
    eq(
        ports({
            tcp(5173, "::1"),
            tcp(3000, "0.0.0.0"),
            tcp(3000, "::"),
            tcp(8080, "192.168.1.5"),
            tcp(9000, "fd00::1"),
            { port = 5353, address = "0.0.0.0", protocol = "udp" },
        }),
        "localhost:3000 localhost:5173 192.168.1.5:8080 [fd00::1]:9000",
        "by number, once each, TCP only"
    )
    ctx.server = "devbox"
    eq(ports({ tcp(3000, "127.0.0.1") }), ":3000", "on a remote host")
    ctx.server = nil
    fake.refuse = { ["com.superlogical.terminal.ports"] = "unknown method" }
    eq(ports({ tcp(3000, "::") }), "", "a Rex that can't say")
end)

---------------------------------------------------------------------------
-- Reading only the live screen (Rex Server 1.1.0).

test("agents --peek reads only the screen where Rex can", function()
    local ctx = fake:session()
    local _, b = two_agents(ctx)
    fake.areas = true
    local tail = {}
    for i = 1, 20 do
        tail[i] = "end " .. i
    end
    b.lines = long_screen(12000, tail)
    fake.bytes_read = 0
    eq(I.agents_peek(ctx, fake.tmp, nil, b.id), table.concat(tail, "\n"), "the last 20 lines")
    assert(fake.bytes_read < 10000, "read " .. fake.bytes_read)
    -- Blank below: the rest comes from the scrollback.
    b.lines = long_screen(100, tail)
    for _ = 1, fake:size_of(b).rows - 5 do
        b.lines[#b.lines + 1] = ""
    end
    eq(I.agents_peek(ctx, fake.tmp, nil, b.id), table.concat(tail, "\n"), "a screen nearly empty")
end)

test("suggest works below a scrollback over Rex's 1 MiB reply limit", function()
    for _, areas in ipairs({ false, true }) do
        local ctx = fake:session()
        fake.areas = areas
        local _, b = cowork(ctx)
        b.lines = long_screen(12000, { "~ $ " })
        b.cursor = { #b.lines, 5 }
        local what = areas and "with area" or "without area"
        eq(I.cowork_suggest(ctx, "ls"), { typed = true }, what)
        b.lines[#b.lines], b.cursor = "~ $ rm -rf build", { #b.lines, 17 }
        eq(I.cowork_suggest(ctx, "ls").typed, false, what .. ", text typed")
    end
end)

---------------------------------------------------------------------------
-- Panes on a remote host: the Mac app runs the actions here, the session and
-- its files are there (Rex Server 1.1.0).

local function remote(session_exec)
    local ctx = fake:session()
    ctx.server = "devbox"
    if session_exec then fake:add_session_exec() end
    return ctx
end

-- The command of the pane opened last.
local function last_command()
    local splits = fake:calls_of("session.new_split")
    return splits[#splits].layout.block.options.command
end

test("remote files need rex.exec.session", function()
    local ctx = remote(false)
    local message = "needs Rex Server 1.1.0 or later"
    fails(function() I.show_markdown(ctx, { path = "/a.md" }) end, message, "show")
    fails(function() I.view(ctx, { target = "/a.md" }) end, message, "view")
    fails(function() I.edit(ctx, { targets = { "/a" } }) end, message, "edit")
    fails(function() I.show_markdown_pick(ctx) end, message, "pick")
    eq(state_file(), {}, "nothing opened")
end)

test("a remote command carries its scripts and runs without this machine's files", function()
    local ctx = remote(false)
    open(ctx, "t", { argv = { "/bin/sh", "-c", 'echo "got $1"; exit 3', "sh", "a b" } })
    local command = last_command()
    for _, word in ipairs(command) do
        assert(not word:find(repo, 1, true), "names a local file: " .. word)
    end
    local r =
        fake:exec(command, { env = { BESIDE_CLOSE_UNLESS_FAILED = false, REX_BLOCK = false } })
    eq(r.code, 3, "the command's status: " .. r.stderr)
    assert(r.stdout:find("got a b", 1, true), "its output: " .. r.stdout)
    assert(r.stdout:find("7501", 1, true), "its state is reported")
    local watch = I.watch_argv("w", { "true" }, { every = 1 }, ctx)
    eq({ watch[1], watch[2], watch[4], watch[5] }, { "/bin/sh", "-c", "watch.sh", "w" }, "watch")
    eq(I.watch_argv("w", { "true" }, { every = 1 })[2]:match("[^/]+$"), "watch.sh", "here a file")
end)

test("a remote file's programs and checks run on its host", function()
    local ctx = remote(true)
    local bin = fake.tmp .. "/bin"
    os.execute("mkdir -p '" .. bin .. "/docs' && echo hi >'" .. bin .. "/docs/a.md'")
    local config = M.config
    M.config = { markdown_viewer = { "cat", "{file}" } }
    local ok, err = pcall(function()
        I.show_markdown(ctx, { path = bin .. "/docs/a.md" })
        fails(
            function() I.view(ctx, { target = bin .. "/nope" }) end,
            "cannot read",
            "an unreadable file"
        )
        fails(function() I.view(ctx, { target = bin }) end, "is a folder", "a folder")
    end)
    M.config = config
    assert(ok, err)
    assert(#fake.remote_execs > 0, "asked the host")
    eq(I.pane_list(ctx)[1].label, "markdown", "opened")
end)

test("remote project files are listed without NULs", function()
    local ctx = remote(true)
    local dir = fake.tmp .. "/repo"
    os.execute(
        "mkdir -p '"
            .. dir
            .. "' && cd '"
            .. dir
            .. "' && git init -q . && echo a >a.md && echo b >'b c.md' && echo t >t.txt"
    )
    local root, files = I.project_files(dir, "*.md", nil, ctx)
    table.sort(files)
    eq(files, { "a.md", "b c.md" }, "names")
    assert(root:find("/repo$"), root)
    local times = I.file_times(root, files, ctx)
    assert(times["a.md"], "times: " .. json.encode(times))
    assert(#fake.remote_execs >= 2, "asked the host")
end)

test("a remote Neovim listens in a folder of its host and is asked there", function()
    local ctx = remote(true)
    local asked = {}
    local nvim_expr, find = I.nvim_expr, I.find_executable
    I.nvim_expr = function(_, socket, expr, c)
        asked[#asked + 1] = { socket, c and c.server }
        return true, expr == "1" and "1" or ""
    end
    I.find_executable = function(name) return "/usr/bin/" .. name end
    local ok, result =
        pcall(I.edit, ctx, { visual = "nvim", cwd = fake.tmp, targets = { "a", "b" } })
    I.nvim_expr, I.find_executable = nvim_expr, find
    assert(ok, tostring(result))
    local socket = state_file()[1].socket
    assert(socket:find("^/tmp/beside%-nvim%.[^/]+/nvim%-"), socket)
    os.execute("rmdir '" .. socket:match("^(.*)/") .. "'")
    assert(#asked > 0, "asked")
    for _, a in ipairs(asked) do
        eq(a, { socket, "devbox" }, "on the host")
    end
end)

test("agents reads the checkouts and command lines of a remote host there", function()
    local ctx = remote(true)
    local a = two_agents(ctx)
    a.process.foreground.name, a.process.foreground.argv0 = "node", "node"
    -- What the host answers; this machine has no such process or checkouts.
    rex.exec.session = function(argv)
        local out
        if argv[1] == "/bin/ps" then
            out = "node /usr/bin/claude\r\n"
        elseif argv[4] == "rev-parse" then
            out = "/srv/app\r\n/srv/app/.git\r\n"
        elseif argv[4] == "symbolic-ref" then
            out = "main\r\n"
        end
        return { ok = out ~= nil, code = out and 0 or 1, output = out or "" }
    end
    local rows = I.agent_list(ctx, "/srv/app")
    eq(#rows, 2, "both agents")
    for _, row in ipairs(rows) do
        eq({ row.relation, row.branch }, { "SAME CHECKOUT", "main" }, row.program)
    end
end)

test("a warning of git on a remote host isn't taken for its answer", function()
    local ctx = remote(true)
    rex.exec.session = function(argv)
        local out = argv[4] == "rev-parse" and "/srv/app\r\n/srv/app/.git\r\n" or "main\r\n"
        return { ok = true, code = 0, output = "warning: odd config\r\n" .. out }
    end
    eq(
        I.git_info("/srv/app", nil, ctx),
        { top = "/srv/app", common = "/srv/app/.git", branch = "main" },
        "the checkout"
    )
end)

test("agents lists a remote host's agents when nothing can be asked there", function()
    for _, session_exec in ipairs({ false, true }) do
        local ctx = remote(session_exec)
        if session_exec then rex.exec.session = function() return nil, "connection lost" end end
        two_agents(ctx)
        -- A checkout of that name on this machine says nothing.
        os.execute("git init -q '" .. fake.tmp .. "'")
        local rows = I.agent_list(ctx, fake.tmp)
        eq(#rows, 2, "both agents")
        for _, row in ipairs(rows) do
            eq({ row.relation, row.branch }, { "", "" }, "not known")
        end
        fake.sessions[ctx.session_id] = nil
    end
end)

test("a remote program that never ran is an error, not a no", function()
    local ctx = remote(true)
    rex.exec.session = function() return nil, "connection lost" end
    fails(
        function() I.view(ctx, { target = "/a.md" }) end,
        "couldn't run /usr/bin/env on devbox: connection lost",
        "view"
    )
end)

test("status still lists a remote editor whose host can't be reached", function()
    local ctx = remote(true)
    local fields = { editor = "nvim", nvim = "nvim", socket = "/tmp/x.sock" }
    open(ctx, "editor", { wrap = false, detail = "Editing a", fields = fields })
    rex.exec.session = function() return nil, "connection lost" end
    local pane = I.pane_list(ctx)[1]
    eq({ pane.state, pane.detail }, { "editing", "Editing a" }, "its recorded detail")
    fails(function() I.close_side_panes(ctx, "editor") end, "isn't answering", "closing it")
end)

test("a remote Neovim's answer counts only when it came through whole", function()
    local ctx = remote(true)
    local nvim = fake.tmp .. "/nvim"
    local function answer(body)
        local f = assert(io.open(nvim, "w"))
        f:write("#!/bin/sh\n" .. body .. "\n")
        f:close()
        os.execute("chmod +x '" .. nvim .. "'")
        return { I.nvim_expr(nvim, "/s", "1", ctx) }
    end
    eq(answer("printf 'a\\nb'"), { true, "a\nb" }, "two lines")
    eq(answer(":"), { true, "" }, "empty")
    eq(answer("echo x; exit 1"), { false }, "failed")
    -- Output that got lost isn't "no unsaved changes".
    rex.exec.session = function() return { ok = true, code = 0, output = "" } end
    eq(answer(":"), { false }, "lost")
    eq(I.nvim_modified("/s", nvim, ctx), nil, "unsaved changes unknown")
end)

test("reviews, music and databases still refuse a remote pane", function()
    local ctx = remote(true)
    fails(function() I.play(ctx, {}) end, "remote", "play")
    fails(function() I.view(ctx, { target = "postgres://h/db" }) end, "remote", "a database")
end)

---------------------------------------------------------------------------

local failures = {}
for _, name in ipairs(names) do
    fake = Fake.new()
    M.setup({}, { data_dir = fake.tmp .. "/state" })
    actions = actions or fake.actions
    local ok, err = pcall(tests[name])
    if not ok then failures[#failures + 1] = name .. ": " .. tostring(err) end
    fake:cleanup()
end
M.ctx = nil
if #failures > 0 then
    print(table.concat(failures, "\n"))
    os.exit(1)
end
print("ok")
