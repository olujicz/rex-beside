-- Stand-in rex_pane_markdown that records the arguments rex-pane sends.
rex.action({
    name = "rex_pane_markdown",
    title = "Stub",
    args = {
        path = "string",
        viewer = "string?",
        app = "string?",
        ratio = "number?",
        place = "string?",
        search_path = "string?",
    },
    run = function(_, args)
        local f = assert(io.open(assert(os.getenv("STUB_OUT")), "w"))
        f:write(rex.json.encode(args))
        f:close()
        return { block_id = "block:stub" }
    end,
})
