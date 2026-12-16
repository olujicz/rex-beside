-- bin/beside's client: run by `rex do` in the caller's pane, it calls a
-- rex-beside action and prints its result. Its words arrive on stdin, each
-- ended by a NUL, so they arrive exactly as given: the action, then what to
-- print (result fields, one per line, or one @printer below), then --, then
-- KEY VALUE pairs. A KEY ending in [] adds VALUE to a list, which the
-- action gets as a JSON array. Errors go to stderr as "beside: ...".
-- BESIDE_VERSION and BESIDE_PROTOCOL come from bin/beside;
-- REX_BESIDE_SCRIPT, for tests and the demo, names a Lua script that
-- defines the actions instead of the module loaded in Rex.

local words = {}
for w in io.read("*a"):gmatch("([^%z]*)%z") do
    words[#words + 1] = w
end
local action, fields, i = words[1], {}, 2
while words[i] and words[i] ~= "--" do
    fields[#fields + 1] = words[i]
    i = i + 1
end
local args, lists = {}, {}
for j = i + 1, #words, 2 do
    local key, value = words[j], words[j + 1]
    local list = key:match("^(.*)%[%]$")
    if list then
        lists[list] = lists[list] or {}
        table.insert(lists[list], value)
    else
        args[key] = value
    end
end
for key, list in pairs(lists) do
    args[key] = rex.json.encode(list)
end

local function fail(message, status)
    io.stderr:write("beside: ", message, "\n")
    os.exit(status or 1)
end
local function no_pane(label)
    fail("no pane labelled " .. label .. " that rex-beside opened in this tab")
end

local setup = 'add require("rex-beside").setup{} to your Rex init.lua, or run rex config reload'
local script = os.getenv("REX_BESIDE_SCRIPT")
if script and script ~= "" and not pcall(dofile, script) then fail(setup) end
local version = os.getenv("BESIDE_VERSION") or ""
-- Versions may differ (a patch release before rex config reload); the
-- protocol may not.
local function check_protocol(info)
    if info.protocol ~= tonumber(os.getenv("BESIDE_PROTOCOL")) then
        local loaded = info.version and info.version ~= version and info.version .. "," or "older,"
        fail(
            "the rex-beside module loaded in Rex is "
                .. loaded
                .. " but this command is "
                .. version
                .. "; run rex config reload, or update the module"
        )
    end
end

-- call(NAME, ARGS): the action's result, its note printed on stderr.
local function call(name, call_args)
    local result, err = rex.invoke(name, call_args)
    if not result then
        err = tostring(err)
        if err:find("defines no action", 1, true) then fail(setup) end
        -- An older module may reject what this command sends; say so then.
        local info = name ~= "beside_info" and rex.invoke("beside_info", {})
        if type(info) == "table" then check_protocol(info) end
        fail(err)
    end
    if type(result) ~= "table" then result = {} end
    check_protocol(result)
    if result.note then io.stderr:write("beside: ", tostring(result.note), "\n") end
    return result
end

-- text(VALUE): a field as text, a list's items one per line.
local function text(value)
    if type(value) == "table" then return table.concat(value, "\n") end
    return value == nil and "" or tostring(value)
end

-- rows(TEXT): TEXT's lines split at tabs, as $(...) and awk -F '\t' would
-- (trailing newlines dropped). Empty when TEXT is.
local function rows(s)
    s = text(s):gsub("\n+$", "")
    local out = {}
    if s == "" then return out end
    for line in (s .. "\n"):gmatch("([^\n]*)\n") do
        local cells = {}
        for cell in (line .. "\t"):gmatch("([^\t]*)\t") do
            cells[#cells + 1] = cell
        end
        out[#out + 1] = setmetatable(cells, { __index = function() return "" end })
    end
    return out
end

-- Printers for results that need more than their fields printed. Each
-- gets the result and the arguments.
local printers = {}

-- beside status: a table (with the ports a pane's programs listen on
-- before its detail), or one line when the tab has none.
function printers.status(result)
    local list = rows(result.report)
    if #list == 0 then
        if args.label then no_pane(args.label) end
        print("no side panes in this tab")
    end
    for _, r in ipairs(list) do
        local hidden = r[5] == "hidden" and "[hidden] " or ""
        local ports = r[7] ~= "" and r[7] .. " " or ""
        io.write(string.format("%-14s %-9s %s %s%s%s\n", r[1], r[2], r[4], hidden, ports, r[3]))
    end
end

-- beside close LABEL: fails when it closed nothing.
function printers.close(result)
    if args.label and text(result.closed) == "0" then no_pane(args.label) end
end

-- beside doctor --features: a table.
function printers.features(result)
    local list = rows(result.features)
    if #list == 0 then
        fail(
            "the rex-beside module loaded in Rex is older than this command ("
                .. version
                .. "); run rex config reload, or update the module"
        )
    end
    for _, r in ipairs(list) do
        io.write(string.format("%-10s %-4s %s\n", r[1], r[2], r[3]))
    end
end

-- beside agents: numbered rows of program, state, since, session, folder,
-- branch, relation and detail; the row number is what --peek takes. With
-- --peek, the screen, or exit 2 with why not.
function printers.agents(result)
    if args.peek then
        local usage = text(result.usage):match("^[^\n]*")
        if usage ~= "" then fail(usage, 2) end
        local peek = text(result.peek):gsub("\n+$", "")
        if peek ~= "" then print(peek) end
        return
    end
    local list = rows(result.report)
    if #list == 0 then print("no other agents") end
    for n, r in ipairs(list) do
        local line = string.format(
            "%-2s %-9s %-8s %-4s %-15s %s  %s  %s",
            n,
            r[1],
            r[2],
            r[7],
            r[3],
            r[4],
            r[5],
            r[6]
        )
        line = line:gsub(" +$", "")
        if r[8] ~= "" then line = line .. "  " .. r[8] end
        print(line)
    end
end

-- beside handoff and resume: block ID, agent and title on one line.
function printers.pane(result)
    local s = text(result.block_id) .. "\n" .. text(result.agent) .. "\n" .. text(result.title)
    print((s:gsub("\n+$", ""):gsub("\n", "\t")))
end

-- beside suggest: exit 3 when refused, 4 when typed but not shown as sent.
function printers.suggest(result)
    if text(result.typed) == "true" then
        local warning = text(result.warning)
        if warning ~= "" then fail(warning, 4) end
        return
    end
    fail(text(result.reason), 3)
end

-- beside next: what happened, or exit 100 when nothing has yet.
function printers.next(result)
    local ready = text(result.ready)
    if ready == "missing" then fail("no cowork shell in this tab") end
    if ready ~= "yes" then os.exit(100) end
    local s = (text(result.header) .. "\n" .. text(result.output)):gsub("\n+$", "")
    if s ~= "" then print(s) end
end

-- A brief needs a module that can take one.
if action == "beside_handoff" and args.brief then
    if text(call("beside_info", {}).brief_handoff) ~= "true" then
        fail("the Rex module does not support --brief; reload or update rex-beside")
    end
end

local result = call(action, args)
local printer = fields[1] and printers[fields[1]:match("^@(.*)") or ""]
if printer then
    printer(result)
else
    for _, field in ipairs(fields) do
        io.write(text(result[field]), "\n")
    end
end
