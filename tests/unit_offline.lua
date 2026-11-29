-- Runs tests/unit.lua without Rex, under plain Lua 5.1 or LuaJIT, with a
-- stand-in for rex.json. Usage: luajit tests/unit_offline.lua REPO
-- Prints "ok" when every assertion holds.
--
-- The stand-in only needs what unit.lua uses: encode is compared with
-- itself (so it needs to be deterministic, not JSON), and decode only sees
-- small literals of strings, numbers, arrays and objects, with no brackets
-- or colons inside strings.
local repo = assert(arg[1], "usage: unit_offline.lua REPO")

local function encode(v)
    if type(v) == "string" then return ("%q"):format(v) end
    if type(v) ~= "table" then return tostring(v) end
    local parts = {}
    for i = 1, #v do
        parts[i] = encode(v[i])
    end
    if #v == 0 then
        for k, x in pairs(v) do
            parts[#parts + 1] = encode(tostring(k)) .. ":" .. encode(x)
        end
        table.sort(parts)
    end
    return (#v > 0 and "[" or "{") .. table.concat(parts, ",") .. (#v > 0 and "]" or "}")
end

local function decode(text)
    local lua = text:gsub("%[", "{"):gsub("%]", "}"):gsub('"([^"]*)"%s*:', '["%1"]=')
    local chunk = assert(loadstring("return " .. lua))
    return chunk()
end

rex = { json = { encode = encode, decode = decode } }
print(dofile(repo .. "/tests/unit.lua"))
