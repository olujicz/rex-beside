-- A stand-in for Rex at the Lua API level, so rex-beside's pane logic runs
-- without a Rex server (under LuaJIT or Lua 5.1, as CI runs it).
--
-- It models sessions, windows (tabs) with a size in cells and a cell size
-- in pixels, and blocks (panes) with labels, laid out in a binary tree of
-- splits like Rex's: a split has a direction (horizontal: side by side,
-- vertical: one above the other), a ratio (the before side's share) and a
-- before and after node. Rects are fractions of the window, { x, y, w, h }.
-- A terminal's size follows its rect (the window's whole size while it is
-- zoomed), as a real window's would.
--
-- Each block keeps what the terminal methods report, for tests to set:
--   process   the terminal.process reply (default: a shell at its prompt)
--   records   terminal.program_status records ({ state, msg })
--   lines     the screen's text, one string per line (scrollback first)
--   cursor    { line, col }: the cursor's index in lines and column (from 1)
--   modes     the terminal.modes reply (default: none set, primary screen)
--   input     the terminal.input_mode reply (default: canonical)
--   echo      false to leave the screen as it is when written to
--   writes    what terminal.write got, in order
--
-- Usage:
--   local Fake = dofile(repo .. "/tests/fake_rex.lua")
--   local fake = Fake.new()      -- sets the global rex
--   local ctx = fake:session()   -- { session_id, block_id } of a caller
--   ...
--   fake:cleanup()               -- removes fake.tmp
local Fake = {}
Fake.__index = Fake

local terminal = "com.superlogical.terminal"

---------------------------------------------------------------------------
-- JSON: enough of it to round-trip the state file and argv arrays. Objects
-- are written with sorted keys, so the same table always encodes the same.
-- An empty table is an object, as in Rex.

local json = {}

local escapes = {
    ['"'] = '\\"',
    ["\\"] = "\\\\",
    ["\b"] = "\\b",
    ["\f"] = "\\f",
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
}

local function encode_string(s)
    return '"'
        .. s:gsub(
            '[%z\1-\31"\\]',
            function(c) return escapes[c] or ("\\u%04x"):format(c:byte()) end
        )
        .. '"'
end

local function is_array(t)
    local n = #t
    if n == 0 then return false end
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return false end
    end
    return true
end

function json.encode(v)
    local kind = type(v)
    if v == nil then return "null" end
    if kind == "boolean" then return tostring(v) end
    if kind == "number" then
        if v ~= v or v == math.huge or v == -math.huge then error("can't encode " .. v) end
        if v % 1 == 0 and math.abs(v) < 2 ^ 53 then return ("%d"):format(v) end
        return ("%.17g"):format(v)
    end
    if kind == "string" then return encode_string(v) end
    if kind ~= "table" then error("can't encode a " .. kind) end
    local parts = {}
    if is_array(v) then
        for i = 1, #v do
            parts[i] = json.encode(v[i])
        end
        return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do
        if type(k) ~= "string" then error("can't encode a table with " .. type(k) .. " keys") end
        keys[#keys + 1] = k
    end
    table.sort(keys)
    for i, k in ipairs(keys) do
        parts[i] = encode_string(k) .. ":" .. json.encode(v[k])
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

local function utf8_char(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
    if cp < 0x10000 then
        return string.char(
            0xE0 + math.floor(cp / 4096),
            0x80 + math.floor(cp / 64) % 64,
            0x80 + cp % 64
        )
    end
    return string.char(
        0xF0 + math.floor(cp / 262144),
        0x80 + math.floor(cp / 4096) % 64,
        0x80 + math.floor(cp / 64) % 64,
        0x80 + cp % 64
    )
end

function json.decode(text)
    if type(text) ~= "string" then error("json.decode: expected a string", 2) end
    local pos = 1
    local function fail(what) error(("json.decode: %s at byte %d"):format(what, pos), 0) end
    local function skip() pos = text:find("[^ \t\r\n]", pos) or #text + 1 end
    local value
    local function str()
        pos = pos + 1
        local out = {}
        while true do
            local c = text:sub(pos, pos)
            if c == "" then fail("unterminated string") end
            if c == '"' then
                pos = pos + 1
                return table.concat(out)
            end
            if c == "\\" then
                local e = text:sub(pos + 1, pos + 1)
                local simple =
                    { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\" }
                if e == "/" then
                    out[#out + 1] = "/"
                    pos = pos + 2
                elseif simple[e] then
                    out[#out + 1] = simple[e]
                    pos = pos + 2
                elseif e == "u" then
                    local cp = tonumber(text:sub(pos + 2, pos + 5), 16)
                    if not cp then fail("bad \\u escape") end
                    pos = pos + 6
                    if cp >= 0xD800 and cp < 0xDC00 and text:sub(pos, pos + 1) == "\\u" then
                        local lo = tonumber(text:sub(pos + 2, pos + 5), 16)
                        if lo and lo >= 0xDC00 and lo < 0xE000 then
                            cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
                            pos = pos + 6
                        end
                    end
                    out[#out + 1] = utf8_char(cp)
                else
                    fail("bad escape")
                end
            elseif c:byte() < 32 then
                fail("control character in string")
            else
                local stop = text:find('["\\%z\1-\31]', pos) or #text + 1
                out[#out + 1] = text:sub(pos, stop - 1)
                pos = stop
            end
        end
    end
    function value()
        skip()
        local c = text:sub(pos, pos)
        if c == "{" then
            pos = pos + 1
            local obj = {}
            skip()
            if text:sub(pos, pos) == "}" then
                pos = pos + 1
                return obj
            end
            while true do
                skip()
                if text:sub(pos, pos) ~= '"' then fail("expected a key") end
                local k = str()
                skip()
                if text:sub(pos, pos) ~= ":" then fail("expected :") end
                pos = pos + 1
                obj[k] = value()
                skip()
                local d = text:sub(pos, pos)
                pos = pos + 1
                if d == "}" then return obj end
                if d ~= "," then fail("expected , or }") end
            end
        elseif c == "[" then
            pos = pos + 1
            local arr = {}
            skip()
            if text:sub(pos, pos) == "]" then
                pos = pos + 1
                return arr
            end
            while true do
                arr[#arr + 1] = value()
                skip()
                local d = text:sub(pos, pos)
                pos = pos + 1
                if d == "]" then return arr end
                if d ~= "," then fail("expected , or ]") end
            end
        elseif c == '"' then
            return str()
        end
        for _, word in ipairs({ "true", "false", "null" }) do
            if text:sub(pos, pos + #word - 1) == word then
                pos = pos + #word
                if word == "null" then return nil end
                return word == "true"
            end
        end
        local num = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
        if num and num ~= "" and num ~= "-" then
            pos = pos + #num
            return tonumber(num) or fail("bad number")
        end
        fail("unexpected " .. (c == "" and "end" or c))
    end
    local result = value()
    skip()
    if pos <= #text then fail("trailing text") end
    return result
end

---------------------------------------------------------------------------
-- rex.exec: runs argv for real through /bin/sh (mkdir, sleep, git, ...).

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return "" end
    local text = f:read("*a")
    f:close()
    return text
end

function Fake:exec(argv, opts)
    opts = opts or {}
    self.n = self.n + 1
    local err = ("%s/exec.%d.err"):format(self.tmp, self.n)
    local input = "/dev/null"
    if opts.stdin then
        input = ("%s/exec.%d.in"):format(self.tmp, self.n)
        local f = assert(io.open(input, "w"))
        f:write(opts.stdin)
        f:close()
    end
    local env = { "env" }
    if opts.clear_env then env[#env + 1] = "-i" end
    for k, v in pairs(opts.env or {}) do
        if v == false then
            env[#env + 1] = "-u " .. quote(k)
        else
            env[#env + 1] = quote(k .. "=" .. v)
        end
    end
    local words = {}
    for i, a in ipairs(argv) do
        words[i] = quote(a)
    end
    local cmd = ("%s exec %s %s <%s 2>%s"):format(
        opts.cwd and ("cd " .. quote(opts.cwd) .. " &&") or "",
        table.concat(env, " "),
        table.concat(words, " "),
        quote(input),
        quote(err)
    )
    local pipe = assert(io.popen("(" .. cmd .. "); printf '\\n%d' $?", "r"))
    local out = pipe:read("*a")
    pipe:close()
    local stdout, code = out:match("^(.*)\n(%d+)$")
    code = tonumber(code) or 127
    local stderr = read_file(err)
    os.remove(err)
    if input ~= "/dev/null" then os.remove(input) end
    return { ok = code == 0, code = code, stdout = stdout or "", stderr = stderr }
end

---------------------------------------------------------------------------
-- The model.

local function find_leaf(node, id, parent)
    if node.block then
        if node.block == id then return node, parent end
        return nil
    end
    local found, p = find_leaf(node.before, id, node)
    if found then return found, p end
    return find_leaf(node.after, id, node)
end

local function has_leaf(node, id) return find_leaf(node, id) ~= nil end

-- Takes the leaf for id out of w's tiled layout, collapsing its parent
-- split. Returns false (changing nothing) when it is the only leaf.
local function detach_leaf(w, id)
    local leaf, parent = find_leaf(w.root, id)
    if not (leaf and parent) then return false end
    local keep = parent.before == leaf and parent.after or parent.before
    for k in pairs(parent) do
        parent[k] = nil
    end
    for k, v in pairs(keep) do
        parent[k] = v
    end
    return true
end

-- Splits the leaf for anchor_id so block_id sits on side of it.
local function insert_leaf(w, anchor_id, block_id, direction, side, ratio)
    local leaf = find_leaf(w.root, anchor_id)
    local old, new = { block = anchor_id }, { block = block_id }
    leaf.block = nil
    leaf.direction, leaf.ratio = direction, ratio
    if side == "after" then
        leaf.before, leaf.after = old, new
    else
        leaf.before, leaf.after = new, old
    end
end

-- The floating layer of w holding block_id, and its index.
local function layer_in(w, block_id)
    for i, layer in ipairs(w.layers or {}) do
        if layer.block == block_id then return layer, i end
    end
end

-- Calls fn(node, rect) for every node, with its rect as fractions.
local function walk(node, rect, fn)
    fn(node, rect)
    if node.block then return end
    local x, y, w, h = rect[1], rect[2], rect[3], rect[4]
    local r = node.ratio
    if node.direction == "horizontal" then
        walk(node.before, { x, y, w * r, h }, fn)
        walk(node.after, { x + w * r, y, w * (1 - r), h }, fn)
    else
        walk(node.before, { x, y, w, h * r }, fn)
        walk(node.after, { x, y + h * r, w, h * (1 - r) }, fn)
    end
end

-- A new fake, installed as the global rex. opts.tmp: a folder to use
-- (default: a new one from mktemp, removed by cleanup).
function Fake.new(opts)
    opts = opts or {}
    local self = setmetatable({
        sessions = {},
        session_order = {},
        n = 0,
        calls = {},
        actions = {},
        logs = {},
        cwd = os.getenv("HOME") or "/",
        instance = "instance-1",
    }, Fake)
    if opts.tmp then
        self.tmp = opts.tmp
    else
        local pipe = assert(io.popen("mktemp -d 2>/dev/null || mktemp -d -t rexfake"))
        self.tmp = pipe:read("*l")
        pipe:close()
        self.own_tmp = true
    end
    assert(self.tmp and self.tmp ~= "", "no temp folder")
    self.rex = self:make_rex()
    rex = self.rex
    return self
end

function Fake:cleanup()
    if self.own_tmp and self.tmp:match("^/.+/.") then os.execute("rm -rf " .. quote(self.tmp)) end
end

function Fake:next_id(prefix)
    self.n = self.n + 1
    return ("%s-%d"):format(prefix, self.n)
end

-- A new session with one tab holding one terminal. opts: cols and rows of
-- the window (default 300 x 60), cw and ch (a cell in pixels, default 8 x
-- 16), label. Returns a context like an action's: { session_id, block_id }.
function Fake:session(opts)
    opts = opts or {}
    local s = { id = self:next_id("session"), windows = {}, blocks = {}, order = {} }
    self.sessions[s.id] = s
    self.session_order[#self.session_order + 1] = s.id
    local block_id = self:window(s.id, opts)
    return { session_id = s.id, block_id = block_id }
end

-- A new tab in session_id with one terminal; returns its block ID.
function Fake:window(session_id, opts)
    opts = opts or {}
    local s = self.sessions[session_id]
    local w = {
        id = self:next_id("window"),
        cols = opts.cols or 300,
        rows = opts.rows or 60,
        cw = opts.cw or 8,
        ch = opts.ch or 16,
    }
    s.windows[#s.windows + 1] = w
    local b = self:new_block(s, w, { label = opts.label })
    w.root = { block = b.id }
    return b.id
end

function Fake:new_block(s, w, spec)
    local b = {
        id = self:next_id("block"),
        session = s,
        window = w,
        label = spec.label,
        flavor = spec.flavor or (terminal .. ".shell"),
        options = spec.options or {},
        records = {},
        writes = {},
        lines = {},
    }
    b.process = {
        child = { pid = self.n, name = "sh" },
        foreground = { pid = self.n, name = "sh", argv0 = "sh", cwd = b.options.cwd or self.cwd },
    }
    s.blocks[b.id] = b
    s.order[#s.order + 1] = b.id
    return b
end

-- Restarts the server as Rex does: every pane keeps its ID, label and text,
-- with a shell at its prompt, under login, where its program ran.
function Fake:restart()
    self.instance = self:next_id("instance")
    for _, s in pairs(self.sessions) do
        for _, b in pairs(s.blocks) do
            local login = { pid = self:next_id("pid"), name = "login" }
            b.records = {}
            b.process = {
                child = login,
                ancestors = { login },
                foreground = {
                    pid = self:next_id("pid"),
                    name = "fish",
                    argv0 = "-fish",
                    cwd = self.cwd,
                },
            }
        end
    end
end

-- Makes this a Rex with rex.exec.session (Server 1.1.0), whose programs run like
-- rex.exec's with their output as a terminal shows it. Sets remote_execs to
-- the argvs it ran.
function Fake:add_session_exec()
    self.remote_execs = {}
    self.rex.exec = setmetatable({
        session = function(argv, opts)
            self.remote_execs[#self.remote_execs + 1] = argv
            local r = self:exec(argv, opts)
            local output = (r.stdout .. r.stderr):gsub("%z", ""):gsub("\n", "\r\n")
            return {
                ok = r.ok,
                code = r.code,
                output = output,
                timed_out = false,
                truncated = false,
            }
        end,
    }, { __call = function(_, argv, opts) return self:exec(argv, opts) end })
end

-- The block with this ID in any session, or nil.
function Fake:block(id)
    for _, s in pairs(self.sessions) do
        if s.blocks[id] then return s.blocks[id] end
    end
end

-- Block ID -> rect for every block in block_id's window.
function Fake:rects(block_id)
    local w = self:block(block_id).window
    local out = {}
    walk(w.root, { 0, 0, 1, 1 }, function(node, rect)
        if node.block then out[node.block] = rect end
    end)
    return out
end

-- A block's rect in whole percent, as "x y w h" (as test_layouts.sh shows).
function Fake:geometry(block_id)
    local r = self:rects(block_id)[block_id]
    if not r then return nil end
    local parts = {}
    for i = 1, 4 do
        parts[i] = math.floor(r[i] * 100 + 0.5)
    end
    return table.concat(parts, " ")
end

-- The floating layer holding block_id, or nil.
function Fake:layer_of(block_id)
    local b = self:block(block_id)
    return b and (layer_in(b.window, block_id))
end

-- The live block with this label in the caller's window, or nil.
function Fake:labelled(ctx, label)
    local w = self:block(ctx.block_id).window
    for _, id in ipairs(self.sessions[ctx.session_id].order) do
        local b = self.sessions[ctx.session_id].blocks[id]
        if b and b.window == w and b.label == label then return b end
    end
end

-- Splits a pane next to anchor_id the way session.new_split does; returns
-- the new block. For tests making panes rex-beside didn't open.
function Fake:split(anchor_id, spec)
    local reply = assert(self:new_split({
        session_id = self:block(anchor_id).session.id,
        anchor_id = anchor_id,
        direction = spec.direction or "horizontal",
        side = spec.side or "after",
        ratio = spec.ratio or 0.5,
        layout = { block = { label = spec.label } },
    }))
    return self:block(reply.block_ids[1])
end

-- The calls made with method, in order.
function Fake:calls_of(method)
    local out = {}
    for _, c in ipairs(self.calls) do
        if c.method == method then out[#out + 1] = c.params end
    end
    return out
end

---------------------------------------------------------------------------
-- API methods: each returns a result, or nil and an error.

local api = {}

function api.server_status(self) return { instance_id = self.instance } end

function api.session_list(self)
    local sessions = {}
    for _, id in ipairs(self.session_order) do
        if self.sessions[id] then sessions[#sessions + 1] = { session_id = id } end
    end
    return { sessions = sessions }
end

local function session_of(self, p)
    local s = self.sessions[p.session_id]
    if not s then return nil, "no such session: " .. tostring(p.session_id) end
    return s
end

local function block_of(self, p)
    local s, err = session_of(self, p)
    if not s then return nil, err end
    local b = s.blocks[p.block_id]
    if not b then return nil, "no such block: " .. tostring(p.block_id) end
    return b
end

function api.session_list_blocks(self, p)
    local s, err = session_of(self, p)
    if not s then return nil, err end
    local blocks = {}
    for _, id in ipairs(s.order) do
        local b = s.blocks[id]
        if b then
            blocks[#blocks + 1] = {
                block_id = b.id,
                window_id = b.window.id,
                label = b.label,
                creator_name = terminal,
            }
        end
    end
    return { blocks = blocks }
end

local function view_node(node, rect)
    if node.block then return { block_id = node.block, rect = rect } end
    local x, y, w, h = rect[1], rect[2], rect[3], rect[4]
    local r = node.ratio
    local before, after
    if node.direction == "horizontal" then
        before, after = { x, y, w * r, h }, { x + w * r, y, w * (1 - r), h }
    else
        before, after = { x, y, w, h * r }, { x, y + h * r, w, h * (1 - r) }
    end
    return {
        rect = rect,
        split = {
            direction = node.direction,
            ratio = r,
            before = view_node(node.before, before),
            after = view_node(node.after, after),
        },
    }
end

function api.session_view(self, p)
    local s, err = session_of(self, p)
    if not s then return nil, err end
    local windows = {}
    for _, w in ipairs(s.windows) do
        local blocks = {}
        walk(w.root, { 0, 0, 1, 1 }, function(node)
            if node.block then
                blocks[#blocks + 1] = { block_id = node.block, label = s.blocks[node.block].label }
            end
        end)
        local layers = { { layout = view_node(w.root, { 0, 0, 1, 1 }), blocks = blocks } }
        for _, layer in ipairs(w.layers or {}) do
            layers[#layers + 1] = {
                layer_id = layer.id,
                kind = "floating",
                state = layer.state == "minimized" and "minimized" or nil,
                bounds = layer.bounds,
                blocks = { { block_id = layer.block, label = s.blocks[layer.block].label } },
            }
        end
        windows[#windows + 1] = {
            window_id = w.id,
            zoomed_block_id = w.zoomed_block_id,
            layers = layers,
        }
    end
    return { session_id = s.id, windows = windows }
end

function Fake:new_split(p)
    local anchor, err = block_of(self, { session_id = p.session_id, block_id = p.anchor_id })
    if not anchor then return nil, err end
    if p.direction ~= "horizontal" and p.direction ~= "vertical" then
        return nil, "bad direction: " .. tostring(p.direction)
    end
    if p.side ~= "before" and p.side ~= "after" then
        return nil, "bad side: " .. tostring(p.side)
    end
    local ratio = p.ratio or 0.5
    if ratio <= 0 or ratio >= 1 then return nil, "bad ratio: " .. tostring(ratio) end
    local spec = (p.layout and p.layout.block) or {}
    local s, w = anchor.session, anchor.window
    local b = self:new_block(s, w, spec)
    insert_leaf(w, anchor.id, b.id, p.direction, p.side, ratio)
    if p.focus then s.focused = b.id end
    return { block_ids = { b.id } }
end

function api.session_new_split(self, p) return self:new_split(p) end

function api.block_close(self, p)
    local b, err = block_of(self, p)
    if not b then return nil, err end
    -- Set refuse_close on a block to make closing it fail.
    if b.refuse_close then return nil, "refused to close " .. b.id end
    local s, w = b.session, b.window
    local _, layer_at = layer_in(w, b.id)
    if layer_at then
        table.remove(w.layers, layer_at)
    elseif not detach_leaf(w, b.id) then
        -- The tab's last pane: the tab goes too.
        for i, x in ipairs(s.windows) do
            if x == w then table.remove(s.windows, i) end
        end
    end
    if w.zoomed_block_id == b.id then w.zoomed_block_id = nil end
    s.blocks[b.id] = nil
    b.closed = true
    return { closed = true }
end

local function window_of(s, id)
    for _, w in ipairs(s.windows) do
        if w.id == id then return w end
    end
end

function api.session_new_layer(self, p)
    local s, err = session_of(self, p)
    if not s then return nil, err end
    local w = window_of(s, p.window_id)
    if not w then return nil, "no such window: " .. tostring(p.window_id) end
    local spec = (p.layout and p.layout.block) or {}
    local b = self:new_block(s, w, spec)
    local layer = { id = self:next_id("layer"), bounds = p.bounds, state = "normal", block = b.id }
    w.layers = w.layers or {}
    w.layers[#w.layers + 1] = layer
    if p.focus then s.focused = b.id end
    return { layer_id = layer.id, block_ids = { b.id } }
end

-- The layer with this ID in s, and its window and index.
local function find_layer(s, id)
    for _, w in ipairs(s.windows) do
        for i, layer in ipairs(w.layers or {}) do
            if layer.id == id then return layer, w, i end
        end
    end
end

function api.session_set_layer_state(self, p)
    local s, err = session_of(self, p)
    if not s then return nil, err end
    local layer = find_layer(s, p.layer_id)
    if not layer then return nil, "no such layer: " .. tostring(p.layer_id) end
    if p.state ~= "normal" and p.state ~= "minimized" then
        return nil, "bad state: " .. tostring(p.state)
    end
    layer.state = p.state
    if p.focus then s.focused = layer.block end
    return {}
end

function api.session_close_layer(self, p)
    local s, err = session_of(self, p)
    if not s then return nil, err end
    local layer, w, i = find_layer(s, p.layer_id)
    if not layer then return nil, "no such layer: " .. tostring(p.layer_id) end
    table.remove(w.layers, i)
    local b = s.blocks[layer.block]
    s.blocks[layer.block] = nil
    if b then b.closed = true end
    return {}
end

function api.session_float_block(self, p)
    local b, err = block_of(self, p)
    if not b then return nil, err end
    local w = b.window
    if layer_in(w, b.id) then return nil, "block is already floating: " .. b.id end
    if not detach_leaf(w, b.id) then return nil, "cannot float a tab's only pane" end
    if w.zoomed_block_id == b.id then w.zoomed_block_id = nil end
    local layer = { id = self:next_id("layer"), bounds = p.bounds, state = "normal", block = b.id }
    w.layers = w.layers or {}
    w.layers[#w.layers + 1] = layer
    return { layer_id = layer.id }
end

function api.session_move_block(self, p)
    local b, err = block_of(self, p)
    if not b then return nil, err end
    local anchor
    anchor, err = block_of(self, { session_id = p.session_id, block_id = p.anchor_block_id })
    if not anchor then return nil, err end
    local w = b.window
    if anchor.window ~= w then return nil, "anchor is in another tab" end
    if anchor.id == b.id then return nil, "cannot anchor a block to itself" end
    if p.direction ~= "horizontal" and p.direction ~= "vertical" then
        return nil, "bad direction: " .. tostring(p.direction)
    end
    if p.side ~= "before" and p.side ~= "after" then
        return nil, "bad side: " .. tostring(p.side)
    end
    local ratio = p.ratio or 0.5
    if ratio <= 0 or ratio >= 1 then return nil, "bad ratio: " .. tostring(ratio) end
    if not has_leaf(w.root, anchor.id) then return nil, "anchor is not tiled: " .. anchor.id end
    local layer, layer_at = layer_in(w, b.id)
    -- Rex moves only a block it shows: restore a minimized float first.
    if layer and layer.state == "minimized" then return nil, "block is not visible: " .. b.id end
    if layer_at then
        -- Leaving a floating layer empties it, so the layer goes.
        table.remove(w.layers, layer_at)
    elseif not detach_leaf(w, b.id) then
        return nil, "cannot move a tab's only pane"
    end
    insert_leaf(w, anchor.id, b.id, p.direction, p.side, ratio)
    return {}
end

function api.session_resize_pane(self, p)
    local s, err = session_of(self, p)
    if not s then return nil, err end
    local b = s.blocks[p.before_block_id]
    if not (b and s.blocks[p.after_block_id]) then return nil, "no such block" end
    -- The innermost split of direction with one block on each side.
    local function innermost(node)
        if node.block then return nil end
        local found = innermost(node.before) or innermost(node.after)
        if found then return found end
        if
            node.direction == p.direction
            and has_leaf(node.before, p.before_block_id)
            and has_leaf(node.after, p.after_block_id)
        then
            return node
        end
    end
    local split = innermost(b.window.root)
    if not split then return nil, "no split between those blocks" end
    split.ratio = p.ratio
    return {}
end

function api.session_focus_block(self, p)
    local b, err = block_of(self, p)
    if not b then return nil, err end
    b.session.focused = b.id
    return {}
end

function api.session_zoom_block(self, p)
    local b, err = block_of(self, p)
    if not b then return nil, err end
    b.window.zoomed_block_id = b.window.zoomed_block_id ~= b.id and b.id or nil
    return {}
end

---------------------------------------------------------------------------
-- Terminal methods: com.superlogical.terminal.<method> with args.

local term = {}

function Fake:size_of(b)
    local w = b.window
    local r = { 0, 0, 1, 1 }
    if w.zoomed_block_id ~= b.id then r = self:rects(b.id)[b.id] end
    return {
        columns = math.floor(r[3] * w.cols + 0.5),
        rows = math.floor(r[4] * w.rows + 0.5),
        cell_width_px = w.cw,
        cell_height_px = w.ch,
    }
end

function term.size(self, b) return self:size_of(b) end

function term.process(_, b) return b.process end

function term.program_status(_, b) return { records = b.records } end

function term.modes(_, b) return b.modes or { modes = {}, screen = "primary" } end

function term.input_mode(_, b) return b.input or { canonical = true } end

function term.ports(_, b) return { status = "ok", ports = b.ports or {}, processes = {} } end

-- The vt format with the cursor: every line, at least a screen's worth (only
-- the screen's when live), and the cursor's position as a CSI H on the last
-- line.
local function vt_text(self, b, live)
    local rows = self:size_of(b).rows
    local lines = {}
    for i, line in ipairs(b.lines) do
        lines[i] = line
    end
    while #lines < rows do
        lines[#lines + 1] = ""
    end
    local cursor = b.cursor or { #b.lines, #(b.lines[#b.lines] or "") + 1 }
    local row = cursor[1] - (#lines - rows)
    return table.concat(lines, "\n", live and #lines - rows + 1 or 1)
        .. ("\27[%d;%dH"):format(row, cursor[2])
end

-- The text format, trimmed: no blank lines at the end. live: only the
-- screen's lines.
local function plain_text(self, b, live)
    local n = #b.lines
    while n > 0 and b.lines[n]:match("^%s*$") do
        n = n - 1
    end
    local lines = {}
    for i = live and math.max(1, #b.lines - self:size_of(b).rows + 1) or 1, n do
        lines[#lines + 1] = b.lines[i]
    end
    return table.concat(lines, "\n")
end

-- Set areas to make this a Rex that knows format's area (Server 1.1.0), of which it
-- takes only the live screen; an older one ignores it. Like Rex, it refuses
-- a reply over 1 MiB.
function term.format(self, b, args)
    local live = self.areas and args.area ~= nil
    if live then
        assert(
            json.encode(args.area) == '{"from":{"tag":"active","x":0,"y":0}}',
            "the fake knows only the live screen's area"
        )
    end
    local text
    if args.format == "vt" then
        text = vt_text(self, b, live)
    elseif args.format == "text" then
        text = plain_text(self, b, live)
    else
        return nil, "unsupported format: " .. tostring(args.format)
    end
    local cap = args.max_bytes
    if not cap and #text > 1048576 then return nil, "control response exceeds 1048576 bytes" end
    if cap and #text > cap then
        b.blob = text
        return { content = text:sub(1, cap), id = "blob-" .. b.id, total = #text }
    end
    return { content = text }
end

function term.blob_read(_, b, args)
    if not b.blob or args.id ~= "blob-" .. b.id then return nil, "no such blob" end
    local from = (args.offset or 0) + 1
    local data = b.blob:sub(from, from + (args.max_bytes or #b.blob) - 1)
    return { data = data, eof = from + #data > #b.blob }
end

function term.write(_, b, args)
    b.writes[#b.writes + 1] = args.data
    if b.echo == false then return {} end
    local text = args.data:gsub("\27%[20[01]~", "")
    local cursor = b.cursor or { math.max(#b.lines, 1), #(b.lines[#b.lines] or "") + 1 }
    local line = b.lines[cursor[1]] or ""
    line = line .. (" "):rep(cursor[2] - 1 - #line)
    b.lines[cursor[1]] = line:sub(1, cursor[2] - 1) .. text .. line:sub(cursor[2])
    b.cursor = { cursor[1], cursor[2] + #text }
    return {}
end

---------------------------------------------------------------------------

function Fake:call(method, params)
    self.calls[#self.calls + 1] = { method = method, params = params }
    -- Set refuse[METHOD] to an error message to make every call of it fail.
    if self.refuse and self.refuse[method] then return nil, self.refuse[method] end
    local name = method:match("^" .. terminal:gsub("%.", "%%.") .. "%.(.+)$")
    if name then
        local fn = term[name]
        if not fn then return nil, "unknown method " .. method end
        local b, err = block_of(self, params)
        if not b then return nil, err end
        local result, why = fn(self, b, params.args or {})
        -- How much screen text (not vt) the module has read, for tests of
        -- how much it reads.
        if result and (params.args or {}).format ~= "vt" then
            self.bytes_read = (self.bytes_read or 0) + #(result.content or result.data or "")
        end
        return result, why
    end
    local fn = api[method:gsub("%.", "_")]
    if not fn then return nil, "unknown method " .. method end
    return fn(self, params or {})
end

function Fake:make_rex()
    local fake = self
    return {
        call = function(method, params) return fake:call(method, params) end,
        exec = function(argv, opts) return fake:exec(argv, opts) end,
        action = function(spec) fake.actions[spec.name] = spec end,
        log = function(level, message) fake.logs[#fake.logs + 1] = { level, message } end,
        json = json,
        layout = { block = function(spec) return { block = spec } end },
        ui = {
            input = function() return nil, "cancelled" end,
            pick = function() return nil, "cancelled" end,
        },
    }
end

Fake.json = json

return Fake
