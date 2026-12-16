-- rex-beside: The state file: which panes rex-beside opened, per session, so it only
-- ever touches its own panes. Several beside calls can run at once (each in
-- its own Lua state), so changes are saved under a lock and merged into
-- what the file holds then, never written from an older snapshot.
local core = require("rex-beside.core")
local M = core.M
local State = core.module("state")

function State.state_path()
    local ctx = M.ctx
    if ctx and ctx.data_dir then return ctx.data_dir .. "/panes.json" end
    local base = os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")
    return base .. "/rex-beside/panes.json"
end

-- The entries in the state file at path. A missing file has none; one that
-- is there but can't be read or decoded returns nil and why.
local function load_state(path)
    local file, why, code = io.open(path, "r")
    if not file then
        -- ENOENT is 2 on macOS and Linux; Rex's io.open gives no code, only
        -- the message.
        why = tostring(why)
        if code == 2 or why:lower():find("no such file", 1, true) then return {} end
        return nil, why
    end
    local text = file:read("*a")
    file:close()
    if not text then return nil, "can't read it" end
    local ok, decoded = pcall(rex.json.decode, text)
    -- An object (keys but no [1]) isn't a list of entries either.
    if not ok or type(decoded) ~= "table" or (next(decoded) ~= nil and decoded[1] == nil) then
        return nil, "it isn't a JSON array"
    end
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

-- The state file's entries, or none when it can't be read, with why as a
-- second result then. Only save_state, under the lock, deals with a bad
-- file (see there).
function State.read_state()
    local entries, why = load_state(State.state_path())
    if not entries then return {}, why end
    return entries
end

-- Why the state file can't be read, or nil when it can (or is missing).
function State.state_error()
    local _, why = State.read_state()
    return why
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
-- is dropped for age); now (seconds). This session's entries whose pane is
-- gone are dropped, except reviews, which are read after their pane closes;
-- its live ones get at = now. Other sessions' entries stay unless their
-- session is unknown and their at is older than state_max_age; ones without
-- at get it now.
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
            elseif type(e.at) ~= "number" then
                -- Missing, or not a time (a hand edit): from now on.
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

-- Seconds a lock's owner may stay the same before a waiter takes the lock
-- as left behind by a call that died, and how long a call waits in all.
State.lock_stale = 5
State.lock_wait = 15

-- mkdir path; true when it made it. Raises unless it failed because path
-- exists.
local function make_dir(path)
    local result = rex.exec({ "/bin/mkdir", path }, { env = { LC_ALL = "C" } })
    if result and result.ok then return true end
    local why = result and (result.stderr or ""):gsub("%s+$", "") or "mkdir didn't run"
    if not why:find("exists", 1, true) then error("can't save rex-beside's state: " .. why, 0) end
    return false
end

-- The token in a lock folder's owner file, or "" when it has none (yet).
local function lock_owner(lock)
    local file = io.open(lock .. "/owner", "r")
    if not file then return "" end
    local token = file:read("*a") or ""
    file:close()
    return token
end

local function remove_lock(lock)
    os.remove(lock .. "/owner")
    os.remove(lock)
end

-- The locks calls hold, by the coroutine each runs in (Rex may run
-- several actions in one Lua state, each in its own): folder, token, and
-- how many times the call said it is still working (see State.lock_beat).
local held = {}
local function caller() return coroutine.running() or "main" end

-- The error lock_beat raises when another call took the lock.
local lost_lock =
    "can't save rex-beside's state: another call took its lock while this one was slow"

-- Whether owner (an owner file's text) is token's, beats or not.
local function owned_by(owner, token)
    return owner == token or owner:sub(1, #token + 1) == token .. " "
end

-- Says the call holding the lock still works: rewrites its owner file
-- (token and a count), so waiters don't take a slow call for a dead one.
-- Called between the Rex calls a save makes; does nothing without a lock.
-- Raises when a waiter took the call for a dead one and broke its lock:
-- writing then would race the new holder, and rewriting the owner file
-- would make the new holder's lock look like this call's.
function State.lock_beat()
    local mine = held[caller()]
    if not mine then return end
    if not owned_by(lock_owner(mine.lock), mine.token) then error(lost_lock, 0) end
    mine.beats = mine.beats + 1
    local file = io.open(mine.lock .. "/owner", "w")
    if file then
        file:write(mine.token, " ", mine.beats)
        file:close()
    end
end

-- Runs fn(path) while holding the state file's lock: a folder next to it
-- (mkdir is atomic) holding an owner file with a token of the call that
-- holds it, rewritten by lock_beat as the call goes on. A waiter that sees
-- the same owner text for lock_stale seconds takes the lock as left
-- behind by a call that died, and breaks it while holding a second lock
-- (.lock.break), checking the token again first, so two waiters never both
-- break it. A .lock.break that stays for lock_stale seconds was left by a
-- call that died while breaking, and is removed. A call removes the lock
-- only while it still holds its own token.
function State.with_lock(fn)
    local path = State.state_path()
    local dir = path:match("^(.*)/[^/]+$") or "."
    local lock = path .. ".lock"
    rex.exec({ "/bin/mkdir", "-p", dir })
    local token = ("%d.%d.%s.%s"):format(
        os.time(),
        math.random(1000000000),
        tostring(os.clock()),
        tostring({})
    )
    local start, seen, since, breaking = os.time(), nil, nil, nil
    while not make_dir(lock) do
        local owner, now = lock_owner(lock), os.time()
        if owner ~= seen then
            seen, since = owner, now
        elseif now - since >= State.lock_stale then
            if make_dir(lock .. ".break") then
                if lock_owner(lock) == seen then remove_lock(lock) end
                os.remove(lock .. ".break")
                seen, breaking = nil, nil
            elseif not breaking then
                breaking = now
            elseif now - breaking >= State.lock_stale then
                os.remove(lock .. ".break")
                breaking = nil
            end
        end
        if now - start > State.lock_wait then
            error(
                ("rex-beside's state file is locked: %s (remove it if no beside call runs)"):format(
                    lock
                ),
                0
            )
        end
        if seen then rex.exec({ "/bin/sleep", "0.05" }) end
    end
    local file = io.open(lock .. "/owner", "w")
    if file then
        file:write(token)
        file:close()
    end
    local key = caller()
    held[key] = { lock = lock, token = token, beats = 0 }
    local ok, err = pcall(fn, path)
    held[key] = nil
    if owned_by(lock_owner(lock), token) then remove_lock(lock) end
    if not ok then error(err, 0) end
end

-- Moves an unreadable state file aside (to panes.json.bad.TIME), with a
-- warning, so the next save starts afresh without losing what it held.
-- Raises when it can't.
local function set_aside(path, why)
    local bad = ("%s.bad.%d"):format(path, os.time())
    local moved, err = os.rename(path, bad)
    if not moved then
        error(
            ("can't save rex-beside's state: %s is unreadable (%s) and can't be moved aside: %s"):format(
                path,
                why,
                tostring(err)
            ),
            0
        )
    end
    rex.log(
        "warn",
        ("beside: the state file %s was unreadable (%s); moved it to %s and started afresh"):format(
            path,
            why,
            bad
        )
    )
end

-- Writes entries to a temporary file and renames it over the state file,
-- so a reader never sees half a file. Raises when it can't.
local function write_entries(path, entries)
    local tmp = ("%s.tmp.%d.%d"):format(path, os.time(), math.random(1000000))
    local file, why = io.open(tmp, "w")
    if not file then error("can't save rex-beside's state: " .. tostring(why), 0) end
    -- An empty Lua table encodes as an object; write an empty array.
    local written, err = file:write(#entries > 0 and rex.json.encode(entries) or "[]")
    -- close flushes, so a full disk may only show here.
    local closed, close_err = file:close()
    if written and not closed then err = close_err or "close failed" end
    local renamed
    if written and closed then
        renamed, err = os.rename(tmp, path)
    end
    if not renamed then
        os.remove(tmp)
        error(("can't save rex-beside's state to %s: %s"):format(path, err or "write failed"), 0)
    end
end

-- Saves this session's changes to the state file: st.removed (block ID ->
-- true) and changed (entries added or changed; default none), merged into
-- what the file holds now. A file that can't be read or decoded is moved
-- aside with a warning, never written over. settle, when given, runs under
-- the lock with the merged entries and this session's live panes (block ID
-- -> block) and returns a set of block IDs to leave out (panes it closed);
-- it may raise to save nothing. Raises when it can't save.
function State.save_state(ctx, st, changed, settle)
    -- What settle dropped, once it ran: it may have closed panes, so a
    -- second try reuses it instead of running it again.
    local dropped
    local function attempt(path)
        local live, blocks = {}, {}
        for _, block in ipairs(core.list_blocks(ctx.session_id)) do
            live[block.block_id] = true
            blocks[block.block_id] = block
        end
        State.lock_beat()
        local sessions
        local listed = rex.call("session.list", {})
        if listed and listed.sessions then
            sessions = {}
            for _, s in ipairs(listed.sessions) do
                sessions[s.session_id] = true
            end
        end
        local fresh, why = load_state(path)
        if not fresh then
            set_aside(path, why)
            fresh = {}
        end
        local entries = State.merge_state(fresh, {
            session_id = ctx.session_id,
            live = live,
            removed = st.removed,
            changed = changed,
            sessions = sessions,
            now = os.time(),
        })
        State.lock_beat()
        if settle then
            dropped = dropped or settle(entries, blocks) or {}
            local drop = dropped
            State.lock_beat()
            local kept = {}
            for _, e in ipairs(entries) do
                if not (e.session_id == ctx.session_id and drop[e.block_id]) then
                    kept[#kept + 1] = e
                end
            end
            entries = kept
        end
        State.lock_beat()
        write_entries(path, entries)
    end
    -- A call that lost its lock while slow tries once more, afresh: what
    -- it did (such as closing panes) is then recorded, not undone.
    local ok, err = pcall(State.with_lock, attempt)
    if not ok and err == lost_lock then
        ok, err = pcall(State.with_lock, attempt)
    end
    if not ok then error(err, 0) end
end

-- Live state for the caller's tab: the entries (this session's dead ones
-- dropped, except reviews), the caller's window, and this tab's live
-- rex-beside panes as block_id -> entry (never the caller). Changes reach
-- the file only through save_state.
function State.tab_state(ctx)
    core.require_pane(ctx)
    local blocks = core.list_blocks(ctx.session_id)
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

-- Closes blocks and drops the ones that are gone from st (and from the
-- file once saved; a review's record stays). A pane Rex couldn't close and
-- still lists stays recorded, so rex-beside still knows it. Returns how
-- many closed and a list of the ones still open.
function State.close_blocks(ctx, st, ids)
    local closed, gone, failed = 0, {}, {}
    for _, id in ipairs(ids) do
        if rex.call("block.close", { session_id = ctx.session_id, block_id = id }) then
            closed = closed + 1
            gone[id] = true
        else
            failed[#failed + 1] = id
        end
    end
    local still_open = {}
    if #failed > 0 then
        local listed = {}
        for _, block in ipairs(core.list_blocks(ctx.session_id)) do
            listed[block.block_id] = true
        end
        for _, id in ipairs(failed) do
            if listed[id] then
                still_open[#still_open + 1] = id
            else
                gone[id] = true
            end
        end
    end
    for id in pairs(gone) do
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
    return closed, still_open
end

return State
