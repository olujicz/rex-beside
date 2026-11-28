#!/bin/sh
# Tests for rex_pane_close and opt-in key bindings.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

# With a label, only that pane closes.
rp_do rex_pane_run label=a argv='["sleep","60"]' >/dev/null || rp_fail "open a"
rp_do rex_pane_run label=b argv='["sleep","60"]' >/dev/null || rp_fail "open b"
[ "$(rp_do rex_pane_close label=a | jq .closed)" = 1 ] || rp_fail "close label=a"
[ "$(rp_count_label a)" = 0 ] && [ "$(rp_count_label b)" = 1 ] || rp_fail "label close hit the wrong pane"
[ "$(rp_do rex_pane_close label=nope | jq .closed)" = 0 ] || rp_fail "close of a missing label"

# Without one, it closes what rex-pane opened in this window, never the caller.
rp_do rex_pane_run label=a argv='["sleep","60"]' >/dev/null || rp_fail "reopen a"
out=$(rp_do rex_pane_close) || rp_fail "rex_pane_close failed: $out"
[ "$(printf '%s' "$out" | jq .closed)" = 2 ] || rp_fail "close result: $out"
rp_wait "[ \"\$(rp_blocks | jq --arg w '$RP_WINDOW' '[.blocks[] | select(.window_id == \$w)] | length')\" = 1 ]" 5 ||
    rp_fail "panes left in the window: $(rp_blocks | jq -c '[.blocks[].label]')"
rp_blocks | jq -e --arg b "$RP_BLOCK" '[.blocks[] | select(.block_id == $b)] | length == 1' >/dev/null ||
    rp_fail "caller was closed"

# Closing in one session keeps the other session's panes tracked.
other=$(rex new "rex-pane-test-$$-b" -c "$RP_TMP" --json) || rp_fail "second session"
other_session=$(printf '%s' "$other" | jq -r .session_id)
other_block=$(printf '%s' "$other" | jq -r '.initial_windows[0].block_ids[0]')
trap 'rex kill "$other_session" >/dev/null 2>&1; rp_session_stop' EXIT
REX_BLOCK=$other_block rex do "$RP_HARNESS" --action rex_pane_run label=b2 argv='["sleep","60"]' >/dev/null ||
    rp_fail "open in second session"
rp_do rex_pane_run label=a2 argv='["sleep","60"]' >/dev/null || rp_fail "open a2"
[ "$(rp_do rex_pane_close | jq .closed)" = 1 ] || rp_fail "close in first session"
out=$(REX_BLOCK=$other_block rex do "$RP_HARNESS" --action rex_pane_close | jq .closed)
[ "$out" = 1 ] || rp_fail "second session lost its tracked pane: $out"

# Keys are bound only when setup asks for them.
check() { rex config check "$RP_REPO/tests/fixtures/$1" 2>&1; }
check init_keys.lua | grep -qx 'bindings: 2' || rp_fail "keys: $(check init_keys.lua | head -5)"
check init_nokeys.lua | grep -qx 'bindings: 0' || rp_fail "no keys: $(check init_nokeys.lua | head -5)"
check init_nokeys.lua | grep -qx 'actions: 5' || rp_fail "actions: $(check init_nokeys.lua | head -7)"
exit 0
