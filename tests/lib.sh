# Shared helpers for rex-beside's integration tests. Source from a test script.
# Tests run against the local Rex server in a throwaway session.

# The checkout's real path, as Rex and git report it: the external pwd
# asks the system, so a link or, on macOS, a path typed in other case
# (~/projects for ~/Projects) doesn't make paths compare unequal. The
# shell's own pwd -P resolves links but keeps the case as typed.
RP_REPO=$(cd "$(dirname "$0")/.." && env pwd -P)
RP_HARNESS=$RP_REPO/tests/harness.lua
RP_TMP=$RP_REPO/tests/tmp/$$
export RP_REPO RP_HARNESS RP_TMP

# True when $1 is a symlink into this checkout.
points_into_repo() { [ -L "$1" ] && case $(readlink "$1") in "$RP_REPO"/*) true ;; *) false ;; esac; }

# The version the plugin manifest states.
rp_version() { jq -r .version "$RP_REPO/.claude-plugin/plugin.json"; }

# Writes a harness like tests/harness.lua that passes OPTS (a Lua table) to
# setup, and prints its path: rp_harness_with NAME OPTS
rp_harness_with() {
    mkdir -p "$RP_TMP"
    printf 'package.path = "%s/lua/?.lua;%s/lua/?/init.lua;" .. package.path\nrequire("rex-beside").setup(%s)\n' \
        "$RP_REPO" "$RP_REPO" "$2" >"$RP_TMP/$1.lua"
    printf '%s\n' "$RP_TMP/$1.lua"
}

rp_fail() {
    printf 'FAIL %s: %s\n' "$(basename "$0")" "$*" >&2
    exit 1
}

# Creates session rex-beside-test-PID; exports RP_SESSION, RP_WINDOW, RP_BLOCK.
rp_session_start() {
    mkdir -p "$RP_TMP"
    out=$(rex new "rex-beside-test-$$" -c "$RP_TMP" --json) || rp_fail "cannot create a test session"
    RP_SESSION=$(printf '%s' "$out" | jq -r .session_id)
    RP_WINDOW=$(printf '%s' "$out" | jq -r '.initial_windows[0].window_id')
    RP_BLOCK=$(printf '%s' "$out" | jq -r '.initial_windows[0].block_ids[0]')
    export RP_SESSION RP_WINDOW RP_BLOCK
    # Isolate the pane state file from the user's own.
    XDG_STATE_HOME=$RP_TMP/state
    export XDG_STATE_HOME
}

rp_session_stop() {
    [ -n "${RP_SESSION:-}" ] && rex kill "$RP_SESSION" >/dev/null 2>&1
    rm -rf "$RP_TMP"
}

rp_blocks() {
    rex api call session.list_blocks "{\"session_id\":\"$RP_SESSION\"}"
}

rp_view() {
    rex api call session.view "{\"session_id\":\"$RP_SESSION\"}"
}

# Number of blocks with LABEL in the test window.
rp_count_label() {
    rp_blocks | jq --arg w "$RP_WINDOW" --arg l "$1" \
        '[.blocks[] | select(.window_id == $w and .label == $l)] | length'
}

# Runs an action from the harness as if called from the test pane.
rp_do() {
    REX_BLOCK=$RP_BLOCK rex do "$RP_HARNESS" --action "$@"
}

# Waits up to $2 seconds (default 5) for command $1 to succeed.
rp_wait() {
    i=0
    while ! eval "$1" >/dev/null 2>&1; do
        i=$((i + 1))
        [ "$i" -gt "$(( ${2:-5} * 10 ))" ] && return 1
        sleep 0.1
    done
}

# Puts tests/rex_shim.sh first on PATH as rex.
rp_shim() {
    mkdir -p "$RP_TMP/shim"
    ln -sf "$RP_REPO/tests/rex_shim.sh" "$RP_TMP/shim/rex"
    RP_SHIM_LOG=$RP_TMP/shim.log RP_KEYMAP=$RP_TMP/keymap PATH=$RP_TMP/shim:$PATH
    printf 'KEY ACTION ARGS SOURCE\n' >"$RP_KEYMAP"
    export RP_SHIM_LOG RP_KEYMAP PATH
}
