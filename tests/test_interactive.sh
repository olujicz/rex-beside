#!/bin/sh
# Tests for close_side_panes and opt-in key bindings.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

# close_side_panes closes what rex-pane opened in this window, never the caller.
rp_do pane_beside label=a argv='["sleep","60"]' >/dev/null || rp_fail "open a"
rp_do pane_beside label=b argv='["sleep","60"]' >/dev/null || rp_fail "open b"
out=$(rp_do close_side_panes) || rp_fail "close_side_panes failed: $out"
[ "$(printf '%s' "$out" | jq -c .)" = '{"closed":2}' ] || rp_fail "close result: $out"
rp_wait "[ \"\$(rp_blocks | jq --arg w '$RP_WINDOW' '[.blocks[] | select(.window_id == \$w)] | length')\" = 1 ]" 5 ||
    rp_fail "panes left in the window: $(rp_blocks | jq -c '[.blocks[].label]')"
rp_blocks | jq -e --arg b "$RP_BLOCK" '[.blocks[] | select(.block_id == $b)] | length == 1' >/dev/null ||
    rp_fail "caller was closed"

# Closing in one session keeps the other session's panes tracked.
other=$(rex new "rex-pane-test-$$-b" -c "$RP_TMP" --json) || rp_fail "second session"
other_session=$(printf '%s' "$other" | jq -r .session_id)
other_block=$(printf '%s' "$other" | jq -r '.initial_windows[0].block_ids[0]')
trap 'rex kill "$other_session" >/dev/null 2>&1; rp_session_stop' EXIT
REX_BLOCK=$other_block rex do "$RP_HARNESS" --action pane_beside label=b2 argv='["sleep","60"]' >/dev/null ||
    rp_fail "open in second session"
rp_do pane_beside label=a2 argv='["sleep","60"]' >/dev/null || rp_fail "open a2"
[ "$(rp_do close_side_panes | jq -c .)" = '{"closed":1}' ] || rp_fail "close in first session"
out=$(REX_BLOCK=$other_block rex do "$RP_HARNESS" --action close_side_panes | jq -c .)
[ "$out" = '{"closed":1}' ] || rp_fail "second session lost its tracked pane: $out"

# Keys are bound only when setup asks for them.
check() { rex config check "$RP_REPO/tests/fixtures/$1" 2>&1; }
check init_keys.lua | grep -qx 'bindings: 2' || rp_fail "keys: $(check init_keys.lua | head -5)"
check init_nokeys.lua | grep -qx 'bindings: 0' || rp_fail "no keys: $(check init_nokeys.lua | head -5)"
check init_nokeys.lua | grep -qx 'actions: 4' || rp_fail "actions: $(check init_nokeys.lua | head -7)"
exit 0
