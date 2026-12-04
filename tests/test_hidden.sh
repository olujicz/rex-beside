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
# beside move hides it again.
cli move bad -p hidden >/dev/null || rp_fail "bad: move -p hidden failed"
[ "$(layer_state "$bad")" = minimized ] || rp_fail "bad: move left the float $(layer_state "$bad")"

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

# keep=1: a stopped command (130) stays too, still hidden.
stopped=$(block_of "$(rp_do beside_run label=stopped keep=1 place=hidden argv='["sh","-c","exit 130"]')")
rp_wait "rp_do beside_status label=stopped | jq -r .report | grep -q '	idle	'" 10 ||
    rp_fail "stopped: never idle: $(rp_do beside_status label=stopped)"
sleep 0.5
exists "$stopped" || rp_fail "stopped: a kept pane closed"
[ "$(layer_state "$stopped")" = minimized ] || rp_fail "stopped: float is $(layer_state "$stopped")"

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

# beside move brings a running hidden pane into view and hides it again,
# keeping its block and its process.
pid() { rex block call -s "$RP_SESSION" -b "$1" process | jq -r '.child.pid // .pid // empty'; }
mv=$(block_of "$(rp_do beside_run label=mv place=hidden argv='["sleep","60"]')")
before=$(pid "$mv")
[ -n "$before" ] || rp_fail "move: no process: $(rex block call -s "$RP_SESSION" -b "$mv" process)"
out=$(cli move mv -p right) || rp_fail "move right: exit status"
[ "$out" = "$mv" ] || rp_fail "move right: printed $out"
[ -z "$(layer "$mv")" ] || rp_fail "move right: still in a float: $(layer "$mv")"
exists "$mv" || rp_fail "move right: the pane is gone"
[ "$(pid "$mv")" = "$before" ] || rp_fail "move right: the process changed"
cli status mv | grep -q '^mv  *working ' || rp_fail "move right: status is $(cli status mv)"
[ "$(focused)" = "$RP_BLOCK" ] || rp_fail "move right: focus moved to $(focused)"
out=$(cli move mv -p hidden) || rp_fail "move hidden: exit status"
[ "$out" = "$mv" ] || rp_fail "move hidden: printed $out"
[ "$(layer_state "$mv")" = minimized ] || rp_fail "move hidden: float is $(layer_state "$mv")"
[ "$(pid "$mv")" = "$before" ] || rp_fail "move hidden: the process changed"
cli status mv | grep -q '\[hidden\]' || rp_fail "move hidden: status is $(cli status mv)"

# beside wait on a hidden run that succeeds (no -w): the pane closes only
# after run.sh has exited, so wait reads the success.
cli run hw -p hidden -- sh -c 'sleep 2' >/dev/null || rp_fail "hw: run failed"
cli wait hw >/dev/null || rp_fail "hw: wait exit status $?"
rp_wait "[ \"\$(rp_count_label hw)\" = 0 ]" 10 || rp_fail "hw: the pane stayed after a success"

# A pane started hidden and moved into view is still closed by beside wait
# after a success.
cli run mw -p hidden -k -- sh -c 'sleep 2' >/dev/null || rp_fail "mw: run failed"
cli move mw -p right >/dev/null || rp_fail "mw: move failed"
[ -z "$(layer "$(cli status mw | awk '{ print $3 }')")" ] || rp_fail "mw: still in a float"
cli wait mw >/dev/null || rp_fail "mw: wait exit status"
[ "$(rp_count_label mw)" = 0 ] || rp_fail "mw: the pane stayed after wait read a success"

# A pane started visible can't be moved.
cli run vis -- sleep 60 >/dev/null || rp_fail "vis: run failed"
err=$(cli move vis -p hidden 2>&1)
[ $? -eq 1 ] || rp_fail "move vis: exit status"
case $err in *"only panes started with -p hidden can be moved"*) ;; *) rp_fail "move vis: $err" ;; esac
exit 0
