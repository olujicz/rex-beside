#!/bin/sh
# Hidden panes (-p hidden): run and watch in a minimized float of the
# caller's tab. A success or a stop closes the pane; a failure brings it
# into view without taking focus.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

cli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }
exists() { rp_blocks | jq -e --arg b "$1" '[.blocks[] | select(.block_id == $b)] | length == 1' >/dev/null; }
focused() { rp_view | jq -r --arg w "$RP_WINDOW" '.windows[] | select(.window_id == $w) | .focused_block_id'; }
# layer BLOCK: the floating layer holding BLOCK, as JSON, or nothing.
layer() {
    rp_view | jq -c --arg b "$1" \
        '.windows[].layers[] | select(.kind == "floating" and any(.blocks[]; .block_id == $b))'
}
# layer_state BLOCK: its float's state, "normal" when Rex gives none.
layer_state() { layer "$1" | jq -r '.state // "normal"'; }
block_of() { printf '%s' "$1" | jq -r .block_id; }

# A command that succeeds: in a minimized float while it runs, gone after.
ok=$(block_of "$(rp_do beside_run label=ok place=hidden argv='["sh","-c","sleep 1"]')")
[ -n "$(layer "$ok")" ] || rp_fail "ok: not in a float: $(rp_view)"
[ "$(layer_state "$ok")" = minimized ] || rp_fail "ok: float is $(layer_state "$ok")"
[ "$(focused)" = "$RP_BLOCK" ] || rp_fail "ok: focus moved to $(focused)"
cli status | grep -q '^ok  *working .*\[hidden\] ' || rp_fail "ok: status is $(cli status)"
rp_wait "! exists '$ok'" 10 || rp_fail "ok: the pane stayed after a success"
[ -z "$(layer "$ok")" ] || rp_fail "ok: its float stayed"

# A command that fails: still there afterwards, its float in view, focus
# still on the caller.
bad=$(block_of "$(rp_do beside_run label=bad place=hidden argv='["sh","-c","sleep 1; exit 3"]')")
rp_wait "[ \"\$(layer_state '$bad')\" = normal ]" 10 || rp_fail "bad: not revealed: $(layer "$bad")"
exists "$bad" || rp_fail "bad: the pane closed"
[ "$(focused)" = "$RP_BLOCK" ] || rp_fail "bad: focus moved to $(focused)"

# A quick failure, which Rex would keep anyway, is revealed the same way.
quick=$(block_of "$(rp_do beside_run label=quick place=hidden argv='["sh","-c","exit 3"]')")
rp_wait "[ \"\$(layer_state '$quick')\" = normal ]" 10 || rp_fail "quick: not revealed: $(layer "$quick")"
exists "$quick" || rp_fail "quick: the pane closed"

# Through the command with -w: the output and status, then the pane is gone.
out=$(cli run t -p hidden -w -- sh -c 'echo hi') || rp_fail "-w: exit status"
[ "$out" = hi ] || rp_fail "-w: output is $out"
[ "$(rp_count_label t)" = 0 ] || rp_fail "-w: the pane stayed after a success"

# -w on a failure: its status, and the pane stays in view.
out=$(cli run tf -p hidden -w -- sh -c 'echo no; exit 4')
[ $? -eq 4 ] || rp_fail "-w failed: exit status"
[ "$(rp_count_label tf)" = 1 ] || rp_fail "-w failed: the pane is gone"

# keep=1: a success stays, still hidden.
kept=$(block_of "$(rp_do beside_run label=kept keep=1 place=hidden argv='["true"]')")
rp_wait "rp_do beside_status label=kept | jq -r .report | grep -q '	done	'" 10 ||
    rp_fail "kept: never done: $(rp_do beside_status label=kept)"
sleep 0.5
exists "$kept" || rp_fail "kept: the pane closed"
[ "$(layer_state "$kept")" = minimized ] || rp_fail "kept: float is $(layer_state "$kept")"

# Closing a running hidden pane by label removes it and its float.
run=$(block_of "$(rp_do beside_run label=run place=hidden argv='["sleep","60"]')")
rp_do beside_close label=run >/dev/null || rp_fail "close: failed"
! exists "$run" || rp_fail "close: the pane stayed"
[ -z "$(layer "$run")" ] || rp_fail "close: its float stayed"

# A watch that settles closes; one whose --fail matches stays, in view.
w=$(block_of "$(rp_do beside_run label=w watch=1 place=hidden every=1 until_check=true argv='["true"]')")
rp_wait "! exists '$w'" 15 || rp_fail "watch: the pane stayed after settling"
wf=$(block_of "$(rp_do beside_run label=wf watch=1 place=hidden every=1 fail_check=true argv='["false"]')")
rp_wait "[ \"\$(layer_state '$wf')\" = normal ]" 15 || rp_fail "watch fail: not revealed: $(layer "$wf")"
exists "$wf" || rp_fail "watch fail: the pane closed"
exit 0
