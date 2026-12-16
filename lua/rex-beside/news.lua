-- rex-beside: news for an agent whose turn has ended. While setup's wake
-- feature is on, run.sh leaves a file in the news folder of the pane that
-- opened it when its command ends; beside news prints and removes them.
local core = require("rex-beside.core")
local News = core.module("news")
local Config = core.module("config")
local Panes = core.module("panes")
local State = core.module("state")

-- A block ID as a file name, as run.sh writes it too.
local function file_name(block_id) return (block_id:gsub("[^%w-]", "_")) end

-- The news folder of the pane block_id, beside the state file.
function News.dir(block_id)
    return (State.state_path():gsub("/[^/]*$", "")) .. "/news/" .. file_name(block_id)
end

-- Removes the news folders unused for 30 days, whose panes are gone: each
-- pane opened, news line and waiting beside news touches its folder.
local function remove_old_folders()
    local all = News.dir("x"):gsub("/[^/]*$", "")
    core.exec_ok({
        "/usr/bin/find",
        all,
        "-mindepth",
        "1",
        "-maxdepth",
        "1",
        "-type",
        "d",
        "-mtime",
        "+30",
        "-exec",
        "/bin/rm",
        "-rf",
        "{}",
        "+",
    })
end

-- What run.sh needs to leave news for the caller, as an env word; nil when
-- the feature is off or the folder can't be made, and for a pane on a
-- remote host, where the folder isn't.
function News.env(ctx)
    if ctx.server then return nil end
    if not Config.feature_on(core.M.config, "wake") then return nil end
    local dir = News.dir(ctx.block_id)
    if not core.exec_ok({ "/bin/mkdir", "-p", dir }) then return nil end
    -- Before the old ones go, so the caller's own isn't among them.
    core.exec_ok({ "/usr/bin/touch", dir })
    remove_old_folders()
    return "BESIDE_NEWS=" .. dir
end

-- Drops the news of the pane block_id: the caller has its result already.
function News.seen(ctx, block_id) os.remove(News.dir(ctx.block_id) .. "/" .. file_name(block_id)) end

-- One line for an ended pane: label, state (done or error) and message.
function News.line(label, state, message)
    if label == "review" and state == "done" then
        return "- review: closed; read it with beside review --comments"
    end
    local line = ("- %s: %s, %s"):format(label, state, message)
    if state == "error" then line = line .. "; beside wait " .. label .. " prints its output" end
    return line
end

-- Takes the caller's unread news: a line per pane, or "".
local function take(dir)
    local ok, listed = core.exec_ok({ "/bin/ls", dir })
    local lines = {}
    for name in (ok and listed.stdout or ""):gmatch("[^\n]+") do
        local path = dir .. "/" .. name
        local file = io.open(path, "r")
        if file then
            local text = file:read("*a") or ""
            file:close()
            os.remove(path)
            local label, state, message = text:match("^([^\t]*)\t([^\t]*)\t([^\n]*)")
            if label then lines[#lines + 1] = News.line(label, state, message) end
        end
    end
    return table.concat(lines, "\n")
end

-- True while a pane the caller opened may still bring news.
local function pending(ctx)
    local st = State.tab_state(ctx)
    for _, e in ipairs(st.entries) do
        if e.session_id == ctx.session_id and e.owner == ctx.block_id and st.blocks[e.block_id] then
            if Panes.unfinished(ctx, e.block_id, e) then return true end
        end
    end
    return false
end

-- beside news. args: seen? (a block ID whose news to drop instead).
-- Returns { enabled, pending, dir, text }.
function News.news(ctx, args)
    core.require_pane(ctx)
    core.require_local(ctx)
    if args.seen and args.seen ~= "" then
        News.seen(ctx, args.seen)
        return {}
    end
    local dir = News.dir(ctx.block_id)
    if not Config.feature_on(core.M.config, "wake") then
        return { enabled = false, pending = false, dir = dir, text = "" }
    end
    -- Asked before the files are read: a command that ends in between
    -- leaves its news, so it is never missed.
    local more = pending(ctx)
    return { enabled = true, pending = more, dir = dir, text = take(dir) }
end

return News
