-- Unit tests for rex-pane's pure helpers. Run: rex do tests/unit.lua
-- Prints "ok" when every assertion holds; any failure raises an error.
local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/") or "."
local repo = here:gsub("/tests$", "")
package.path = repo .. "/lua/?.lua;" .. package.path

local I = require("rex-pane")._internal

local function eq(actual, expected, what)
    local a, e = rex.json.encode(actual), rex.json.encode(expected)
    if a ~= e then error(what .. ": expected " .. e .. ", got " .. a, 2) end
end

local function fails(fn, pattern, what, ...)
    local ok, err = pcall(fn, ...)
    if ok then error(what .. ": expected an error", 2) end
    if pattern and not tostring(err):find(pattern, 1, true) then
        error(what .. ": error " .. tostring(err) .. " lacks " .. pattern, 2)
    end
end

-- split_params: where the new pane goes and how much space it gets.
eq(I.split_params("right", 45), { direction = "horizontal", ratio = 0.55, side = "after" }, "right")
eq(I.split_params("left", 30), { direction = "horizontal", ratio = 0.3, side = "before" }, "left")
eq(I.split_params("below", 45), { direction = "vertical", ratio = 0.55, side = "after" }, "below")
eq(I.split_params("above", 25), { direction = "vertical", ratio = 0.25, side = "before" }, "above")
fails(I.split_params, "place must be right, below, left or above", "bad place", "middle", 45)

-- decode_argv: the wrapper's JSON array.
eq(I.decode_argv('["ls","-la","a b"]'), { "ls", "-la", "a b" }, "decode")
fails(I.decode_argv, "argv must be a JSON array of strings", "not an array", '"ls"')
fails(I.decode_argv, "argv must be a JSON array of strings", "empty array", "[]")
fails(I.decode_argv, "argv must be a JSON array of strings", "non-string", "[1]")

-- parse_command: JSON array or space-separated words.
eq(I.parse_command("glow  -p"), { "glow", "-p" }, "split")
eq(I.parse_command('["open","-a","Marked 2"]'), { "open", "-a", "Marked 2" }, "json")

-- viewer_argv: {file} token or path appended.
eq(I.viewer_argv({ "glow", "-t" }, "/x/a.md"), { "glow", "-t", "/x/a.md" }, "append")
eq(I.viewer_argv({ "mdcat", "{file}", "--paginate" }, "/x/a.md"), { "mdcat", "/x/a.md", "--paginate" }, "token")

return "ok"
