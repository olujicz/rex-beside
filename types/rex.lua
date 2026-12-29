---@meta
-- Type hints for the parts of Rex's Lua API that rex-beside uses, for the Lua
-- language server. Rex provides `rex` at runtime; this file is never loaded.
-- Shapes follow Rex's Lua reference, limited to the calls rex-beside makes.

---@class RexExecResult
---@field ok boolean
---@field code integer?
---@field signal integer?
---@field stdout string
---@field stderr string
---@field timed_out boolean?

---@class RexExecOptions
---@field cwd string?
---@field env table<string, string|false>?
---@field clear_env boolean?
---@field stdin string?
---@field timeout number?

---@class RexActionContext
---@field session_id string
---@field block_id string?
---@field client_id string?
---@field origin string? key, palette, cli, api or script
---@field server string? set when the pane belongs to a remote host

---@class RexActionSpec
---@field name string
---@field title string
---@field description string?
---@field category string? palette group, default "Actions"
---@field keywords string? extra words for palette search
---@field args table<string, any>? NAME = "string?" pairs, or a JSON Schema
---@field run fun(ctx: RexActionContext, args: table): any

---@class RexPickItem
---@field id string
---@field title string
---@field subtitle string?
---@field detail string?
---@field icon string? one of Rex's icon names: document, folder, branch, terminal, code,
--- server, database, package, globe, link, person, tag, clock, star, gear, plus

---@class rex
rex = {}

---Calls a Rex API method. Returns the result, or nil and an error.
---@param method string
---@param params table
---@return table? result
---@return string? err
function rex.call(method, params) end

---@class RexSessionExecResult
---@field ok boolean
---@field code integer -1 for a signal or a timeout
---@field output string what the program's terminal shows, stderr included
---@field timed_out boolean
---@field truncated boolean

---Called, it runs a program (no shell) and waits for it. session runs one in a
---hidden terminal on the session's host, which may be remote; Rex Server
---before 1.0.2-preview.1 has none. Both return nil and an error only when the
---program never ran.
---@class RexExec
---@field session nil|fun(argv: string[], opts: RexExecOptions?): RexSessionExecResult?, string?
---@overload fun(argv: string[], opts: RexExecOptions?): RexExecResult?, string?
rex.exec = {}

---Runs an action by name, as `rex do NAME` would, from the caller's pane.
---Returns its result, or nil and an error.
---@param name string
---@param args table<string, any>?
---@return any result
---@return any err
function rex.invoke(name, args) end

---Registers an action for the palette, keys and `rex do`.
---@param spec RexActionSpec
function rex.action(spec) end

---Writes a log message. level is debug, info, warn or error (default info).
---@param level string
---@param message string?
function rex.log(level, message) end

---A `rex do` script's KEY=VALUE arguments.
---@type table<string, any>
rex.args = {}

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

---Asks for a line of text in the command palette. Returns the text, or nil,
---a reason ("cancelled", ...) and detail.
---@param spec { title: string, placeholder: string?, value: string?, confirm: string?, timeout: number? }
---@return string? text
---@return string? reason
---@return string? detail
function rex.ui.input(spec) end

---Shows a picker. Returns the chosen item's id, or nil, a reason and detail.
---@param spec { title: string, items: RexPickItem[], confirm: string? }
---@return string? id
---@return string? reason
---@return string? detail
function rex.ui.pick(spec) end
