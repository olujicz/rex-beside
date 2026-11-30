-- Stand-in beside_markdown that records the arguments rex-beside sends.
rex.action({
    name = "beside_markdown",
    title = "Stub",
    args = { path = "string", search_path = "string?" },
    run = function(_, args)
        local f = assert(io.open(assert(os.getenv("STUB_OUT")), "w"))
        f:write(rex.json.encode(args))
        f:close()
        return {
            block_id = "block:stub",
            version = os.getenv("STUB_VERSION") or os.getenv("BESIDE_VERSION"),
            protocol = tonumber(os.getenv("BESIDE_PROTOCOL")),
        }
    end,
})
