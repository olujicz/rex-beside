-- rex-pane: run a command or show Markdown in a pane beside the caller's
-- Rex pane, without taking focus. Load with require("rex-pane").setup{}.
-- Lua 5.1, as Rex runs it.

local M = {}
local I = {}
M._internal = I

-- Keep in step with bin/rex-pane, the plugin manifests and CHANGELOG.md.
M.version = "0.1.0"

local places = {
    right = { direction = "horizontal", side = "after" },
    left = { direction = "horizontal", side = "before" },
    below = { direction = "vertical", side = "after" },
    above = { direction = "vertical", side = "before" },
}

local function round2(x) return math.floor(x * 100 + 0.5) / 100 end

-- Where a new pane goes and the before-share of the split, given the place
-- and the percent of the space the new pane should get.
function I.split_params(place, pct)
    local p = places[place]
    if not p then error("place must be right, below, left or above", 0) end
    local share = pct / 100
    return {
        direction = p.direction,
        side = p.side,
        ratio = round2(p.side == "after" and (1 - share) or share),
    }
end

local function is_string_list(t)
    if type(t) ~= "table" or #t == 0 then return false end
    for k, v in pairs(t) do
        if type(k) ~= "number" or type(v) ~= "string" then return false end
    end
    return true
end

function I.decode_argv(s)
    local ok, decoded = pcall(rex.json.decode, s)
    if not ok or not is_string_list(decoded) then
        error("argv must be a JSON array of strings", 0)
    end
    return decoded
end

-- A command given as a JSON array, or as words separated by spaces.
function I.parse_command(s)
    if s:match("^%s*%[") then return I.decode_argv(s) end
    local argv = {}
    for word in s:gmatch("%S+") do
        argv[#argv + 1] = word
    end
    return argv
end

-- The viewer's argv with the file put at {file}, or appended when absent.
function I.viewer_argv(viewer, file)
    local argv, placed = {}, false
    for _, arg in ipairs(viewer) do
        if arg == "{file}" then
            argv[#argv + 1] = file
            placed = true
        else
            argv[#argv + 1] = arg
        end
    end
    if not placed then argv[#argv + 1] = file end
    return argv
end

local terminal = "com.superlogical.terminal"
local shell_flavor = terminal .. ".shell"

local function call(method, params)
    local result, err = rex.call(method, params)
    if not result then error(method .. ": " .. tostring(err), 0) end
    return result
end

local function list_blocks(session_id)
    return call("session.list_blocks", { session_id = session_id }).blocks or {}
end

-- State: the panes this module opened, as { session_id, block_id } entries,
-- kept on disk so close_side_panes still knows them after a config reload or
-- server restart. Each session's entries are pruned only against that
-- session's live blocks, so one session never forgets another's panes.

function I.state_path()
    local ctx = M.ctx
    if ctx and ctx.data_dir then return ctx.data_dir .. "/panes.json" end
    local base = os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")
    return base .. "/rex-pane/panes.json"
end

local function read_state()
    local file = io.open(I.state_path(), "r")
    if not file then return {} end
    local text = file:read("*a")
    file:close()
    local ok, decoded = pcall(rex.json.decode, text)
    if not ok or type(decoded) ~= "table" then return {} end
    local entries = {}
    for _, e in ipairs(decoded) do
        if
            type(e) == "table"
            and type(e.session_id) == "string"
            and type(e.block_id) == "string"
        then
            entries[#entries + 1] = e
        end
    end
    return entries
end

local function write_state(entries)
    local path = I.state_path()
    local file = io.open(path, "w")
    if not file then
        -- First write: make the folder, then try again.
        local dir = path:match("^(.*)/[^/]+$")
        if dir then rex.exec({ "/bin/mkdir", "-p", dir }) end
        file = io.open(path, "w")
        if not file then return end
    end
    -- An empty Lua table encodes as an object; write an empty array.
    file:write(#entries > 0 and rex.json.encode(entries) or "[]")
    file:close()
end

local function caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        if block.block_id == ctx.block_id then return block.window_id end
    end
end

local function caller_cwd(ctx)
    local process = rex.call(terminal .. ".process", {
        session_id = ctx.session_id,
        block_id = ctx.block_id,
        args = {},
    })
    local cwd = process and process.foreground and process.foreground.cwd
    return cwd or os.getenv("HOME")
end

local function require_pane(ctx)
    if not (ctx and ctx.block_id) then error("Run this from a Rex pane", 0) end
end

-- The panes in the caller's tab, labelled label when it is given, split
-- into the ones rex-pane opened (mine; never the caller) and whether any
-- other has that label. Also returns the state with this session's dead
-- entries dropped, for the caller to update and save. Lists blocks once.
local function side_panes(ctx, label)
    require_pane(ctx)
    local blocks = list_blocks(ctx.session_id)
    local live = {}
    for _, block in ipairs(blocks) do
        live[block.block_id] = true
    end
    local entries, ours = {}, {}
    for _, e in ipairs(read_state()) do
        if e.session_id ~= ctx.session_id then
            entries[#entries + 1] = e
        elseif live[e.block_id] then
            entries[#entries + 1] = e
            ours[e.block_id] = true
        end
    end
    local window = caller_window(ctx, blocks)
    local mine, foreign = {}, false
    for _, block in ipairs(blocks) do
        if block.window_id == window and (label == nil or block.label == label) then
            if ours[block.block_id] and block.block_id ~= ctx.block_id then
                mine[#mine + 1] = block.block_id
            elseif label ~= nil then
                foreign = true
            end
        end
    end
    return mine, foreign, entries
end

-- Closes blocks and saves entries without them. Returns how many closed.
local function close_and_save(ctx, ids, entries)
    local closed, gone = 0, {}
    for _, id in ipairs(ids) do
        if rex.call("block.close", { session_id = ctx.session_id, block_id = id }) then
            closed = closed + 1
        end
        gone[id] = true
    end
    local kept = {}
    for _, e in ipairs(entries) do
        if not gone[e.block_id] then kept[#kept + 1] = e end
    end
    return closed, kept
end

-- Opens argv in a new pane beside the caller and returns its block ID.
-- opts: label, argv (list), ratio?, place?, keep? (boolean), cwd?
function I.open_beside(ctx, opts)
    local config = M.config or {}
    local split =
        I.split_params(opts.place or config.place or "right", opts.ratio or config.ratio or 45)

    -- Replace only panes rex-pane opened; never one the user labelled, nor
    -- the pane the caller runs in.
    local mine, foreign, entries = side_panes(ctx, opts.label)
    if foreign then
        error(
            ("a pane labelled %q that rex-pane can't replace is already in this tab"):format(
                opts.label
            )
                .. " (one it didn't open, or the one you're running in); use another label",
            0
        )
    end
    local _, kept = close_and_save(ctx, mine, entries)

    local options = { command = opts.argv, cwd = opts.cwd or caller_cwd(ctx) }
    if opts.keep then options.exit = { on_completion = false } end
    local created = call("session.new_split", {
        session_id = ctx.session_id,
        anchor_id = ctx.block_id,
        direction = split.direction,
        side = split.side,
        ratio = split.ratio,
        focus = false,
        layout = rex.layout.block({ flavor = shell_flavor, label = opts.label, options = options }),
    })
    local block_id = created.block_ids and created.block_ids[1]
    if not block_id then error("Rex created no pane", 0) end
    kept[#kept + 1] = { session_id = ctx.session_id, block_id = block_id }
    write_state(kept)
    return block_id
end

local function truthy(v) return v == true or v == "1" or v == "true" end

local function exec_ok(argv, opts)
    local result = rex.exec(argv, opts)
    return result and result.ok, result
end

-- Absolute path of an installed program, looked up on search_path (the
-- caller's PATH) when given, else the server's. Either may be short, so
-- common install directories are searched after it, in one `which`.
function I.find_executable(name, search_path)
    local home = os.getenv("HOME") or ""
    local dirs = table.concat({
        search_path or os.getenv("PATH") or "",
        "/opt/homebrew/bin",
        "/usr/local/bin",
        home .. "/.local/bin",
        "/home/linuxbrew/.linuxbrew/bin",
        home .. "/.cargo/bin",
        home .. "/go/bin",
        home .. "/.nix-profile/bin",
        home .. "/.local/share/mise/shims",
        "/usr/bin",
        "/bin",
    }, ":")
    local ok, result = exec_ok({ "/usr/bin/which", name }, { env = { PATH = dirs } })
    if ok then return (result.stdout:gsub("\n$", "")) end
end

-- Tried in order; bin/rex-pane has the same list for use outside Rex.
local auto_viewers = {
    { "leaf", "-w" },
    { "glow", "-t" },
    { "bat", "--paging=always", "-l", "md" },
    { "less" },
}

local function with_path(argv, path)
    local out = { path }
    for i = 2, #argv do
        out[#out + 1] = argv[i]
    end
    return out
end

local function explicit_terminal(argv, find)
    local path = argv[1]:find("/", 1, true) and argv[1] or find(argv[1])
    if not path then error("markdown viewer not found: " .. argv[1], 0) end
    return { kind = "terminal", argv = with_path(argv, path) }
end

local function app_value(v)
    if v == true or v == "true" then return true end
    return v
end

-- Picks the viewer. layers.call = { viewer?, app? } (strings, from one call
-- or the environment); layers.config = setup's markdown_viewer (an argv list
-- or { app = … }). The first layer that sets anything wins; with none,
-- auto-detect a terminal viewer. find(name) returns a path or nil.
function I.resolve_viewer(layers, find)
    local call_layer = layers.call or {}
    if call_layer.viewer or call_layer.app then
        if call_layer.viewer and call_layer.app then
            error("set either a viewer or an app, not both", 0)
        end
        if call_layer.app then return { kind = "app", app = app_value(call_layer.app) } end
        return explicit_terminal(I.parse_command(call_layer.viewer), find)
    end
    local config = layers.config
    if config then
        if config.app and config[1] then error("set either a viewer or an app, not both", 0) end
        if config.app then return { kind = "app", app = app_value(config.app) } end
        if config[1] then return explicit_terminal(config, find) end
    end
    for _, argv in ipairs(auto_viewers) do
        local path = find(argv[1])
        if path then return { kind = "terminal", argv = with_path(argv, path) } end
    end
    return { kind = "terminal", argv = { "/usr/bin/less" } }
end

-- The command that opens file in a desktop app. app == true means the
-- system's default app for the file.
function I.app_command(os_name, app, file, find)
    if os_name == "Darwin" then
        if app == true then return { "/usr/bin/open", file } end
        return { "/usr/bin/open", "-a", app, file }
    elseif os_name == "Linux" then
        if app == true then return { "xdg-open", file } end
        -- Started in the background, so a missing app would fail silently:
        -- look it up first.
        local path = (find or I.find_executable)(app)
        if not path then error("markdown app not found: " .. app, 0) end
        return { "/bin/sh", "-c", '"$0" "$1" >/dev/null 2>&1 &', path, file }
    end
    error("desktop app mode supports macOS and Linux", 0)
end

-- True when a Rex app window is connected over the local socket, i.e. a
-- person is looking at this machine's screen.
function I.has_local_app_client(list)
    for _, c in ipairs(list and list.clients or {}) do
        if
            c.connection_state == "connected"
            and c.info
            and c.info.kind == "app"
            and c.principal
            and c.principal.transport == "unix"
        then
            return true
        end
    end
    return false
end

-- Markdown actions run programs (git, which, test) where Rex runs, so they
-- can't serve a pane that belongs to a remote host.
local function require_local(ctx)
    if ctx and ctx.server then
        error(
            "Markdown panes aren't supported for panes on a remote host ("
                .. tostring(ctx.server)
                .. ") yet; run rex-pane there instead",
            0
        )
    end
end

-- Opens a Markdown file beside the caller (terminal viewer) or in a
-- desktop app. args: path (absolute), viewer?, app?, ratio?, place?,
-- search_path? (the caller's PATH, for finding the viewer)
function I.show_markdown(ctx, args)
    require_local(ctx)
    local path = args.path
    if not path:match("^/") then error("path must be absolute: " .. path, 0) end
    local dir = path:match("^(.*)/[^/]*$")
    if dir == "" then dir = "/" end
    -- Create the file if missing, so it can be shown before it is written.
    local file = io.open(path, "a")
    if not file then
        if not exec_ok({ "/bin/test", "-d", dir }) then error("no such directory: " .. dir, 0) end
        error("cannot create " .. path, 0)
    end
    file:close()

    local function find(name) return I.find_executable(name, args.search_path) end
    local viewer = I.resolve_viewer({
        call = { viewer = args.viewer, app = args.app },
        config = (M.config or {}).markdown_viewer,
    }, find)
    if viewer.kind == "app" then
        local uname = rex.exec({ "/usr/bin/uname", "-s" })
        local os_name = uname and uname.ok and uname.stdout:gsub("%s+$", "") or "unknown"
        local argv = I.app_command(os_name, viewer.app, path, find)
        if not I.has_local_app_client(call("client.list", {})) then
            error("desktop app mode needs a Rex window on this machine; use a terminal viewer", 0)
        end
        local ok, result = exec_ok(argv)
        if not ok then
            error(
                "cannot open "
                    .. path
                    .. ": "
                    .. tostring(result and result.stderr or "exec failed"),
                0
            )
        end
        return { opened_app = viewer.app, path = path }
    end
    return {
        block_id = I.open_beside(ctx, {
            label = "markdown",
            argv = I.viewer_argv(viewer.argv, path),
            cwd = dir,
            ratio = args.ratio,
            place = args.place,
        }),
    }
end

-- Closes the panes rex-pane opened in the caller's window, only those
-- labelled label when it is given. Returns the count.
function I.close_side_panes(ctx, label)
    local mine, _, entries = side_panes(ctx, label)
    local closed, kept = close_and_save(ctx, mine, entries)
    write_state(kept)
    return closed
end

-- Markdown files under the caller's Git root (or its directory), for a
-- picker. Returns the root, the paths relative to it, and a set of the ones
-- Git doesn't track yet (a plan an agent just wrote).
function I.markdown_files(cwd)
    local root = cwd
    local repo = rex.exec({ "/usr/bin/git", "-C", cwd, "rev-parse", "--show-toplevel" })
    local files, untracked = {}, {}
    if repo and repo.ok then
        root = repo.stdout:gsub("\n$", "")
        -- -t tags each name: "? " for untracked, a letter for tracked.
        local listed = rex.exec({
            "/usr/bin/git",
            "-C",
            root,
            "-c",
            "core.quotePath=false",
            "ls-files",
            "-z",
            "-t",
            "--cached",
            "--others",
            "--exclude-standard",
            "--",
            "*.md",
        })
        for tag, name in (listed and listed.ok and listed.stdout or ""):gmatch("(%S) ([^%z]+)") do
            files[#files + 1] = name
            if tag == "?" then untracked[name] = true end
        end
    else
        local found =
            rex.exec({ "/usr/bin/find", cwd, "-maxdepth", "3", "-name", "*.md", "-type", "f" })
        for line in (found and found.ok and found.stdout or ""):gmatch("[^\n]+") do
            files[#files + 1] = line:sub(#cwd + 2)
        end
    end
    table.sort(files)
    return root, files, untracked
end

-- rex.ui.pick shows at most this many items.
I.pick_limit = 2000

-- Picker items for Markdown files: the name as title, its folder as
-- subtitle, "??" for untracked files. Returns the items and a title that
-- says when the list was cut to the picker's limit.
function I.pick_items(root, files, untracked)
    local items = {}
    for i, rel in ipairs(files) do
        if i > I.pick_limit then break end
        local dir, name = rel:match("^(.*)/([^/]+)$")
        items[#items + 1] = {
            id = root .. "/" .. rel,
            title = name or rel,
            subtitle = dir,
            icon = "document",
            detail = untracked[rel] and "??" or nil,
        }
    end
    local title = "Show Markdown Beside"
    if #files > I.pick_limit then
        title = ("%s (first %d of %d)"):format(title, I.pick_limit, #files)
    end
    return items, title
end

function I.show_markdown_pick(ctx)
    require_pane(ctx)
    require_local(ctx)
    local root, files, untracked = I.markdown_files(caller_cwd(ctx))
    if #files == 0 then error("No Markdown files under " .. root, 0) end
    local items, title = I.pick_items(root, files, untracked)
    local path, reason, detail = rex.ui.pick({ title = title, items = items })
    if not path then
        if reason and reason ~= "cancelled" then error(detail or reason, 0) end
        return nil
    end
    return I.show_markdown(ctx, { path = path })
end

local registered = false

local defaults = { ratio = 45, place = "right" }
-- setup's keys option: binding name -> the action it binds.
local key_actions =
    { pick_markdown = "rex_pane_pick_markdown", close_side_panes = "rex_pane_close" }

local function is_viewer(v)
    if type(v) ~= "table" then return false end
    if v.app ~= nil then return v.app == true or type(v.app) == "string" end
    return is_string_list(v)
end

-- The configuration from setup's options. A bad or unknown option is
-- reported through warn(message) and left at its default, so a typo never
-- stops the rest of init.lua from loading.
function I.check_config(opts, warn)
    local config = { ratio = defaults.ratio, place = defaults.place, keys = {} }
    if type(opts) ~= "table" then
        if opts ~= nil then warn("setup takes a table of options") end
        return config
    end
    for k, v in pairs(opts) do
        if k == "ratio" then
            if type(v) == "number" and v > 0 and v < 100 then
                config.ratio = v
            else
                warn("ratio must be a number between 0 and 100; using " .. defaults.ratio)
            end
        elseif k == "place" then
            if places[v] then
                config.place = v
            else
                warn("place must be right, below, left or above; using " .. defaults.place)
            end
        elseif k == "markdown_viewer" then
            if is_viewer(v) then
                config.markdown_viewer = v
            else
                warn("markdown_viewer must be a list of strings or { app = ... }; ignoring it")
            end
        elseif k == "keys" then
            if type(v) ~= "table" then
                warn("keys must be a table; ignoring it")
            else
                for name, chord in pairs(v) do
                    if not key_actions[name] then
                        warn("unknown key binding " .. tostring(name))
                    elseif type(chord) ~= "string" then
                        warn("keys." .. name .. ' must be a string such as "ctrl+cmd+m"')
                    else
                        config.keys[name] = chord
                    end
                end
            end
        else
            warn("unknown option " .. tostring(k))
        end
    end
    return config
end

-- What --doctor reports: the module's version, settings and chosen viewer.
function I.info(search_path)
    local config = M.config or {}
    local ok, viewer = pcall(
        I.resolve_viewer,
        { config = config.markdown_viewer },
        function(name) return I.find_executable(name, search_path) end
    )
    local viewer_text
    if not ok then
        viewer_text = "error: " .. tostring(viewer)
    elseif viewer.kind == "app" then
        viewer_text = "app " .. (viewer.app == true and "(default)" or tostring(viewer.app))
    else
        viewer_text = table.concat(viewer.argv, " ")
    end
    return {
        version = M.version,
        place = config.place,
        ratio = config.ratio,
        viewer = viewer_text,
        state = I.state_path(),
        warnings = table.concat(M.warnings or {}, "; "),
    }
end

local category = "Side Panes"
local keywords = "rex-pane pane split side beside markdown"

-- Adds the module's version to an action's result, so bin/rex-pane can tell
-- when it talks to an older or newer module.
local function versioned(result)
    result.version = M.version
    return result
end

---@class RexPaneSetupContext
---@field data_dir string? where to keep state (Amber and Rex pass it)

-- Registers rex-pane's actions. Rex runs this on every config load and
-- check, so it only registers: no file writes, no processes.
---@param opts table?
---@param ctx RexPaneSetupContext?
function M.setup(opts, ctx)
    M.warnings = {}
    M.config = I.check_config(opts, function(message)
        M.warnings[#M.warnings + 1] = message
        rex.log("warn", "rex-pane: " .. message)
    end)
    M.ctx = ctx
    if registered then return M end
    registered = true

    rex.action({
        name = "rex_pane_run",
        title = "Run Command Beside",
        description = "Runs a command in a pane beside the calling pane without taking focus.",
        category = category,
        keywords = keywords,
        args = {
            label = "string",
            argv = "string",
            ratio = "number?",
            place = "string?",
            keep = "string?",
            cwd = "string?",
        },
        run = function(actx, args)
            return versioned({
                block_id = I.open_beside(actx, {
                    label = args.label,
                    argv = I.decode_argv(args.argv),
                    ratio = args.ratio,
                    place = args.place,
                    keep = truthy(args.keep),
                    cwd = args.cwd,
                }),
            })
        end,
    })

    rex.action({
        name = "rex_pane_markdown",
        title = "Show Markdown Beside",
        description = "Shows a Markdown file beside the calling pane, or in a desktop app.",
        category = category,
        keywords = keywords,
        args = {
            path = "string",
            viewer = "string?",
            app = "string?",
            ratio = "number?",
            place = "string?",
            search_path = "string?",
        },
        run = function(actx, args) return versioned(I.show_markdown(actx, args)) end,
    })

    rex.action({
        name = "rex_pane_pick_markdown",
        title = "Show Markdown File Beside…",
        description = "Picks a Markdown file in this repository and shows it beside the pane.",
        category = category,
        keywords = keywords,
        run = function(actx) return I.show_markdown_pick(actx) end,
    })

    rex.action({
        name = "rex_pane_close",
        title = "Close Side Panes",
        description = "Closes the panes rex-pane opened in this tab.",
        category = category,
        keywords = keywords,
        args = { label = "string?" },
        run = function(actx, args)
            return versioned({ closed = I.close_side_panes(actx, args.label) })
        end,
    })

    rex.action({
        name = "rex_pane_info",
        title = "rex-pane Info",
        description = "Reports rex-pane's version, settings and Markdown viewer.",
        category = category,
        keywords = keywords,
        args = { search_path = "string?" },
        run = function(_, args) return I.info(args.search_path) end,
    })

    for name, chord in pairs(M.config.keys) do
        rex.bind(chord, key_actions[name])
    end
    return M
end

return M
