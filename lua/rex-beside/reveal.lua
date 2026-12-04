-- rex-beside: brings a hidden pane into view. run.sh runs it with
-- rex do when the pane's command failed: it finds the floating layer
-- holding the pane (REX_BLOCK) in its session (BESIDE_SESSION) and
-- restores it, without moving focus. Does nothing when the layer is gone.
local session_id, block_id = os.getenv("BESIDE_SESSION"), os.getenv("REX_BLOCK")
if not (session_id and session_id ~= "" and block_id and block_id ~= "") then return end
local view = rex.call("session.view", { session_id = session_id })
for _, w in ipairs(view and view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
        if layer.kind == "floating" then
            for _, b in ipairs(layer.blocks or {}) do
                if b.block_id == block_id then
                    rex.call("session.set_layer_state", {
                        session_id = session_id,
                        layer_id = layer.layer_id,
                        state = "normal",
                        focus = false,
                    })
                    return
                end
            end
        end
    end
end
