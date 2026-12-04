-- Stand-in for an older rex-beside module that rejects what a newer
-- command sends (a place it doesn't know), as protocol 2 did with -p hidden.
rex.action({
    name = "beside_run",
    title = "Old",
    args = { label = "string", argv = "string", place = "string?" },
    run = function() error("place must be right or below", 0) end,
})
rex.action({
    name = "beside_info",
    title = "Old info",
    args = {},
    run = function() return { version = "0.2.0", protocol = 2 } end,
})
