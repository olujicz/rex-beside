#!/bin/sh
# Tests for beside_close, and the actions setup registers.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

# With a label, only that pane closes.
rp_do beside_run label=a argv='["sleep","60"]' >/dev/null || rp_fail "open a"
rp_do beside_run label=b argv='["sleep","60"]' >/dev/null || rp_fail "open b"
[ "$(rp_do beside_close label=a | jq .closed)" = 1 ] || rp_fail "close label=a"
[ "$(rp_count_label a)" = 0 ] && [ "$(rp_count_label b)" = 1 ] || rp_fail "label close hit the wrong pane"
[ "$(rp_do beside_close label=nope | jq .closed)" = 0 ] || rp_fail "close of a missing label"

# Without one, it closes what rex-beside opened in this window, never the caller.
rp_do beside_run label=a argv='["sleep","60"]' >/dev/null || rp_fail "reopen a"
out=$(rp_do beside_close force=1) || rp_fail "beside_close failed: $out"
[ "$(printf '%s' "$out" | jq .closed)" = 2 ] || rp_fail "close result: $out"
rp_wait "[ \"\$(rp_blocks | jq --arg w '$RP_WINDOW' '[.blocks[] | select(.window_id == \$w)] | length')\" = 1 ]" 5 ||
    rp_fail "panes left in the window: $(rp_blocks | jq -c '[.blocks[].label]')"
rp_blocks | jq -e --arg b "$RP_BLOCK" '[.blocks[] | select(.block_id == $b)] | length == 1' >/dev/null ||
    rp_fail "caller was closed"

# Closing in one session keeps the other session's panes tracked.
other=$(rex new "rex-beside-test-$$-b" -c "$RP_TMP" --json) || rp_fail "second session"
other_session=$(printf '%s' "$other" | jq -r .session_id)
other_block=$(printf '%s' "$other" | jq -r '.initial_windows[0].block_ids[0]')
trap 'rex kill "$other_session" >/dev/null 2>&1; rp_session_stop' EXIT
REX_BLOCK=$other_block rex do "$RP_HARNESS" --action beside_run label=b2 argv='["sleep","60"]' >/dev/null ||
    rp_fail "open in second session"
rp_do beside_run label=a2 argv='["sleep","60"]' >/dev/null || rp_fail "open a2"
[ "$(rp_do beside_close force=1 | jq .closed)" = 1 ] || rp_fail "close in first session"
out=$(REX_BLOCK=$other_block rex do "$RP_HARNESS" --action beside_close force=1 | jq .closed)
[ "$out" = 1 ] || rp_fail "second session lost its tracked pane: $out"

# setup registers the actions and binds no keys.
check() { rex config check "$RP_REPO/tests/fixtures/$1" 2>&1; }
check init_plain.lua | grep -qx 'bindings: 0' || rp_fail "bindings: $(check init_plain.lua | head -5)"
check init_plain.lua | grep -qx 'actions: 20' || rp_fail "actions: $(check init_plain.lua | head -7)"
# The keys block binds ten chords Rex accepts.
env -u REX_BLOCK REX_CONFIG=/nonexistent "$RP_REPO/bin/beside" keys | sed 1d >"$RP_TMP/init_keys.lua"
check() { rex config check "$1" 2>&1; }
check "$RP_TMP/init_keys.lua" | grep -qx 'bindings: 10' || rp_fail "keys: $(check "$RP_TMP/init_keys.lua")"
exit 0
