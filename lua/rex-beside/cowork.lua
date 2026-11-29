-- rex-beside: The cowork shell, a shared shell on the left where the user runs
-- commands, an agent types suggestions without running them, and the agent
-- hears what happened. Everything is read from outside the shell.
local core = require("rex-beside.core")
local I = core.I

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
