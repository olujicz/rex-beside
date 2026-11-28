-- Runs tests/unit.lua without Rex, under plain Lua 5.1 or LuaJIT, with a
-- small stand-in for rex.json. Usage: luajit tests/unit_offline.lua REPO
-- Prints "ok" when every assertion holds.
local repo = assert(arg[1], "usage: unit_offline.lua REPO")

local encode
local function encode_string(s)
    local escapes =
        { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
    return '"'
        .. s:gsub('["\\%c]', function(c) return escapes[c] or ("\\u%04x"):format(c:byte()) end)
        .. '"'
end
encode = function(v)
    local t = type(v)
    if t == "nil" then return "null" end
    if t == "boolean" or t == "number" then return tostring(v) end
    if t == "string" then return encode_string(v) end
    assert(t == "table", "cannot encode " .. t)
    if #v > 0 then
        local parts = {}
        for i = 1, #v do
            parts[i] = encode(v[i])
        end
        return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do
        keys[#keys + 1] = tostring(k)
    end
    table.sort(keys)
    local parts = {}
    for i, k in ipairs(keys) do
        parts[i] = encode_string(k) .. ":" .. encode(v[k])
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

local function decode(text)
    local pos = 1
    local function ws() pos = text:find("[^ \t\r\n]", pos) or #text + 1 end
    local value
    local function str()
        local out = {}
        pos = pos + 1
        while true do
            local c = text:sub(pos, pos)
            if c == "" then error("unterminated string") end
            if c == '"' then
                pos = pos + 1
                return table.concat(out)
            end
            if c == "\\" then
                local e = text:sub(pos + 1, pos + 1)
                local map = { n = "\n", r = "\r", t = "\t", b = "\b", f = "\f" }
                if e == "u" then
                    out[#out + 1] = string.char(tonumber(text:sub(pos + 2, pos + 5), 16) % 256)
                    pos = pos + 6
                else
                    out[#out + 1] = map[e] or e
                    pos = pos + 2
                end
            else
                out[#out + 1] = c
                pos = pos + 1
            end
        end
    end
    value = function()
        ws()
        local c = text:sub(pos, pos)
        if c == '"' then return str() end
        if c == "[" then
            local list = {}
            pos = pos + 1
            ws()
            if text:sub(pos, pos) == "]" then
                pos = pos + 1
                return list
            end
            while true do
                list[#list + 1] = value()
                ws()
                local d = text:sub(pos, pos)
                pos = pos + 1
                if d == "]" then return list end
                if d ~= "," then error("expected , or ]") end
            end
        end
        if c == "{" then
            local obj = {}
            pos = pos + 1
            ws()
            if text:sub(pos, pos) == "}" then
                pos = pos + 1
                return obj
            end
            while true do
                ws()
                local k = str()
                ws()
                pos = pos + 1 -- the colon
                obj[k] = value()
                ws()
                local d = text:sub(pos, pos)
                pos = pos + 1
                if d == "}" then return obj end
                if d ~= "," then error("expected , or }") end
            end
        end
        for word, v in pairs({ ["true"] = true, ["false"] = false, ["null"] = false }) do
            if text:sub(pos, pos + #word - 1) == word then
                pos = pos + #word
                if word == "null" then return nil end
                return v
            end
        end
        local num = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
        if num and num ~= "" then
            pos = pos + #num
            return tonumber(num)
        end
        error("unexpected character at " .. pos)
    end
    local result = value()
    ws()
    if pos <= #text then error("trailing characters") end
    return result
end

rex = { json = { encode = encode, decode = decode } }
print(dofile(repo .. "/tests/unit.lua"))
