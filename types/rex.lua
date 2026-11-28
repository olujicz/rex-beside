---@meta
-- Type hints for the parts of Rex's Lua API that rex-pane uses, for the Lua
-- language server. Rex provides `rex` at runtime; this file is never loaded.
-- Shapes are written from how rex-pane calls them, not from a Rex spec.

---@class RexExecResult
---@field ok boolean
---@field stdout string
---@field stderr string

---@class RexActionContext
---@field session_id string
---@field block_id string?
---@field data_dir string?

---@class RexActionSpec
---@field name string
---@field title string
---@field description string?
---@field args table<string, string>?
---@field run fun(ctx: RexActionContext, args: table): any

---@class RexPickItem
---@field id string
---@field title string
---@field icon string?

---@class rex
rex = {}

---Calls a Rex API method. Returns the result, or nil and an error.
---@param method string
---@param params table
---@return table? result
---@return string? err
function rex.call(method, params) end

---Runs a program (no shell) and waits for it.
---@param argv string[]
---@return RexExecResult?
function rex.exec(argv) end

---Registers an action for the palette, keys and `rex do`.
---@param spec RexActionSpec
function rex.action(spec) end

---Binds a key chord to an action.
---@param keys string
---@param action string
function rex.bind(keys, action) end

rex.json = {}

---@param value any
---@return string
function rex.json.encode(value) end

---@param text string
---@return any
function rex.json.decode(text) end

rex.layout = {}

---A layout node for one block.
---@param spec { flavor: string, label: string?, options: table? }
---@return table
function rex.layout.block(spec) end

rex.ui = {}

---Shows a picker. Returns the chosen item's id, or nil, a reason and detail.
---@param spec { title: string, items: RexPickItem[] }
---@return string? id
---@return string? reason
---@return string? detail
function rex.ui.pick(spec) end
