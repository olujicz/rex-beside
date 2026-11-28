-- Stand-in for an older rex-beside module: beside_run lacks the cwd
-- argument and reports another version.
rex.action({
    name = "beside_run",
    title = "Old",
    args = { label = "string", argv = "string", keep = "string?" },
    run = function() return { block_id = "block:old", version = "0.0.1" } end,
})
