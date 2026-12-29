-- rex-beside: the cowork shell, a shared shell on the right where the user
-- runs commands, an agent types suggestions without running them, and the
-- agent hears what happened. Everything is read from outside the shell.
local core = require("rex-beside.core")
local M = core.M
local Cowork = core.module("cowork")
local Config = core.module("config")
local State = core.module("state")

-- Whether the pane's login shell is at its prompt: it is the foreground
-- process itself, or (on macOS, where it runs under login) the only
-- process between the foreground and login. An unknown foreground isn't.
function Cowork.shell_idle(process)
    local child, fg = process.child, process.foreground
    if not (child and fg) then return false end
    if fg.pid == child.pid then return true end
    local up = process.ancestors
    return child.name == "login" and type(up) == "table" and #up == 1 and up[1].pid == child.pid
end

-- Whether text holds a byte that isn't text: a newline, a carriage return,
-- an escape or another control character, which could run or edit
-- something in the shell.
function Cowork.has_control(text) return text:find("[%z\1-\31\127]") ~= nil end

-- The cursor's row and column (from 1) in the vt format with cursor set:
-- the last cursor position sequence.
function Cowork.cursor_from_vt(vt)
    local row, col
    for r, c in vt:gmatch("\27%[(%d+);(%d+)H") do
        row, col = tonumber(r), tonumber(c)
    end
    return row, col
end

-- A UTF-8 character's code point, and how many bytes its first byte says
-- it has (missing ones count as zero bits).
local function codepoint(ch)
    local b = ch:byte(1)
    if b < 0x80 then return b, 1 end
    local n = b >= 0xF0 and 3 or b >= 0xE0 and 2 or 1
    local cp = b % (2 ^ (6 - n))
    for i = 2, n + 1 do
        cp = cp * 64 + (ch:byte(i) or 0x80) % 64
    end
    return cp, n + 1
end

-- Cells a code point takes in the terminal: none for joiners, variation
-- selectors and combining marks, two for wide characters (CJK, emoji).
local zero_width =
    { { 0x300, 0x36F }, { 0x200B, 0x200F }, { 0xFE00, 0xFE0F }, { 0xE0100, 0xE01EF } }
local wide = {
    { 0x1100, 0x115F },
    { 0x2E80, 0xA4CF },
    { 0xAC00, 0xD7A3 },
    { 0xF900, 0xFAFF },
    { 0xFE30, 0xFE4F },
    { 0xFF00, 0xFF60 },
    { 0xFFE0, 0xFFE6 },
    { 0x1F300, 0x1FAFF },
    { 0x20000, 0x3FFFD },
}
local function in_ranges(cp, ranges)
    for _, r in ipairs(ranges) do
        if cp >= r[1] and cp <= r[2] then return true end
    end
    return false
end
local function cells(ch)
    local cp = codepoint(ch)
    if in_ranges(cp, zero_width) then return 0 end
    return in_ranges(cp, wide) and 2 or 1
end

-- A screen line split at the cursor's column (from 1): the text before the
-- cursor, and the character in the cursor's cell ("" past the text).
function Cowork.split_at_cursor(line, col)
    local before, used = {}, 0
    for ch in line:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local w = cells(ch)
        if used >= col - 1 and w > 0 then return table.concat(before), ch end
        before[#before + 1] = ch
        used = used + w
    end
    return table.concat(before), ""
end

-- Screen row row (from 1) of the vt format as plain text; nil past the
-- last row. The vt format holds the scrollback, then the screen's rows
-- one per line; with rows (the screen's height) row counts from the top of
-- the screen. Moving the cursor forward (how Rex writes blank cells)
-- becomes blanks.
function Cowork.vt_line(vt, row, rows)
    if rows then
        local _, newlines = vt:gsub("\n", "")
        row = math.max(0, newlines + 1 - rows) + row
    end
    local i = 0
    for line in (vt .. "\n"):gmatch("([^\n]*)\n") do
        i = i + 1
        if i == row then
            line = line:gsub("\27%][^\7\27]*\7", "") -- OSC ended by BEL
            line = line:gsub("\27%][^\27]*\27\\", "") -- OSC ended by ST
            line = line:gsub("\27%[(%d*)C", function(n) return (" "):rep(tonumber(n) or 1) end)
            line = line:gsub("\27%[[%d;:?]*[ -/]*[@-~]", "") -- other CSI
            line = line:gsub("\27[ -/]*[0-~]", "") -- charset and other escapes
            return (line:gsub("\r", ""))
        end
    end
end

-- How prompts end, followed by a space. Text before the cursor that ends
-- in one of them is a prompt with nothing typed after it.
local prompt_ends = { "$", ">", "%", "#", "❯", "➜", "»" }

-- Whether s ends in a private use area character: the Nerd Font icons
-- that themed prompts (tide, starship, oh-my-posh) end with, such as U+F432.
local function ends_in_icon(s)
    local c = s:match("[\192-\247][\128-\191]*$")
    if not c then return false end
    local cp, bytes = codepoint(c)
    if bytes ~= #c then return false end
    return (cp >= 0xE000 and cp <= 0xF8FF) or cp >= 0xF0000
end

-- Whether the user's line is empty, from the text before the cursor on the
-- cursor's line. prompt, when known, is the text before the cursor seen
-- at an empty prompt earlier: the same text is empty, more text after it
-- is something typed (such as "echo $ "). Else it goes by how the text
-- ends. Not when ">" follows a space, starts the line, or follows ">", a
-- digit or "&" (a redirect being typed: >>, 2>, &>; a continuation or
-- heredoc prompt), nor at fish's read prompt. A known prompt that has
-- changed since (its folder, branch or clock) still ends the same way:
-- the line must end in the prompt's last character and the blanks after
-- it, and hold that ending as often as the prompt does, so "$ echo 50% "
-- and "$ ls # " aren't taken for an empty "$ ".
function Cowork.line_is_empty(before_cursor, prompt)
    if prompt and prompt ~= "" then
        if before_cursor == prompt then return true end
        if before_cursor:sub(1, #prompt) == prompt then return false end
        local mark = prompt:match("[^\128-\191][\128-\191]* *$")
        if mark and mark:find("%S") then
            local function count(s)
                local n, from = 0, 1
                while true do
                    local _, e = s:find(mark, from, true)
                    if not e then return n end
                    n, from = n + 1, e + 1
                end
            end
            return before_cursor:sub(-#mark) == mark and count(before_cursor) == count(prompt)
        end
    end
    local trimmed = before_cursor:gsub(" +$", "")
    if trimmed == before_cursor then return false end
    if trimmed:sub(-1) == ">" then
        local prev = trimmed:sub(-2, -2)
        if prev == "" or prev:find("[ >&%d]") or trimmed:sub(-5) == "read>" then return false end
    end
    for _, e in ipairs(prompt_ends) do
        if trimmed:sub(-#e) == e then return true end
    end
    return ends_in_icon(trimmed)
end

-- Whether a suggestion can be typed: the line is empty (prompt as for
-- line_is_empty) and nothing the user typed sits under the cursor (they
-- may have moved back to its start).
function Cowork.cursor_ready(before, at, prompt)
    return Cowork.line_is_empty(before, prompt) and (at == "" or at == " ")
end

-- What --suggest sends: text, as a bracketed paste when the shell turned
-- that on, so the line editor inserts it as it is instead of reading keys.
function Cowork.suggest_data(text, bracketed)
    if bracketed then return "\27[200~" .. text .. "\27[201~" end
    return text
end

-- The finished lines of a screen's text (the text format, trimmed) after
-- the byte offset seen. text starts at byte offset base of the whole text
-- (a tail, when it is long); a tail's first, partial line is dropped. The
-- text's last line has no newline: it is the cursor's line. While idle
-- that is the prompt, so only lines before it count, and only once it is
-- drawn; while something runs it is output and counts too. seen past the
-- end means the screen was cleared: all of it is new. Returns the lines,
-- the new seen, whether lines were skipped (the text didn't reach back to
-- seen), and whether the prompt (or running output) is drawn.
function Cowork.unseen(text, base, seen, running)
    if seen > base + #text then seen = 0 end
    local start, skipped = seen - base, false
    if start < 0 then
        start, skipped = text:find("\n", 1, true) or #text, true
    elseif start > 0 and text:sub(start + 1, start + 1) == "\n" then
        -- seen ended inside a line reported while running.
        start = start + 1
    end
    local lines, ends = {}, {}
    local pos = start + 1
    while true do
        local nl = text:find("\n", pos, true)
        if not nl then break end
        lines[#lines + 1] = text:sub(pos, nl - 1)
        ends[#ends + 1] = nl
        pos = nl + 1
    end
    local tail = text:sub(pos)
    local drawn = tail ~= ""
    if running and drawn then
        lines[#lines + 1] = tail
        ends[#ends + 1] = #text
    end
    while #lines > 0 and lines[#lines] == "" do
        lines[#lines], ends[#ends] = nil, nil
    end
    if not running and not drawn then return {}, seen, skipped, false end
    local last = ends[#ends]
    return lines, last and base + last or seen, skipped, drawn
end

-- How much of the text before seen is kept to find seen again.
Cowork.anchor_bytes = 256

-- The text just before offset seen of text (which starts at offset base):
-- up to anchor_bytes of it, what --next reported last.
function Cowork.seen_anchor(text, base, seen)
    local stop = seen - base
    if stop <= 0 or stop > #text then return "" end
    return text:sub(math.max(1, stop - Cowork.anchor_bytes + 1), stop)
end

-- Where seen is in text (which starts at offset base) now. Rex drops the
-- oldest lines once a terminal's scrollback is full, so what was at seen
-- moves toward the start by what was dropped, while new output comes
-- after it. anchor is the text that ended at seen: seen stays when it
-- still ends there, else it moves to the end of the last copy of anchor
-- that ends at or before seen. Returns the offset, or nil when anchor isn't
-- in text (the screen was cleared, or it fell out of the read).
function Cowork.find_seen(text, base, seen, anchor)
    if not anchor or anchor == "" then return seen end
    local limit = math.min(seen - base, #text)
    if limit >= #anchor and text:sub(limit - #anchor + 1, limit) == anchor then
        return base + limit
    end
    local found, from = nil, 1
    while true do
        local s, e = text:find(anchor, from, true)
        if not s or e > limit then break end
        found, from = e, s + 1
    end
    return found and base + found or nil
end

-- Whether a line ends in ^C, which some shells print when the user
-- cancels a line or interrupts a command.
function Cowork.cancelled(lines)
    for _, line in ipairs(lines) do
        if line:find("%^C%s*$") then return true end
    end
    return false
end

-- The last n lines, and how many were left out.
function Cowork.cap_lines(lines, n)
    if #lines <= n then return lines, 0 end
    local kept = {}
    for i = #lines - n + 1, #lines do
        kept[#kept + 1] = lines[i]
    end
    return kept, #lines - n
end

-- This tab's cowork shell's state entry, and the tab's state, or nil and
-- the state. The caller may be the cowork shell itself (the palette moves
-- focus there).
function Cowork.cowork_entry(ctx)
    local st = State.tab_state(ctx)
    for _, e in ipairs(st.entries) do
        local block = e.cowork and e.session_id == ctx.session_id and st.blocks[e.block_id]
        if block and block.window_id == st.window then return e, st end
    end
    return nil, st
end

-- What the cowork shell is doing, for beside status: idle at its prompt, else
-- working, with the program in the foreground.
function Cowork.cowork_state(ctx, block_id)
    local process = core.terminal_call("process", ctx.session_id, block_id)
    if not process then return "unknown", "" end
    if Cowork.shell_idle(process) then return "idle", "" end
    local fg = process.foreground or {}
    return "working", fg.argv0 or fg.name or ""
end

-- Opens the tab's cowork shell on the right of the caller, or finds the one
-- it has. opts: focus (boolean), shell (an argv, for tests; else Rex starts
-- the user's login shell). Returns the block ID and whether it is new.
-- Raises when another pane in the tab is labelled cowork.
function Cowork.open_cowork(ctx, opts)
    local function existing(block_id)
        if opts.focus then core.focus_block(ctx, block_id) end
        return block_id, false
    end
    local entry, st = Cowork.cowork_entry(ctx)
    if entry then return existing(entry.block_id) end
    for _, block in pairs(st.blocks) do
        if block.window_id == st.window and block.label == "cowork" then
            error(
                "a pane labelled cowork that isn't the shared shell is already in this tab; close or rename it first",
                0
            )
        end
    end
    local pct = (M.config or {}).ratio or Config.default_ratio
    local options = { cwd = core.caller_cwd(ctx) }
    if opts.shell then options.command = opts.shell end
    local split = core.split_params("right", pct)
    local created = core.call("session.new_split", {
        session_id = ctx.session_id,
        anchor_id = ctx.block_id,
        direction = split.direction,
        side = split.side,
        ratio = split.ratio,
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
        place = "right",
        cowork = true,
    }
    -- Another call may have opened the tab's shell since this one looked.
    -- Its shell stays, as the user may be typing there, and this one goes.
    local first
    local saved, err = pcall(State.save_state, ctx, st, { entry }, function(entries, blocks)
        for _, e in ipairs(entries) do
            local block = e.cowork and e.session_id == ctx.session_id and blocks[e.block_id]
            if block and e.block_id ~= block_id and block.window_id == st.window then
                first = e.block_id
                error("the tab has a cowork shell already", 0)
            end
        end
        return {}
    end)
    if first then
        local closed, why =
            rex.call("block.close", { session_id = ctx.session_id, block_id = block_id })
        if not closed then
            rex.log("warn", "beside: couldn't close a second cowork shell: " .. tostring(why))
        end
        return existing(first)
    end
    if not saved then core.undo_split(ctx, block_id, err) end
    return block_id, true
end

-- What format's area is to read only the live screen, without the
-- scrollback. Rex Server before the 1.0.2 previews ignores it and gives all
-- of the text.
Cowork.live_screen = { from = { tag = "active", x = 0, y = 0 } }

-- block_id's screen in the vt format with the cursor set, and the
-- screen's height, or nil when they can't be read. Read from its end: Rex
-- refuses a reply over 1 MiB, which a long scrollback exceeds.
local function screen_vt(ctx, block_id)
    local size = core.terminal_call("size", ctx.session_id, block_id)
    if not (size and size.rows) then return nil end
    local vt = Cowork.read_end(
        ctx,
        block_id,
        { format = "vt", extra_cursor = true, area = Cowork.live_screen },
        -- One line more than the screen has: the first may be cut.
        function(text) return select(2, text:gsub("\n", "")) >= size.rows end
    )
    if not vt then return nil end
    return vt, size.rows
end

-- The text before the cursor on its row of a vt screen rows high and the
-- character in the cursor's cell, or nil when they can't be read.
function Cowork.vt_cursor_split(vt, rows)
    local row, col = Cowork.cursor_from_vt(vt)
    local line = row and Cowork.vt_line(vt, row, rows)
    if not line then return nil end
    return Cowork.split_at_cursor(line, col)
end

-- Whether the text before the cursor is want, ignoring trailing blanks.
-- A line longer than the pane is wide wraps, so the rows above the
-- cursor's row are joined in front of it, a few at most.
function Cowork.vt_shows(vt, rows, want)
    local row = Cowork.cursor_from_vt(vt)
    local text = Cowork.vt_cursor_split(vt, rows)
    if not (row and text) then return false end
    want = want:gsub(" +$", "")
    for above = 1, 8 do
        if text:gsub(" +$", "") == want then return true end
        if #text >= #want or row - above < 1 then return false end
        local line = Cowork.vt_line(vt, row - above, rows)
        if not line then return false end
        text = line .. text
    end
    return false
end

-- The text before the cursor on its line in block_id and the character
-- in the cursor's cell, or nil when they can't be read.
function Cowork.cursor_split(ctx, block_id)
    local vt, rows = screen_vt(ctx, block_id)
    if not vt then return nil end
    return Cowork.vt_cursor_split(vt, rows)
end

-- Whether the terminal has a mode on, by its name or DEC private number.
local function mode_on(modes, name, number)
    for _, m in ipairs(modes and modes.modes or {}) do
        if m.name == name or (m.number == number and not m.ansi) then return m.set == true end
    end
    return false
end

-- Keeps before (the text before the cursor at an empty prompt) in the
-- cowork shell's entry as its prompt, so line_is_empty can tell text
-- typed after it from the prompt itself. Sets only prompt, in the entry
-- the file holds under the lock: a cowork_next that saved meanwhile keeps
-- what it saved (seen, pending).
function Cowork.remember_prompt(ctx, st, entry, before)
    if entry.prompt == before then return end
    entry.prompt = before
    -- Only a help: a state file that can't be written doesn't stop anything.
    pcall(State.save_state, ctx, st, {}, function(entries)
        for _, e in ipairs(entries) do
            if e.session_id == ctx.session_id and e.block_id == entry.block_id then
                e.prompt = before
            end
        end
    end)
end

-- Types text at the cowork shell's prompt without Enter, when that is safe:
-- the login shell is at its prompt, its line editor is reading keys (not
-- read or another line-at-a-time reader), and the line is empty. Then it
-- checks that the line shows the text. Returns { typed = true }, with a
-- warning when the line doesn't show it as sent, or { typed = false,
-- reason = WHY }.
function Cowork.cowork_suggest(ctx, text)
    local function refuse(reason) return { typed = false, reason = reason } end
    if type(text) ~= "string" or text == "" then return refuse("nothing to suggest") end
    if Cowork.has_control(text) then
        return refuse("suggestion has a newline or control character")
    end
    local entry, st = Cowork.cowork_entry(ctx)
    if not entry then return refuse("no cowork shell in this tab") end
    local s, b = ctx.session_id, entry.block_id
    local process = core.terminal_call("process", s, b)
    if not (process and Cowork.shell_idle(process)) then
        return refuse("a command or remote session is running there; suggest in chat")
    end
    local input = core.terminal_call("input_mode", s, b)
    if not input or input.canonical ~= false then
        return refuse("the shell is reading a line (read or similar); suggest in chat")
    end
    local before, at = Cowork.cursor_split(ctx, b)
    if not (before and Cowork.cursor_ready(before, at, entry.prompt)) then
        return refuse("the line isn't empty; suggest in chat")
    end
    Cowork.remember_prompt(ctx, st, entry, before)
    local bracketed = mode_on(core.terminal_call("modes", s, b), "bracketed_paste", 2004)
    if not core.terminal_call("write", s, b, { data = Cowork.suggest_data(text, bracketed) }) then
        return refuse("couldn't type into the cowork shell")
    end
    -- The shell draws what it got a moment later.
    local want = before .. text
    for _ = 1, 10 do
        local vt, rows = screen_vt(ctx, b)
        if vt and Cowork.vt_shows(vt, rows, want) then return { typed = true } end
        rex.exec({ "/bin/sleep", "0.1" })
    end
    return {
        typed = true,
        warning = "the line doesn't show the suggestion as sent; check it before pressing Enter",
    }
end

-- The most of a screen's text one look reads, from its end.
Cowork.read_cap = 900000

-- How much of the end of a screen's text a look reads first.
Cowork.first_read = 16384

-- The end of a pane's text (the text format, trimmed and unwrapped) and
-- the byte offset it starts at, as read_end reads it. live: only the live
-- screen, where Rex can (see live_screen).
function Cowork.screen_text(ctx, block_id, enough, from, live)
    local args = {
        format = "text",
        trim = true,
        unwrap = true,
        area = live and Cowork.live_screen or nil,
    }
    return Cowork.read_end(ctx, block_id, args, enough, from)
end

-- The end of what the format method returns for args, and the byte offset
-- it starts at. It reads first_read bytes, or from the offset from when
-- given, then further back, up to read_cap in all, until enough(text, base)
-- holds; all of the text when it fits in one read. Returns nil when the
-- text can't be read.
function Cowork.read_end(ctx, block_id, args, enough, from)
    local s = ctx.session_id
    args.max_bytes = Cowork.first_read
    local reply = core.terminal_call("format", s, block_id, args)
    if not (reply and type(reply.content) == "string") then return nil end
    if not reply.id then return reply.content, 0 end
    local total = reply.total or #reply.content
    -- Each read takes the text from base to the end anew: a part read
    -- before another may end short of a character cut in two.
    local function read(base)
        local parts, offset = {}, base
        for _ = 1, 50 do
            local part = core.terminal_call(
                "blob_read",
                s,
                block_id,
                { id = reply.id, offset = offset, max_bytes = Cowork.read_cap }
            )
            if not (part and type(part.data) == "string") then return nil end
            parts[#parts + 1] = part.data
            offset = offset + #part.data
            if part.eof or part.data == "" then break end
        end
        return table.concat(parts)
    end
    local low = math.max(0, total - Cowork.read_cap)
    local base = math.max(low, math.min(from or total, total - Cowork.first_read))
    while true do
        local text = read(base)
        if not text then return nil end
        if base == low or (enough and enough(text, base)) then return text, base end
        base = math.max(low, total - 4 * (total - base))
    end
end

-- How many lines --next shows at most.
Cowork.next_cap = 200

-- A short checksum of text (djb2), to tell when it changed.
function Cowork.checksum(text)
    local h = 5381
    for i = 1, #text do
        h = (h * 33 + text:byte(i)) % 4294967296
    end
    return h
end

-- One look at the cowork shell for --next. Returns { ready = "yes", header,
-- output } when something new is there to report (and marks it reported),
-- { ready = "no" } when not yet, { ready = "missing" } without a cowork
-- shell. The first look only notes what is there (a login banner). New
-- lines are reported when the shell is back at its prompt, or, while
-- something runs (a long command, ssh), once nothing new came for 3
-- seconds. A full-screen program is named once, not read.
function Cowork.cowork_next(ctx)
    local entry, st = Cowork.cowork_entry(ctx)
    if not entry then return { ready = "missing" } end
    local s, b = ctx.session_id, entry.block_id
    local process, modes = core.terminal_call("process", s, b), core.terminal_call("modes", s, b)
    if not (process and modes) then return { ready = "no" } end
    local idle = Cowork.shell_idle(process)
    local fg = process.foreground or {}
    local program = fg.argv0 or fg.name or "?"
    if modes.screen == "alternate" then
        if entry.fullscreen then return { ready = "no" } end
        entry.fullscreen, entry.pending, entry.pending_since, entry.pending_sum =
            true, nil, nil, nil
        State.save_state(ctx, st, { entry })
        return {
            ready = "yes",
            header = "full-screen program: " .. program .. " (not followed until it exits)",
            output = "",
        }
    end
    local changed = entry.fullscreen ~= nil
    entry.fullscreen = nil
    -- The text from just before what was reported (or, the first time,
    -- with a finished line in it), read further back when that isn't
    -- there: the scrollback may have dropped lines, or been cleared.
    local text, base
    if entry.seen == nil then
        text, base = Cowork.screen_text(ctx, b, function(t) return t:find("\n", 1, true) end)
    else
        text, base = Cowork.screen_text(
            ctx,
            b,
            function(t, at) return Cowork.find_seen(t, at, entry.seen, entry.seen_anchor) end,
            entry.seen - Cowork.anchor_bytes
        )
    end
    if not text then return { ready = "no" } end
    if entry.seen == nil then
        local _, seen = Cowork.unseen(text, base, 0, not idle)
        entry.seen, entry.seen_anchor = seen, Cowork.seen_anchor(text, base, seen)
        if idle and not entry.prompt then
            -- The shell's prompt, while nobody has typed at it yet.
            local before, at = Cowork.cursor_split(ctx, b)
            if before and Cowork.cursor_ready(before, at) then entry.prompt = before end
        end
        State.save_state(ctx, st, { entry })
        return { ready = "no" }
    end
    -- Where the last report ended, found by its text: offsets shift when
    -- the scrollback drops lines. Not there: all of the text is new, or a
    -- tail's earlier lines aren't shown.
    local found = Cowork.find_seen(text, base, entry.seen, entry.seen_anchor)
    local from = found or 0
    local lines, seen, skipped, drawn = Cowork.unseen(text, base, from, not idle)
    -- A command reported as still running that ends without more output
    -- still gets its "finished".
    local ended = idle and drawn and entry.ran
    if #lines == 0 and not ended then
        if not found then
            -- The reported text is gone (clear) and nothing new is there
            -- yet: start again from here, so the same command run again
            -- (the same text in the same place) isn't taken for the old.
            entry.seen, entry.seen_anchor = base, ""
            changed = true
        end
        if changed then State.save_state(ctx, st, { entry }) end
        return { ready = "no" }
    end
    local header = "finished (exit unknown)"
    if not idle then
        local now = os.time()
        -- A progress bar redrawn with \r keeps the offset: its text changes.
        local sum = Cowork.checksum(table.concat(lines, "\n"))
        if entry.pending ~= seen or entry.pending_sum ~= sum then
            entry.pending, entry.pending_since, entry.pending_sum = seen, now, sum
            State.save_state(ctx, st, { entry })
            return { ready = "no" }
        end
        if now - (entry.pending_since or now) < 3 then return { ready = "no" } end
        header = "still running: " .. program .. " (no new output for 3s)"
        entry.ran = true
    else
        entry.ran = nil
        if Cowork.cancelled(lines) then
            header = "cancelled or interrupted (a line ends in ^C; exit unknown)"
        end
    end
    local shown, dropped = Cowork.cap_lines(lines, Cowork.next_cap)
    local out = table.concat(shown, "\n")
    if skipped then
        out = "(earlier lines not shown)\n" .. out
    elseif dropped > 0 then
        out = ("(%d earlier lines not shown)\n"):format(dropped) .. out
    end
    entry.seen, entry.pending, entry.pending_since, entry.pending_sum = seen, nil, nil, nil
    entry.seen_anchor = Cowork.seen_anchor(text, base, seen)
    State.save_state(ctx, st, { entry })
    return { ready = "yes", header = header, output = out }
end

return Cowork
