#!/bin/sh
# Integration tests for the rex_pane_run action.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

focused() { rp_view | jq -r --arg w "$RP_WINDOW" '.windows[] | select(.window_id == $w) | .focused_block_id'; }
exists() { rp_blocks | jq -e --arg b "$1" '[.blocks[] | select(.block_id == $b)] | length == 1' >/dev/null; }

# Opens a pane labelled logs and returns its ID.
out=$(rp_do rex_pane_run label=logs argv='["sleep","60"]') || rp_fail "pane_beside failed: $out"
first=$(printf '%s' "$out" | jq -r .block_id)
[ "$(printf '%s' "$out" | jq -r .version)" = "$(jq -r .version "$RP_REPO/.claude-plugin/plugin.json")" ] ||
    rp_fail "result lacks the module version: $out"
case $first in block:*) ;; *) rp_fail "no block_id in: $out" ;; esac
[ "$(rp_count_label logs)" = 1 ] || rp_fail "expected one logs pane"
exists "$first" || rp_fail "returned block_id is not in the session"

# Focus stays in the caller.
[ "$(focused)" = "$RP_BLOCK" ] || rp_fail "focus moved to $(focused)"

# Same label replaces.
second=$(rp_do rex_pane_run label=logs argv='["sleep","60"]' | jq -r .block_id)
[ "$(rp_count_label logs)" = 1 ] || rp_fail "replace left $(rp_count_label logs) logs panes"
[ "$second" != "$first" ] || rp_fail "pane was not replaced"
[ "$(focused)" = "$RP_BLOCK" ] || rp_fail "focus moved after replace"

# A pane rex-pane didn't open is never replaced: here the caller itself,
# labelled by the user. The call is refused and opens nothing.
rex api call session.set_block_label \
    "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$RP_BLOCK\",\"label\":\"claude\"}" >/dev/null ||
    rp_fail "cannot label the caller"
err=$(rp_do rex_pane_run label=claude argv='["sleep","60"]' 2>&1) && rp_fail "replaced a pane it didn't open"
printf '%s' "$err" | grep -q "rex-pane didn't open" || rp_fail "foreign label message: $err"
exists "$RP_BLOCK" || rp_fail "caller pane was closed"
[ "$(rp_count_label claude)" = 1 ] || rp_fail "expected only the caller labelled claude"

# keep=1 leaves the pane open after the command exits; without it, it closes.
kept=$(rp_do rex_pane_run label=kept keep=1 argv='["sh","-c","sleep 0.5"]' | jq -r .block_id)
gone=$(rp_do rex_pane_run label=gone argv='["sh","-c","sleep 0.5"]' | jq -r .block_id)
sleep 2
exists "$kept" || rp_fail "keep=1 pane closed"
exists "$gone" && rp_fail "pane without keep stayed open"

# place=below makes a vertical split.
rp_do rex_pane_run label=below place=below ratio=30 argv='["sleep","60"]' >/dev/null || rp_fail "place=below failed"
rp_view | jq -e '[.. | objects | select(.direction? == "vertical")] | length > 0' >/dev/null ||
    rp_fail "no vertical split after place=below"

# Bad place is rejected with the helper's message.
err=$(rp_do rex_pane_run label=x place=middle argv='["true"]' 2>&1) && rp_fail "place=middle succeeded"
printf '%s' "$err" | grep -q "place must be right, below, left or above" || rp_fail "bad place message: $err"

# Without a caller pane the action refuses.
err=$(env -u REX_BLOCK rex do "$RP_HARNESS" --action rex_pane_run label=x argv='["true"]' 2>&1) &&
    rp_fail "ran without a caller pane"
printf '%s' "$err" | grep -q "Run this from a Rex pane" || rp_fail "no-caller message: $err"

# Opened panes are recorded in the state file.
state=$XDG_STATE_HOME/rex-pane/panes.json
[ -s "$state" ] || rp_fail "no state file at $state"
jq -e --arg b "$second" 'map(.block_id) | index($b) != null' "$state" >/dev/null || rp_fail "state file lacks $second"
exit 0
