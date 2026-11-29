-- rex-beside: The cowork shell, a shared shell on the left where the user runs
-- commands, an agent types suggestions without running them, and the agent
-- hears what happened. Everything is read from outside the shell.
local core = require("rex-beside.core")
local M, I = core.M, core.I

-- Whether the pane's login shell is at its prompt: it is the foreground
-- process itself, or (on macOS, where it runs under login) the only
-- process between the foreground and login.
function I.shell_idle(process)
    local child, fg = process.child, process.foreground
    if not child then return false end
    if not fg or fg.pid == child.pid then return true end
    local up = process.ancestors
    return child.name == "login" and type(up) == "table" and #up == 1 and up[1].pid == child.pid
end

-- Whether text holds a byte that isn't text: a newline, a carriage return,
-- an escape or another control character, which could run or edit
-- something in the shell.
function I.has_control(text) return text:find("[%z\1-\31\127]") ~= nil end

-- The cursor's row and column (from 1) in the vt format with cursor set:
-- the last cursor position sequence.
function I.cursor_from_vt(vt)
    local row, col
    for r, c in vt:gmatch("\27%[(%d+);(%d+)H") do
        row, col = tonumber(r), tonumber(c)
    end
    return row, col
end

-- The first cols characters of s, counting UTF-8 characters as one column.
function I.utf8_prefix(s, cols)
    local out, n = {}, 0
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if n >= cols then break end
        out[#out + 1] = ch
        n = n + 1
    end
    return table.concat(out)
end

-- Screen row row (from 1) of the vt format, which holds just the visible
-- screen, one row per line, as plain text; nil past the last row.
function I.vt_line(vt, row)
    local i = 0
    for line in (vt .. "\n"):gmatch("([^\n]*)\n") do
        i = i + 1
        if i == row then
            line = line:gsub("\27%][^\7\27]*\7", "") -- OSC ended by BEL
            line = line:gsub("\27%][^\27]*\27\\", "") -- OSC ended by ST
            line = line:gsub("\27%[[%d;:?]*[ -/]*[@-~]", "") -- CSI
            line = line:gsub("\27.", "")
            return (line:gsub("\r", ""))
        end
    end
end

-- How prompts end, followed by a space. Text before the cursor that ends
-- in one of them is a prompt with nothing typed after it.
local prompt_ends = { "$", ">", "%", "#", "❯", "➜", "»" }

-- Whether the user's line is empty, from the text before the cursor on the
-- cursor's line. What follows the cursor (a fish autosuggestion, a right
-- prompt) isn't typed input and doesn't count.
function I.line_is_empty(before_cursor)
    local trimmed = before_cursor:gsub(" +$", "")
    if trimmed == before_cursor then return false end
    for _, e in ipairs(prompt_ends) do
        if trimmed:sub(-#e) == e then return true end
    end
    return false
end

-- The lines of a screen's text (the text format, trimmed) that are done:
-- all but the last non-empty line, which is the prompt, unless running
-- (then the cursor waits on an empty line below the output).
function I.screen_lines(text, running)
    local lines = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        lines[#lines + 1] = line
    end
    while #lines > 0 and lines[#lines] == "" do
        lines[#lines] = nil
    end
    if not running then lines[#lines] = nil end
    return lines
end

-- The lines after the first seen, and how many lines there are now. When
-- there are fewer than seen (the screen was cleared), all of them are new.
function I.new_lines(lines, seen)
    if seen > #lines then seen = 0 end
    local new = {}
    for i = seen + 1, #lines do
        new[#new + 1] = lines[i]
    end
    return new, #lines
end

-- This tab's cowork shell's state entry, and the tab's state, or nil and
-- the state.
function I.cowork_entry(ctx)
    local st = I.tab_state(ctx)
    for _, e in pairs(st.tab) do
        if e.cowork then return e, st end
    end
    return nil, st
end

-- What the cowork shell is doing, for --status: idle at its prompt, else
-- working, with the program in the foreground.
function I.cowork_state(ctx, block_id)
    local process = I.terminal_call("process", ctx.session_id, block_id)
    if not process then return "unknown", "" end
    if I.shell_idle(process) then return "idle", "" end
    local fg = process.foreground or {}
    return "working", fg.argv0 or fg.name or ""
end

-- Opens the tab's cowork shell on the left of the caller, or finds the one
-- it has. opts: focus (boolean), shell (an argv, for tests; else Rex starts
-- the user's login shell). Returns the block ID and whether it is new.
function I.open_cowork(ctx, opts)
    local entry, st = I.cowork_entry(ctx)
    if entry then
        if opts.focus then I.focus_block(ctx, entry.block_id) end
        return entry.block_id, false
    end
    local pct = (M.config or {}).ratio or I.default_ratio
    local options = { cwd = I.caller_cwd(ctx) }
    if opts.shell then options.command = opts.shell end
    local created = core.call("session.new_split", {
        session_id = ctx.session_id,
        anchor_id = ctx.block_id,
        direction = "horizontal",
        side = "before",
        -- With side "before", the ratio is the new pane's share.
        ratio = I.round2(pct / 100),
        focus = opts.focus == true,
        layout = rex.layout.block({
            flavor = core.terminal .. ".shell",
            label = "cowork",
            options = options,
        }),
    })
    local block_id = created.block_ids and created.block_ids[1]
    if not block_id then error("Rex created no pane", 0) end
    entry = {
        session_id = ctx.session_id,
        block_id = block_id,
        window_id = st.window,
        place = "left",
        cowork = true,
        seen = 0,
    }
    st.entries[#st.entries + 1] = entry
    I.write_state(st.entries)
    return block_id, true
end

-- The text before the cursor on the cursor's line in block_id, or nil when
-- it can't be read.
function I.cursor_line_before(ctx, block_id)
    local screen =
        I.terminal_call("format", ctx.session_id, block_id, { format = "vt", extra_cursor = true })
    local vt = screen and screen.content
    if type(vt) ~= "string" then return nil end
    local row, col = I.cursor_from_vt(vt)
    local line = row and I.vt_line(vt, row)
    if not line then return nil end
    return I.utf8_prefix(line, col - 1)
end

-- Types text at the cowork shell's prompt without Enter, when that is safe.
-- Returns { typed = true } or { typed = false, reason = WHY }.
function I.cowork_suggest(ctx, text)
    local function refuse(reason) return { typed = false, reason = reason } end
    if I.has_control(text) then return refuse("suggestion has a newline or control character") end
    local entry = I.cowork_entry(ctx)
    if not entry then return refuse("no cowork shell in this tab") end
    local process = I.terminal_call("process", ctx.session_id, entry.block_id)
    if not (process and I.shell_idle(process)) then
        return refuse("a command or remote session is running there; suggest in chat")
    end
    local before = I.cursor_line_before(ctx, entry.block_id)
    if not (before and I.line_is_empty(before)) then
        return refuse("the line isn't empty; suggest in chat")
    end
    if not I.terminal_call("write", ctx.session_id, entry.block_id, { data = text }) then
        return refuse("couldn't type into the cowork shell")
    end
    return { typed = true }
end

-- One look at the cowork shell for --next. Returns { ready = "yes", header,
-- output } when something new is there to report (and marks it reported),
-- { ready = "no" } when not yet, { ready = "missing" } without a cowork
-- shell. New lines are reported when the shell is back at its prompt, or,
-- while something runs (a long command, ssh), once they have been the same
-- for 3 seconds.
function I.cowork_next(ctx)
    local entry, st = I.cowork_entry(ctx)
    if not entry then return { ready = "missing" } end
    local process = I.terminal_call("process", ctx.session_id, entry.block_id)
    local screen = I.terminal_call(
        "format",
        ctx.session_id,
        entry.block_id,
        { format = "text", trim = true, unwrap = true }
    )
    if not (process and screen and type(screen.content) == "string") then
        return { ready = "no" }
    end
    local idle = I.shell_idle(process)
    local new, count = I.new_lines(I.screen_lines(screen.content, not idle), entry.seen or 0)
    if #new == 0 then return { ready = "no" } end
    local text = table.concat(new, "\n")
    local header = "finished (exit unknown)"
    if not idle then
        local now = os.time()
        if entry.pending ~= text then
            entry.pending, entry.pending_since = text, now
            I.write_state(st.entries)
            return { ready = "no" }
        end
        if now - (entry.pending_since or now) < 3 then return { ready = "no" } end
        local fg = process.foreground or {}
        header = "still running: " .. (fg.argv0 or fg.name or "?") .. " (no new output for 3s)"
    end
    entry.seen, entry.pending, entry.pending_since = count, nil, nil
    I.write_state(st.entries)
    return { ready = "yes", header = header, output = text }
end
