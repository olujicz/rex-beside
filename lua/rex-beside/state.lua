-- rex-beside: The state file: which panes rex-beside opened, per session, so it only
-- ever touches its own panes. Several beside calls can run at once (each in
-- its own Lua state), so changes are saved under a lock and merged into
-- what the file holds then, never written from an older snapshot.
local core = require("rex-beside.core")
local M = core.M
local State = core.module("state")
local list_blocks = core.list_blocks

function State.state_path()
    local ctx = M.ctx
    if ctx and ctx.data_dir then return ctx.data_dir .. "/panes.json" end
    local base = os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")
    return base .. "/rex-beside/panes.json"
end

function State.read_state()
    local file = io.open(State.state_path(), "r")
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

-- How long another session's entries are kept after its last save, when
-- this Rex server doesn't know the session (it ended, or belongs to another
-- server that shares the file and hasn't saved since).
State.state_max_age = 7 * 24 * 3600

-- The entries to save: fresh (what the file holds now) with this session's
-- changes merged in. opts: session_id; live (block ID -> true, this
-- session's panes now); removed (block ID -> true); changed (entries to
-- add, or to put in place of the ones with their block IDs); sessions
-- (session ID -> true, the sessions this server knows; without it none
-- is dropped for age); now (seconds). This session's entries whose pane is gone are dropped, except
-- reviews, which are read after their pane closes; its live ones get
-- at = now. Other sessions' entries stay unless their session is unknown
-- and their at is older than state_max_age; ones without at get it now.
function State.merge_state(fresh, opts)
    local mine = opts.session_id
    local changed = {}
    for _, e in ipairs(opts.changed or {}) do
        changed[e.block_id] = e
    end
    local function keep(e)
        if e.session_id ~= mine then return true end
        if opts.removed and opts.removed[e.block_id] then return false end
        return opts.live[e.block_id] ~= nil or type(e.review) == "table"
    end
    local out, placed = {}, {}
    for _, e in ipairs(fresh) do
        if e.session_id == mine and changed[e.block_id] then
            e = changed[e.block_id]
            placed[e.block_id] = true
        end
        if keep(e) then
            if e.session_id == mine then
                if opts.live[e.block_id] then e.at = opts.now end
            elseif e.at == nil then
                e.at = opts.now
            elseif
                opts.sessions
                and not opts.sessions[e.session_id]
                and opts.now - e.at > State.state_max_age
            then
                e = nil
            end
            if e then out[#out + 1] = e end
        end
    end
    for _, e in ipairs(opts.changed or {}) do
        if not placed[e.block_id] and keep(e) then
            if opts.live[e.block_id] then e.at = opts.now end
            out[#out + 1] = e
        end
    end
    return out
end

-- Runs fn(path) while holding the state file's lock (a folder next to it,
-- as mkdir is atomic). A lock held longer than about 5 seconds is taken as
-- left behind by a call that died.
local function with_lock(fn)
    local path = State.state_path()
    local dir = path:match("^(.*)/[^/]+$") or "."
    local lock = path .. ".lock"
    rex.exec({ "/bin/mkdir", "-p", dir })
    local got = false
    for i = 1, 101 do
        local result = rex.exec({ "/bin/mkdir", lock }, { env = { LC_ALL = "C" } })
        if result and result.ok then
            got = true
            break
        end
        -- Only an existing lock is worth waiting for.
        local why = result and (result.stderr or ""):gsub("%s+$", "") or "mkdir didn't run"
        if not why:find("exists", 1, true) then
            error("can't save rex-beside's state: " .. why, 0)
        end
        if i == 100 then
            -- Stale: remove it and try once more.
            os.remove(lock)
        else
            rex.exec({ "/bin/sleep", "0.05" })
        end
    end
    if not got then error("rex-beside's state file is locked: " .. lock, 0) end
    local ok, err = pcall(fn, path)
    os.remove(lock)
    if not ok then error(err, 0) end
end

-- Writes entries to a temporary file and renames it over the state file,
-- so a reader never sees half a file. Raises when it can't.
local function write_entries(path, entries)
    local tmp = ("%s.tmp.%d.%d"):format(path, os.time(), math.random(1000000))
    local file, why = io.open(tmp, "w")
    if not file then error("can't save rex-beside's state: " .. tostring(why), 0) end
    -- An empty Lua table encodes as an object; write an empty array.
    local written = file:write(#entries > 0 and rex.json.encode(entries) or "[]")
    file:close()
    local renamed, err
    if written then
        renamed, err = os.rename(tmp, path)
    end
    if not renamed then
        os.remove(tmp)
        error(("can't save rex-beside's state to %s: %s"):format(path, err or "write failed"), 0)
    end
end

-- Saves this session's changes to the state file: st.removed (block ID ->
-- true) and changed (entries added or changed; default none), merged into
-- what the file holds now. Raises when it can't.
function State.save_state(ctx, st, changed)
    with_lock(function(path)
        local live = {}
        for _, block in ipairs(list_blocks(ctx.session_id)) do
            live[block.block_id] = true
        end
        local sessions
        local listed = rex.call("session.list", {})
        if listed and listed.sessions then
            sessions = {}
            for _, s in ipairs(listed.sessions) do
                sessions[s.session_id] = true
            end
        end
        write_entries(
            path,
            State.merge_state(State.read_state(), {
                session_id = ctx.session_id,
                live = live,
                removed = st.removed,
                changed = changed,
                sessions = sessions,
                now = os.time(),
            })
        )
    end)
end

-- Live state for the caller's tab: the entries (this session's dead ones
-- dropped, except reviews), the caller's window, and this tab's live
-- rex-beside panes as block_id -> entry (never the caller). Changes reach
-- the file only through save_state.
function State.tab_state(ctx)
    core.require_pane(ctx)
    local blocks = list_blocks(ctx.session_id)
    local live, window = {}, core.caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        live[block.block_id] = block
    end
    local entries, tab = {}, {}
    for _, e in ipairs(State.read_state()) do
        if e.session_id ~= ctx.session_id then
            entries[#entries + 1] = e
        elseif not live[e.block_id] then
            -- A review is read after its pane closes; the next review in
            -- the same repository replaces its record.
            if type(e.review) == "table" then entries[#entries + 1] = e end
        else
            entries[#entries + 1] = e
            if live[e.block_id].window_id == window and e.block_id ~= ctx.block_id then
                tab[e.block_id] = e
            end
        end
    end
    return { entries = entries, tab = tab, blocks = live, window = window, removed = {} }
end

-- Closes blocks and drops them from st (and from the file once saved; a
-- review's record stays). Returns how many closed.
function State.close_blocks(ctx, st, ids)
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
        if not gone[e.block_id] or type(e.review) == "table" then
            kept[#kept + 1] = e
        else
            st.removed[e.block_id] = true
        end
    end
    st.entries = kept
    return closed
end

return State
