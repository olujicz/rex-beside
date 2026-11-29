-- rex-beside: The state file: which panes rex-beside opened, per session, so it only
-- ever touches its own panes.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local list_blocks = core.list_blocks

function I.state_path()
    local ctx = M.ctx
    if ctx and ctx.data_dir then return ctx.data_dir .. "/panes.json" end
    local base = os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")
    return base .. "/rex-beside/panes.json"
end

function I.read_state()
    local file = io.open(I.state_path(), "r")
    if not file then return {} end
    local text = file:read("*a")
    file:close()
    local ok, decoded = pcall(rex.json.decode, text)
    if not ok or type(decoded) ~= "table" then return {} end
    local entries = {}
    for _, e in ipairs(decoded) do
        if
            type(e) == "table"
            and type(e.session_id) == "string"
            and type(e.block_id) == "string"
        then
            entries[#entries + 1] = e
        end
    end
    return entries
end

-- Writes the entries to a temporary file and renames it over the state
-- file, so a reader never sees half a file.
function I.write_state(entries)
    local path = I.state_path()
    local tmp = path .. ".tmp"
    local file = io.open(tmp, "w")
    if not file then
        -- First write: make the folder, then try again.
        local dir = path:match("^(.*)/[^/]+$")
        if dir then rex.exec({ "/bin/mkdir", "-p", dir }) end
        file = io.open(tmp, "w")
        if not file then return end
    end
    -- An empty Lua table encodes as an object; write an empty array.
    file:write(#entries > 0 and rex.json.encode(entries) or "[]")
    file:close()
    if not os.rename(tmp, path) then os.remove(tmp) end
end

-- Live state for the caller's tab: the entries to save (other sessions'
-- kept, as they may belong to another Rex server sharing the file; this
-- session's dead ones dropped), the caller's window, and this tab's live
-- rex-beside panes as block_id -> entry (never the caller), and its jobs:
-- entries whose pane is gone but whose job folder still exists (kept in
-- entries, until the folder is removed).
function I.tab_state(ctx)
    I.require_pane(ctx)
    local blocks = list_blocks(ctx.session_id)
    local live, window = {}, I.caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        live[block.block_id] = block
    end
    local entries, tab, jobs = {}, {}, {}
    for _, e in ipairs(I.read_state()) do
        if e.session_id ~= ctx.session_id then
            entries[#entries + 1] = e
        elseif not live[e.block_id] then
            -- A job outlives its pane: keep its record while its folder
            -- exists, and list it as this tab's when the window matches.
            if I.job_known(e) then
                entries[#entries + 1] = e
                if e.window_id == window then jobs[#jobs + 1] = e end
            elseif type(e.review) == "table" then
                -- A review is read after its pane closes; the next review
                -- in the same repository replaces its record.
                entries[#entries + 1] = e
            end
        else
            entries[#entries + 1] = e
            if live[e.block_id].window_id == window and e.block_id ~= ctx.block_id then
                tab[e.block_id] = e
            end
        end
    end
    return { entries = entries, tab = tab, jobs = jobs, blocks = live, window = window }
end

-- Closes blocks and drops them from the state. Returns how many closed.
function I.close_blocks(ctx, st, ids)
    local closed, gone = 0, {}
    for _, id in ipairs(ids) do
        if rex.call("block.close", { session_id = ctx.session_id, block_id = id }) then
            closed = closed + 1
        end
        gone[id] = true
        st.tab[id] = nil
    end
    local kept = {}
    for _, e in ipairs(st.entries) do
        -- A job's record stays until its folder is removed (--wait).
        if not gone[e.block_id] or I.job_known(e) or type(e.review) == "table" then
            kept[#kept + 1] = e
        end
    end
    st.entries = kept
    return closed
end
