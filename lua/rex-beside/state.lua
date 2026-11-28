-- rex-beside: The state file: which panes rex-beside opened, per session, so it only
-- ever touches its own panes.
local core = require("rex-beside.core")
local M, I = core.M, core.I
local call, list_blocks = core.call, core.list_blocks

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

function I.write_state(entries)
    local path = I.state_path()
    local file = io.open(path, "w")
    if not file then
        -- First write: make the folder, then try again.
        local dir = path:match("^(.*)/[^/]+$")
        if dir then rex.exec({ "/bin/mkdir", "-p", dir }) end
        file = io.open(path, "w")
        if not file then return end
    end
    -- An empty Lua table encodes as an object; write an empty array.
    file:write(#entries > 0 and rex.json.encode(entries) or "[]")
    file:close()
end

-- Live state for the caller's tab: the entries to save (other sessions'
-- kept, this session's dead ones dropped), the caller's window, and this
-- tab's live rex-beside panes as block_id -> entry (never the caller).
function I.tab_state(ctx)
    I.require_pane(ctx)
    local blocks = list_blocks(ctx.session_id)
    local live, window = {}, I.caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        live[block.block_id] = block
    end
    local entries, tab = {}, {}
    for _, e in ipairs(I.read_state()) do
        if e.session_id ~= ctx.session_id then
            entries[#entries + 1] = e
        elseif live[e.block_id] then
            entries[#entries + 1] = e
            if live[e.block_id].window_id == window and e.block_id ~= ctx.block_id then
                tab[e.block_id] = e
            end
        end
    end
    return { entries = entries, tab = tab, blocks = live, window = window }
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
        if not gone[e.block_id] then kept[#kept + 1] = e end
    end
    st.entries = kept
    return closed
end

-- ---- Layouts --------------------------------------------------------------
--
-- column  side panes stack in one column beside the caller, even heights
-- row     side panes sit in one row beside the caller, even widths
-- mixed   Markdown in a column on the right, commands in a row below
-- split   every pane splits the caller (no arranging)
-- auto    picks one of the above from the caller's size
-- A tab keeps the layout its first side pane used.
