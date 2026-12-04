-- Runs rex-beside's command palette flows with scripted answers in place of
-- rex.ui. Run: rex do tests/palette.lua session=ID block=ID tmp=DIR, where
-- DIR is the test pane's folder, holding note.md.
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
package.path = here:gsub("/tests$", "")
    .. "/lua/?.lua;"
    .. here:gsub("/tests$", "")
    .. "/lua/?/init.lua;"
    .. package.path
local M = require("rex-beside")
M.setup({ markdown_viewer = { "sh", "-c", "sleep 60", "viewer" } })
local I = M._internal
local ctx = { session_id = rex.args.session, block_id = rex.args.block, origin = "palette" }

-- Each rex.ui call takes the next scripted answer; the asked titles are kept.
local answers, asked = {}, {}
local function answer(spec)
    asked[#asked + 1] = spec.title
    local a = table.remove(answers, 1)
    if type(a) == "function" then a = a(spec) end
    if a == nil then return nil, "cancelled" end
    return a
end
rex.ui = { input = answer, pick = answer }
local function check(ok, what)
    if not ok then error(what .. " (asked: " .. table.concat(asked, ", ") .. ")", 0) end
end
local function labels()
    local out = {}
    for _, p in ipairs(I.pane_list(ctx)) do
        out[#out + 1] = p.label
    end
    table.sort(out)
    return table.concat(out, ",")
end

-- Run Command Beside…: the typed command runs, labelled from its words.
answers = { "sleep 60" }
I.run_prompt(ctx)
check(labels():find("sleep", 1, true) ~= nil, "no pane from the prompt: " .. labels())

-- Cancelling the prompt opens nothing.
local before = labels()
answers = { nil }
check(I.run_prompt(ctx) == nil and labels() == before, "a cancelled prompt opened a pane")

-- Side Panes…: the pane, then what to do with it. Focus moves to it.
local function choose(title)
    return function(spec)
        for _, item in ipairs(spec.items) do
            if item.title == title then return item.id end
        end
    end
end
local function sleep_id()
    for _, p in ipairs(I.pane_list(ctx)) do
        if p.label == "sleep" then return p.id end
    end
end
local function focused_block()
    local view = rex.call("session.view", { session_id = ctx.session_id }) or {}
    for _, w in ipairs(view.windows or {}) do
        if w.focused_block_id then return w.focused_block_id end
    end
end
answers = { choose("sleep"), "focus" }
local returned = I.panes_menu(ctx)
check(returned and returned.block_id == sleep_id(), "panes menu chose nothing")
check(asked[#asked] == "sleep (running)", "action picker title: " .. tostring(asked[#asked]))
check(focused_block() == sleep_id(), "panes menu did not focus the pane")

-- Cancelling the second question does nothing.
answers = { choose("sleep"), nil }
check(I.panes_menu(ctx) == nil, "a cancelled action did something")

-- Zoom zooms it (and again undoes it).
answers = { choose("sleep"), "zoom" }
returned = I.panes_menu(ctx)
check(returned and returned.action == "zoom", "zoom did not run")
answers = { choose("sleep"), "zoom" }
I.panes_menu(ctx)

-- Close stops the running command and closes its pane.
answers = { choose("sleep"), "close" }
I.panes_menu(ctx)
check(sleep_id() == nil, "close left the pane: " .. labels())
I.focus_block(ctx, ctx.block_id)

-- The file pickers list the most recently changed first, with how long ago.
local tmp = rex.args.tmp
rex.exec({ "/usr/bin/touch", "-t", "202001010000", tmp .. "/old.md" })
local root, files = I.markdown_files(tmp)
local times
files, times = I.recent_first(root, files)
check(
    files[1] == "note.md" and files[#files] == "old.md",
    "not recent first: " .. table.concat(files, ",")
)
local items = I.pick_items(root, files, times, os.time())
check(
    items[1].detail == "just now" and items[#items].detail:find("y ago", 1, true),
    "ages: " .. rex.json.encode(items)
)

-- Show Markdown Beside… without a file opens the picker, newest first.
local offered
answers = {
    function(spec)
        offered = spec.items[1].title
        return spec.items[1].id
    end,
}
local shown = I.show_markdown_pick(ctx)
check(shown and shown.block_id, "markdown picker opened nothing")
check(offered == "note.md", "markdown picker offered first: " .. tostring(offered))

-- Edit File Beside… without targets picks a file and opens it.
local editor = tmp .. "/fake-editor"
local f = assert(io.open(editor, "w"))
f:write("#!/bin/sh\nexec sleep 60\n")
f:close()
rex.exec({ "/bin/chmod", "+x", editor })
answers = { choose("old.md") }
local edited = I.edit_pick(ctx, { visual = editor })
check(edited and edited.block_ids and edited.block_ids[1], "edit picker opened nothing")
check(asked[#asked] == "Edit File Beside", "edit picker title: " .. tostring(asked[#asked]))

-- Close Side Panes…: the finished ones (and the viewer) go; running
-- commands and editors stay.
-- The finished one is kept: Rex keeps a failed pane only when it fails
-- within a quarter of a second, which a busy machine can miss.
I.open_beside(ctx, { label = "false", argv = { "false" }, wrap = true, keep = true })
answers = { "sleep 60" }
I.run_prompt(ctx)
local function state_of(label)
    for _, p in ipairs(I.pane_list(ctx)) do
        if p.label == label then return p.state end
    end
end
for _ = 1, 50 do
    local state = state_of("false")
    if state and state ~= "running" and state ~= "working" then break end
    rex.exec({ "/bin/sleep", "0.1" })
end
answers = { "finished" }
local closed = I.close_menu(ctx)
check(closed and closed.closed == 2, "close finished: " .. rex.json.encode(closed or {}))
check(labels() == "editor,sleep", "close finished left: " .. labels())

-- One pane by label closes it, running or not.
answers = { "pane:sleep" }
closed = I.close_menu(ctx)
check(closed and closed.closed == 1 and labels() == "editor", "close one left: " .. labels())

-- All never closes an editor; cancelling closes nothing.
answers = { "all" }
I.close_menu(ctx)
check(labels() == "editor", "close all closed the editor: " .. labels())
answers = { nil }
check(I.close_menu(ctx) == nil and labels() == "editor", "a cancelled close closed something")

-- Other Agents…: the chosen agent's pane gets focus.
local agent_list = I.agent_list
I.agent_list = function()
    return {
        {
            program = "codex",
            state = "idle",
            folder = "~",
            branch = "",
            relation = "",
            session_id = ctx.session_id,
            block_id = ctx.block_id,
        },
    }
end
answers = { ctx.block_id }
local agent = I.agents_menu(ctx, tmp)
I.agent_list = agent_list
check(agent and agent.program == "codex", "agents menu chose nothing")
check(focused_block() == ctx.block_id, "agents menu did not focus the agent")

-- Review Changes Beside…: offers the branch against main and opens it.
local function git(...) return rex.exec({ "/usr/bin/git", "-C", tmp, ... }) end
git("symbolic-ref", "HEAD", "refs/heads/main")
git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "init")
git("checkout", "-q", "-b", "topic")
M.config.review_tool = {
    open = { "/bin/sh", "-c", "sleep 60", "review", "{scope}" },
    comments = { "/bin/echo", "{}" },
    scopes = { worktree = { "-w" }, staged = { "--staged" }, commits = { "-r", "{revset}" } },
}
local titles
answers = {
    function(spec)
        titles = {}
        for _, item in ipairs(spec.items) do
            titles[#titles + 1] = item.title
        end
        return "commits"
    end,
}
local review = I.review_menu(ctx, {})
check(
    titles and table.concat(titles, ",") == "Uncommitted changes,Staged changes,This branch vs main",
    "review choices: " .. table.concat(titles or {}, ",")
)
check(review and review.block_id, "review menu opened nothing")
local record = I.tab_state(ctx).tab[review.block_id].review
check(
    record.scope == "commits" and record.revset == "main..HEAD",
    "review: " .. rex.json.encode(record)
)
I.close_side_panes(ctx, "review", true)
return "ok"
