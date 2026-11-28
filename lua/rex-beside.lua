-- beside: run a command or show Markdown in a pane beside the caller's
-- Rex pane, without taking focus. Load with require("rex-beside").setup{}.
-- Lua 5.1, as Rex runs it.

local M = {}
local I = {}
M._internal = I

-- Keep in step with bin/beside, the plugin manifests and CHANGELOG.md.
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
    return base .. "/rex-beside/panes.json"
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

-- Live state for the caller's tab: the entries to save (other sessions'
-- kept, this session's dead ones dropped), the caller's window, and this
-- tab's live rex-beside panes as block_id -> entry (never the caller).
local function tab_state(ctx)
    require_pane(ctx)
    local blocks = list_blocks(ctx.session_id)
    local live, window = {}, caller_window(ctx, blocks)
    for _, block in ipairs(blocks) do
        live[block.block_id] = block
    end
    local entries, tab = {}, {}
    for _, e in ipairs(read_state()) do
        if e.session_id ~= ctx.session_id then
            entries[#entries + 1] = e
        elseif live[e.block_id] then
            entries[#entries + 1] = e
            if live[e.block_id].window_id == window and e.block_id ~= ctx.block_id then
                tab[e.block_id] = e
            end
        end
    end
    return { entries = entries, tab = tab, blocks = live, window = window }
end

-- Closes blocks and drops them from the state. Returns how many closed.
local function close_blocks(ctx, st, ids)
    local closed, gone = 0, {}
    for _, id in ipairs(ids) do
        if rex.call("block.close", { session_id = ctx.session_id, block_id = id }) then
            closed = closed + 1
        end
        gone[id] = true
        st.tab[id] = nil
    end
    local kept = {}
    for _, e in ipairs(st.entries) do
        if not gone[e.block_id] then kept[#kept + 1] = e end
    end
    st.entries = kept
    return closed
end

-- ---- Layouts --------------------------------------------------------------
--
-- column  side panes stack in one column beside the caller, even heights
-- row     side panes sit in one row beside the caller, even widths
-- mixed   Markdown in a column on the right, commands in a row below
-- split   every pane splits the caller (no arranging)
-- auto    picks one of the above from the caller's size
-- A tab keeps the layout its first side pane used.

I.layouts = { auto = true, column = true, row = true, mixed = true, split = true }

-- The layout auto picks for a caller of cols x rows cells: room for a
-- readable column (about 70 columns at 45%) or row (about 12 rows at 40%).
function I.auto_layout(cols, rows)
    if not (cols and rows) then return "column" end
    if cols >= 200 and rows >= 45 then return "mixed" end
    if cols >= 156 then return "column" end
    if rows >= 30 then return "row" end
    return "column"
end

local beside = { right = true, left = true }

-- The group a pane joins under layout: its name, where the group sits
-- relative to the caller, and whether it spans the caller's other side
-- panes too (mixed's Markdown column runs the full height). place is the
-- -p the caller asked for, if any.
function I.group_for(layout, label, place)
    if layout == "mixed" then
        if label == "markdown" then return "docs", "right", true end
        return "commands", "below"
    elseif layout == "row" then
        return "side", (place and not beside[place]) and place or "below"
    end
    return "side", (place and beside[place]) and place or "right"
end

-- How a group stacks: a column beside the caller grows downwards (a
-- vertical split), a row above or below grows to the right.
local function stack_direction(place) return beside[place] and "vertical" or "horizontal" end

-- Block ID -> rect ({ x, y, w, h } as fractions of the window) for every
-- leaf under a layout node.
function I.leaf_rects(node, out)
    out = out or {}
    if node.block_id then
        out[node.block_id] = node.rect
    elseif node.split then
        I.leaf_rects(node.split.before, out)
        I.leaf_rects(node.split.after, out)
    end
    return out
end

-- The ID of the smallest split that holds every block in ids, or nil.
function I.enclosing_split(node, ids)
    local split = node.split
    if not split then return nil end
    for _, side in ipairs({ split.before, split.after }) do
        local found = I.enclosing_split(side, ids)
        if found then return found end
    end
    local leaves = I.leaf_rects(node)
    for _, id in ipairs(ids) do
        if not leaves[id] then return nil end
    end
    return split.split_id
end

-- The resizes that give ordered (block IDs along the stack) equal shares:
-- for each neighbouring pair, the innermost split of direction with one on
-- each side gets the share of the group's panes on its before side.
function I.balance_steps(tree, ordered, direction)
    local member = {}
    for _, id in ipairs(ordered) do
        member[id] = true
    end
    local function count(node)
        local n = 0
        for id in pairs(I.leaf_rects(node)) do
            if member[id] then n = n + 1 end
        end
        return n
    end
    local function innermost(node, a, b)
        local split = node.split
        if not split then return nil end
        local found = innermost(split.before, a, b) or innermost(split.after, a, b)
        if found then return found end
        if split.direction == direction then
            local before, after = I.leaf_rects(split.before), I.leaf_rects(split.after)
            if before[a] and after[b] then return split end
        end
    end
    local steps = {}
    for i = 1, #ordered - 1 do
        local split = innermost(tree, ordered[i], ordered[i + 1])
        if split then
            local nb, na = count(split.before), count(split.after)
            steps[#steps + 1] = {
                before = ordered[i],
                after = ordered[i + 1],
                ratio = nb / (nb + na),
            }
        end
    end
    return steps
end

-- The caller's tiled layout tree and its leaf rects.
local function window_layout(ctx)
    local view = call("session.view", { session_id = ctx.session_id })
    for _, w in ipairs(view.windows or {}) do
        for _, layer in ipairs(w.layers or {}) do
            if layer.layout then
                local rects = I.leaf_rects(layer.layout)
                if rects[ctx.block_id] then return layer.layout, rects end
            end
        end
    end
    return nil, {}
end

-- The tab's panes in group, ordered along its stack.
local function group_members(st, group, rects)
    local ids, place = {}, nil
    for id, e in pairs(st.tab) do
        if e.group == group and rects[id] then
            ids[#ids + 1] = id
            place = e.place
        end
    end
    local axis = stack_direction(place or "right") == "vertical" and 2 or 1
    table.sort(ids, function(a, b) return rects[a][axis] < rects[b][axis] end)
    return ids, place
end

-- Evens out every group in the caller's tab.
local function balance(ctx, st)
    local tree, rects = window_layout(ctx)
    if not tree then return end
    local seen = {}
    for _, e in pairs(st.tab) do
        if e.group and not seen[e.group] then
            seen[e.group] = true
            local ids, place = group_members(st, e.group, rects)
            local direction = stack_direction(place or "right")
            for _, step in ipairs(I.balance_steps(tree, ids, direction)) do
                rex.call("session.resize_pane", {
                    session_id = ctx.session_id,
                    direction = direction,
                    before_block_id = step.before,
                    after_block_id = step.after,
                    ratio = step.ratio,
                })
            end
        end
    end
end

-- The caller's size in cells, or nil.
local function caller_size(ctx)
    local size = rex.call(terminal .. ".size", {
        session_id = ctx.session_id,
        block_id = ctx.block_id,
        args = {},
    })
    if size then return size.columns, size.rows end
end

-- The layout an arrange (or a tab's first pane) resolves to: layout, else
-- the configured one, with auto decided from the caller's size.
local function resolve_layout(ctx, layout)
    layout = layout or (M.config or {}).layout or "auto"
    if not I.layouts[layout] then error("layout must be auto, column, row, mixed or split", 0) end
    if layout == "auto" then layout = I.auto_layout(caller_size(ctx)) end
    return layout
end

-- The layout for a new pane: the tab's, if it has side panes already;
-- otherwise what was asked for (an explicit -p picks column or row), else
-- the configured one, with auto decided from the caller's size.
local function choose_layout(ctx, st, opts)
    for _, e in pairs(st.tab) do
        if e.layout then return e.layout end
    end
    local layout = opts.layout
    if not layout and opts.place then layout = beside[opts.place] and "column" or "row" end
    return resolve_layout(ctx, layout)
end

-- Where a command's output is saved when it fails, so it can be read after
-- its pane has closed.
function I.runs_dir() return (I.state_path():gsub("/[^/]+$", "")) .. "/runs" end

-- The shell that runs a side pane's command. It reports the command's state
-- to Rex with the Program Status Protocol (OSC 7501): working while it runs,
-- then done, error (with the exit status) or idle (stopped by the user). On
-- failure it saves the pane's text in the runs folder, so it can still be
-- read after the pane is closed. Arguments: label, runs folder, command...
I.status_wrapper = [[
label=$1 runs=$2
shift 2
rex=${REX_BIN_DIR:+$REX_BIN_DIR/}rex
clean() { printf '%s' "$1" | tr -d '\000-\037\177' | cut -c "1-$2"; }
b64() { printf '%s' "$1" | base64 | tr -d '\n'; }
report() {
    printf '\033]7501;state=%s:app=beside:title=%s:msg=%s\033\\' "$1" \
        "$(b64 "$(clean "$label" 60)")" "$(b64 "$(clean "$2" 200)")"
}
trap : INT TERM
report working "Running $*"
start=$(date +%s)
"$@"
status=$?
secs=$(($(date +%s) - start))
case $status in
    0) report done "Finished in ${secs}s" ;;
    130 | 143) report idle "Stopped after ${secs}s" ;;
    *)
        report error "Exit $status after ${secs}s"
        name=$(printf '%s' "$label" | tr -c 'A-Za-z0-9._-' '_')
        if mkdir -p "$runs" 2>/dev/null; then
            {
                echo "# $label: exit $status after ${secs}s, $(date '+%Y-%m-%d %H:%M:%S')"
                "$rex" capture -b "$REX_BLOCK" --trim --unwrap
            } >"$runs/$name.log" 2>/dev/null
        fi
        ;;
esac
exit "$status"
]]

-- argv wrapped in the status shell, or argv itself when status reporting
-- is off.
function I.wrap_command(label, argv)
    if (M.config or {}).status == false then return argv end
    local wrapped = { "/bin/sh", "-c", I.status_wrapper, "beside", label, I.runs_dir() }
    for _, arg in ipairs(argv) do
        wrapped[#wrapped + 1] = arg
    end
    return wrapped
end

-- Opens argv in a new pane beside the caller and returns its block ID.
-- opts: label, argv (list), ratio?, place?, layout?, keep? (boolean),
-- wrap? (report status), cwd?
function I.open_beside(ctx, opts)
    local config = M.config or {}
    if opts.place and not places[opts.place] then
        error("place must be right, below, left or above", 0)
    end
    local st = tab_state(ctx)

    -- Replace only panes rex-beside opened; never one the user labelled, nor
    -- the pane the caller runs in.
    local replace = {}
    for _, block in pairs(st.blocks) do
        if block.window_id == st.window and block.label == opts.label then
            if not st.tab[block.block_id] then
                error(
                    ("a pane labelled %q that rex-beside can't replace is already in this tab"):format(
                        opts.label
                    )
                        .. " (one it didn't open, or the one you're running in); use another label",
                    0
                )
            end
            replace[#replace + 1] = block.block_id
        end
    end

    local layout = choose_layout(ctx, st, opts)
    local group, place, span
    if layout ~= "split" then
        group, place, span = I.group_for(layout, opts.label, opts.place)
    end

    -- Where the new pane goes: in place of the one it replaces, after the
    -- last pane of its group, or (for a group's first pane) beside the
    -- caller with -p and -r.
    local anchor, split = ctx.block_id, nil
    local tree, rects = window_layout(ctx)
    local members = group and group_members(st, group, rects) or {}
    if group and (replace[1] or members[1]) then
        anchor = replace[1] or members[#members]
        split = { direction = stack_direction(place), side = "after", ratio = 0.5 }
    else
        -- A spanning group's first pane splits the region that holds the
        -- caller and the other side panes, not just the caller.
        if span and tree then
            local ids = { ctx.block_id }
            for id in pairs(st.tab) do
                if rects[id] then ids[#ids + 1] = id end
            end
            if #ids > 1 then anchor = I.enclosing_split(tree, ids) or anchor end
        end
        split = I.split_params(
            place or opts.place or config.place or "right",
            opts.ratio or config.ratio or 45
        )
    end

    local argv = opts.argv
    if opts.wrap then argv = I.wrap_command(opts.label, opts.argv) end
    local options = { command = argv, cwd = opts.cwd or caller_cwd(ctx) }
    if opts.keep then options.exit = { on_completion = false } end
    local created = call("session.new_split", {
        session_id = ctx.session_id,
        anchor_id = anchor,
        direction = split.direction,
        side = split.side,
        ratio = split.ratio,
        focus = false,
        layout = rex.layout.block({ flavor = shell_flavor, label = opts.label, options = options }),
    })
    local block_id = created.block_ids and created.block_ids[1]
    if not block_id then error("Rex created no pane", 0) end
    close_blocks(ctx, st, replace)

    local entry = {
        session_id = ctx.session_id,
        block_id = block_id,
        layout = layout,
        group = group,
        place = place,
        detail = opts.detail,
    }
    st.entries[#st.entries + 1] = entry
    st.tab[block_id] = entry
    write_state(st.entries)
    if group then balance(ctx, st) end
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

-- Tried in order; bin/beside has the same list for use outside Rex.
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
-- The shell that starts an auto-picked leaf in a theme matching the
-- system's light or dark appearance, using leaf's built-in arctic (light)
-- and ocean (dark, leaf's default). A LEAF_THEME the user exported wins.
-- Arguments: path to leaf, then leaf's arguments.
I.leaf_appearance = [[
leaf=$1
shift
if [ -z "${LEAF_THEME:-}" ]; then
    case $(uname -s) in
        Darwin)
            [ "$(defaults read -g AppleInterfaceStyle 2>/dev/null)" = Dark ] || LEAF_THEME=arctic
            ;;
        *)
            case $(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null) in
                *prefer-light* | *default*) LEAF_THEME=arctic ;;
            esac
            ;;
    esac
    [ -n "${LEAF_THEME:-}" ] && export LEAF_THEME
fi
exec "$leaf" "$@"
]]

-- True when the user chose a leaf theme in leaf's config file.
function I.leaf_theme_configured(config_home)
    config_home = config_home
        or os.getenv("XDG_CONFIG_HOME")
        or ((os.getenv("HOME") or "") .. "/.config")
    local file = io.open(config_home .. "/leaf/config.toml", "r")
    if not file then return false end
    local text = file:read("*a")
    file:close()
    return text:match("\n%s*theme%s*=") ~= nil or text:match("^%s*theme%s*=") ~= nil
end

-- Picks the viewer. opts.leaf_follow wraps an auto-picked leaf
-- so its theme follows the system appearance.
function I.resolve_viewer(layers, find, opts)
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
        if path and argv[1] == "leaf" and opts and opts.leaf_follow then
            return {
                kind = "terminal",
                argv = { "/bin/sh", "-c", I.leaf_appearance, "leaf", path, "-w" },
            }
        end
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
                .. ") yet; run rex-beside there instead",
            0
        )
    end
end

-- What a Markdown pane shows, for --status: the file, with ~ for the home
-- folder, or "piped Markdown" for text piped to the command.
function I.markdown_detail(path, home)
    home = home or os.getenv("HOME")
    if path:match("/stdin%-[^/]*%.md$") then return "Showing piped Markdown" end
    if home and home ~= "" and path:sub(1, #home + 1) == home .. "/" then
        path = "~" .. path:sub(#home + 1)
    end
    return "Showing " .. path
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
    }, find, { leaf_follow = not I.leaf_theme_configured() })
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
            detail = I.markdown_detail(path),
            argv = I.viewer_argv(viewer.argv, path),
            cwd = dir,
            ratio = args.ratio,
            place = args.place,
            layout = args.layout,
        }),
    }
end

-- Moves the tab's side panes into layout (nil: the configured one, so auto
-- is decided afresh for the caller's current size). Programs keep running:
-- the panes are detached and placed again, spanning groups first, each
-- group in its current order. Returns the layout and how many panes moved.
function I.arrange(ctx, layout)
    local config = M.config or {}
    local st = tab_state(ctx)
    layout = resolve_layout(ctx, layout)
    if layout == "split" then error("arrange into column, row, mixed or auto", 0) end
    local _, rects = window_layout(ctx)
    local ids = {}
    for id in pairs(st.tab) do
        if rects[id] then ids[#ids + 1] = id end
    end
    if #ids == 0 then return layout, 0 end
    table.sort(ids, function(a, b)
        local ra, rb = rects[a], rects[b]
        if ra[2] ~= rb[2] then return ra[2] < rb[2] end
        return ra[1] < rb[1]
    end)

    -- Groups in placing order: ones that span the others first.
    local groups, order = {}, {}
    for _, id in ipairs(ids) do
        local group, place, span = I.group_for(layout, st.blocks[id].label)
        if not groups[group] then
            groups[group] = { place = place, span = span, ids = {} }
            order[#order + 1] = group
        end
        table.insert(groups[group].ids, id)
        local e = st.tab[id]
        e.layout, e.group, e.place = layout, group, place
    end
    table.sort(
        order,
        function(a, b) return (groups[a].span and 1 or 0) > (groups[b].span and 1 or 0) end
    )

    for _, id in ipairs(ids) do
        call("session.detach_block", { session_id = ctx.session_id, block_id = id })
    end
    local placed = {}
    local ok, err = pcall(function()
        for _, name in ipairs(order) do
            local g = groups[name]
            for i, id in ipairs(g.ids) do
                local params
                if i == 1 then
                    local split = I.split_params(g.place, config.ratio or 45)
                    params = {
                        anchor_block_id = ctx.block_id,
                        direction = split.direction,
                        side = split.side,
                        ratio = split.ratio,
                    }
                else
                    params = {
                        anchor_block_id = g.ids[i - 1],
                        direction = stack_direction(g.place),
                        side = "after",
                        ratio = 0.5,
                    }
                end
                params.session_id, params.block_id = ctx.session_id, id
                call("session.move_block", params)
                placed[id] = true
            end
        end
    end)
    if not ok then
        -- Never leave a pane running out of sight.
        for _, id in ipairs(ids) do
            if not placed[id] then
                rex.call("session.move_block", {
                    session_id = ctx.session_id,
                    block_id = id,
                    anchor_block_id = ctx.block_id,
                })
            end
        end
        error(err, 0)
    end
    write_state(st.entries)
    balance(ctx, st)
    return layout, #ids
end

-- One pane's state: from the status its wrapper reported, else from its
-- process (running, or the exit status of a pane kept open). Returns the
-- state and a detail line.
local function pane_state(ctx, block_id, entry)
    local args = { session_id = ctx.session_id, block_id = block_id, args = {} }
    local status = rex.call(terminal .. ".program_status", args)
    for _, record in ipairs(status and status.records or {}) do
        if record.id == nil and record.state then return record.state, record.msg or "" end
    end
    local process = rex.call(terminal .. ".process", args)
    if process and process.child then return "running", entry and entry.detail or "" end
    if process and process.last_exit ~= nil then
        local code = type(process.last_exit) == "table" and process.last_exit.code
            or process.last_exit
        return "exited", "exit " .. tostring(code)
    end
    return "unknown", ""
end

-- The side panes in the caller's tab, labelled label when it is given, in
-- reading order, as { label, state, detail, id } tables.
function I.pane_list(ctx, label)
    local st = tab_state(ctx)
    local _, rects = window_layout(ctx)
    local ids = {}
    for id in pairs(st.tab) do
        if label == nil or st.blocks[id].label == label then ids[#ids + 1] = id end
    end
    table.sort(ids, function(a, b)
        local ra, rb = rects[a] or { 0, 0 }, rects[b] or { 0, 0 }
        if ra[2] ~= rb[2] then return ra[2] < rb[2] end
        return ra[1] < rb[1]
    end)
    local panes = {}
    for _, id in ipairs(ids) do
        local state, detail = pane_state(ctx, id, st.tab[id])
        panes[#panes + 1] =
            { label = st.blocks[id].label or "", state = state, detail = detail, id = id }
    end
    return panes
end

-- The same as lines of "label TAB state TAB detail TAB block ID".
function I.status(ctx, label)
    local lines = {}
    for _, p in ipairs(I.pane_list(ctx, label)) do
        lines[#lines + 1] = table.concat({ p.label, p.state, p.detail, p.id }, "\t")
    end
    return table.concat(lines, "\n")
end

-- ---- In the command palette ---------------------------------------------
--
-- Run from the palette or a key, the actions ask for what the command line
-- would have passed, with rex.ui.input and rex.ui.pick.

local function interactive(ctx) return ctx and (ctx.origin == "palette" or ctx.origin == "key") end

-- Commands that take a subcommand or target, so the label comes from that
-- instead ("npm run dev" is "dev", "cargo test" is "test").
local runners = {
    npm = true,
    pnpm = true,
    yarn = true,
    bun = true,
    npx = true,
    make = true,
    just = true,
    cargo = true,
    go = true,
    python = true,
    python3 = true,
    uv = true,
    mise = true,
    docker = true,
    poetry = true,
    bundle = true,
    rails = true,
    mix = true,
}

-- A short label for a command typed in the palette.
function I.label_for(command)
    local words = {}
    for word in command:gmatch("%S+") do
        words[#words + 1] = word
    end
    local function base(word) return word:match("([^/]+)/*$") or word end
    local pick = base(words[1] or "cmd")
    if runners[pick] then
        for i = 2, #words do
            if not words[i]:match("^%-") and words[i] ~= "run" and words[i] ~= "exec" then
                pick = base(words[i])
                break
            end
        end
    end
    pick = pick:gsub("[^%w._-]", "")
    if pick == "" then pick = "cmd" end
    return pick:sub(1, 24)
end

-- Picker items for side panes: label, what it's doing, and its state.
function I.pane_items(panes)
    local items = {}
    for _, p in ipairs(panes) do
        items[#items + 1] = {
            id = p.id,
            title = p.label,
            subtitle = p.detail ~= "" and p.detail or nil,
            detail = p.state,
            icon = p.label == "markdown" and "document" or "terminal",
        }
    end
    return items
end

local layout_notes = {
    { "column", "A column beside your pane, even heights" },
    { "row", "A row below your pane, even widths" },
    { "mixed", "Markdown on the right, commands in a row below" },
    { "auto", "Pick for this pane's size" },
}

-- Picker items for the layouts, marking the tab's current one and what
-- auto would pick.
function I.layout_items(current, auto_pick)
    local items = {}
    for _, note in ipairs(layout_notes) do
        local name, text = note[1], note[2]
        if name == "auto" and auto_pick then text = text .. " (now " .. auto_pick .. ")" end
        items[#items + 1] = {
            id = name,
            title = name,
            subtitle = text,
            detail = name == current and "current" or nil,
            icon = "gear",
        }
    end
    return items
end

local function picked(value, reason, detail)
    if value then return value end
    if reason and reason ~= "cancelled" then error(detail or reason, 0) end
end

-- Asks for a command and runs it beside the caller.
function I.run_prompt(ctx)
    require_pane(ctx)
    local command = picked(rex.ui.input({
        title = "Run beside",
        placeholder = "npm run dev",
        confirm = "Run beside",
    }))
    if not command or not command:match("%S") then return nil end
    return I.open_beside(ctx, {
        label = I.label_for(command),
        argv = { "/bin/sh", "-c", command },
        wrap = true,
    })
end

-- Lists the tab's side panes with their state; the chosen one can be
-- focused, zoomed or closed.
function I.panes_menu(ctx)
    local panes = I.pane_list(ctx)
    if #panes == 0 then error("No side panes in this tab", 0) end
    local id = picked(rex.ui.pick({ title = "Side panes", items = I.pane_items(panes) }))
    if not id then return nil end
    local label
    for _, p in ipairs(panes) do
        if p.id == id then label = p.label end
    end
    local what = picked(rex.ui.pick({
        title = label,
        items = {
            { id = "focus", title = "Focus", subtitle = "Move to the pane" },
            {
                id = "zoom",
                title = "Zoom",
                subtitle = "Fill the tab with it; zoom again to restore",
            },
            { id = "close", title = "Close", subtitle = "Stop its command and close it" },
        },
    }))
    if what == "focus" then
        call("session.focus_block", { session_id = ctx.session_id, block_id = id })
    elseif what == "zoom" then
        call("session.zoom_block", { session_id = ctx.session_id, block_id = id })
    elseif what == "close" then
        I.close_side_panes(ctx, label)
    end
    return what
end

-- Asks which layout to arrange the tab's side panes into.
function I.arrange_menu(ctx)
    local current
    for _, p in ipairs(I.pane_list(ctx)) do
        current = current or (tab_state(ctx).tab[p.id] or {}).layout
    end
    local layout = picked(rex.ui.pick({
        title = "Arrange side panes",
        items = I.layout_items(current, I.auto_layout(caller_size(ctx))),
    }))
    if not layout then return nil end
    return I.arrange(ctx, layout)
end

-- Closes the panes rex-beside opened in the caller's window, only those
-- labelled label when it is given, and evens out what is left. Returns the
-- count.
function I.close_side_panes(ctx, label)
    local st = tab_state(ctx)
    local ids = {}
    for id in pairs(st.tab) do
        if label == nil or st.blocks[id].label == label then ids[#ids + 1] = id end
    end
    local closed = close_blocks(ctx, st, ids)
    write_state(st.entries)
    if closed > 0 then balance(ctx, st) end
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

local defaults = { ratio = 45, place = "right", layout = "auto" }
-- setup's keys option: binding name -> the action it binds.
local key_actions = {
    pick_markdown = "beside_markdown",
    close_side_panes = "beside_close",
    arrange = "beside_arrange",
}

local function is_viewer(v)
    if type(v) ~= "table" then return false end
    if v.app ~= nil then return v.app == true or type(v.app) == "string" end
    return is_string_list(v)
end

-- The configuration from setup's options. A bad or unknown option is
-- reported through warn(message) and left at its default, so a typo never
-- stops the rest of init.lua from loading.
function I.check_config(opts, warn)
    local config =
        { ratio = defaults.ratio, place = defaults.place, layout = defaults.layout, keys = {} }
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
        elseif k == "layout" then
            if I.layouts[v] then
                config.layout = v
                config.layout_set = true
            else
                warn("layout must be auto, column, row, mixed or split; using " .. defaults.layout)
            end
        elseif k == "status" then
            if type(v) == "boolean" then
                config.status = v
            else
                warn("status must be true or false; using true")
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
function I.info(search_path, ctx, args_layout)
    local config = M.config or {}
    local layout = args_layout or config.layout or "auto"
    if layout == "auto" and ctx and ctx.block_id then
        local cols, rows = caller_size(ctx)
        if cols then
            layout = ("auto (here: %s, for %dx%d)"):format(I.auto_layout(cols, rows), cols, rows)
        end
    end
    local ok, viewer = pcall(
        I.resolve_viewer,
        { config = config.markdown_viewer },
        function(name) return I.find_executable(name, search_path) end,
        { leaf_follow = not I.leaf_theme_configured() }
    )
    local viewer_text
    if not ok then
        viewer_text = "error: " .. tostring(viewer)
    elseif viewer.kind == "app" then
        viewer_text = "app " .. (viewer.app == true and "(default)" or tostring(viewer.app))
    elseif viewer.argv[3] == I.leaf_appearance then
        viewer_text = viewer.argv[5] .. " -w (theme follows light/dark: arctic or ocean)"
    else
        viewer_text = table.concat(viewer.argv, " ")
    end
    -- What --layout reports: the setting and who set it, what auto picks
    -- here, and the layout this tab's side panes already use.
    local setting = args_layout or config.layout or "auto"
    local cols, rows, auto_pick, tab_layout, tab_panes
    if ctx and ctx.block_id then
        cols, rows = caller_size(ctx)
        auto_pick = I.auto_layout(cols, rows)
        local ok_tab, st = pcall(tab_state, ctx)
        tab_panes = 0
        for _, e in pairs(ok_tab and st.tab or {}) do
            tab_panes = tab_panes + 1
            tab_layout = tab_layout or e.layout
        end
    end
    return {
        version = M.version,
        place = config.place,
        ratio = config.ratio,
        layout = layout,
        setting = setting,
        setting_source = args_layout and "env" or (config.layout_set and "setup" or "default"),
        auto_pick = auto_pick,
        size = cols and (cols .. "x" .. rows) or nil,
        tab_layout = tab_layout or "none",
        tab_panes = tab_panes,
        viewer = viewer_text,
        state = I.state_path(),
        warnings = table.concat(M.warnings or {}, "; "),
    }
end

local category = "Beside"
local keywords = "rex-beside pane split side beside markdown"

-- Adds the module's version to an action's result, so bin/beside can tell
-- when it talks to an older or newer module.
local function versioned(result)
    result.version = M.version
    return result
end

---@class RexPaneSetupContext
---@field data_dir string? where to keep state (Amber and Rex pass it)

-- Registers rex-beside's actions. Rex runs this on every config load and
-- check, so it only registers: no file writes, no processes.
---@param opts table?
---@param ctx RexPaneSetupContext?
function M.setup(opts, ctx)
    M.warnings = {}
    M.config = I.check_config(opts, function(message)
        M.warnings[#M.warnings + 1] = message
        rex.log("warn", "beside: " .. message)
    end)
    M.ctx = ctx
    if registered then return M end
    registered = true

    rex.action({
        name = "beside_run",
        title = "Run Command Beside…",
        description = "Runs a command in a pane beside the calling pane without taking focus.",
        category = category,
        keywords = keywords,
        args = {
            label = "string?",
            argv = "string?",
            ratio = "number?",
            place = "string?",
            layout = "string?",
            keep = "string?",
            cwd = "string?",
        },
        run = function(actx, args)
            if not args.argv then
                if interactive(actx) then return I.run_prompt(actx) end
                error("label and argv are required", 0)
            end
            return versioned({
                block_id = I.open_beside(actx, {
                    label = args.label,
                    argv = I.decode_argv(args.argv),
                    ratio = args.ratio,
                    place = args.place,
                    layout = args.layout,
                    keep = truthy(args.keep),
                    wrap = true,
                    cwd = args.cwd,
                }),
            })
        end,
    })

    rex.action({
        name = "beside_markdown",
        title = "Show Markdown Beside…",
        description = "Shows a Markdown file beside the calling pane; from the palette, picks one in this repository.",
        category = category,
        keywords = keywords,
        args = {
            path = "string?",
            viewer = "string?",
            app = "string?",
            ratio = "number?",
            place = "string?",
            layout = "string?",
            search_path = "string?",
        },
        run = function(actx, args)
            if not args.path then
                if interactive(actx) then return I.show_markdown_pick(actx) end
                error("path is required", 0)
            end
            return versioned(I.show_markdown(actx, args))
        end,
    })

    rex.action({
        name = "beside_close",
        title = "Close Side Panes",
        description = "Closes the panes rex-beside opened in this tab.",
        category = category,
        keywords = keywords,
        args = { label = "string?" },
        run = function(actx, args)
            return versioned({ closed = I.close_side_panes(actx, args.label) })
        end,
    })

    rex.action({
        name = "beside_arrange",
        title = "Arrange Side Panes…",
        description = "Moves this tab's side panes into a layout; without one, re-picks it for the pane's size.",
        category = category,
        keywords = keywords .. " layout arrange column row mixed",
        args = { layout = "string?" },
        run = function(actx, args)
            if not args.layout and interactive(actx) then return I.arrange_menu(actx) end
            local layout, moved = I.arrange(actx, args.layout)
            return versioned({ layout = layout, moved = moved })
        end,
    })

    rex.action({
        name = "beside_status",
        title = "Side Panes…",
        description = "Lists this tab's side panes with what each is doing or how it ended.",
        category = category,
        keywords = keywords .. " status running done error",
        args = { label = "string?" },
        run = function(actx, args)
            if interactive(actx) then return I.panes_menu(actx) end
            return versioned({ report = I.status(actx, args.label), runs = I.runs_dir() })
        end,
    })

    rex.action({
        name = "beside_info",
        title = "rex-beside Info",
        description = "Reports rex-beside's version, settings and Markdown viewer.",
        category = category,
        keywords = keywords,
        args = { search_path = "string?", layout = "string?" },
        run = function(actx, args) return I.info(args.search_path, actx, args.layout) end,
    })

    for name, chord in pairs(M.config.keys) do
        rex.bind(chord, key_actions[name])
    end
    return M
end

return M
