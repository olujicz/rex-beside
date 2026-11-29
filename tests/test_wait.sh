#!/bin/sh
# -w --timeout and --wait: a command that ends in time hands back its output
# and status; one that doesn't keeps running in its pane, exit 75, and
# --wait collects it later.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

cli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }

# Done in time: its output and status.
out=$(cli -w --timeout 10 q -- sh -c 'echo a; echo b; exit 3' 2>/dev/null)
[ $? -eq 3 ] || rp_fail "in time: exit status"
[ "$out" = "$(printf 'a\nb')" ] || rp_fail "in time: output is $out"

# Still running: 75, a message naming the pane, the pane stays open.
start=$(date +%s)
out=$(cli -w --timeout 1 s -- sh -c 'echo start; sleep 3; echo end; exit 4' 2>"$RP_TMP/s.err")
[ $? -eq 75 ] || rp_fail "slow: exit status"
[ $(($(date +%s) - start)) -le 3 ] || rp_fail "slow: waited too long"
[ -z "$out" ] || rp_fail "slow: printed $out"
grep -q 's is still running in pane block:' "$RP_TMP/s.err" || rp_fail "slow: stderr is $(cat "$RP_TMP/s.err")"
cli --status s | grep -q '^s  *working' || rp_fail "slow: status is $(cli --status s)"

# --wait --timeout gives up with 75 too, then --wait collects it, as often
# as asked.
cli --wait s --timeout 0 >/dev/null 2>&1
[ $? -eq 75 ] || rp_fail "--wait --timeout 0: exit status"
out=$(cli --wait s)
[ $? -eq 4 ] || rp_fail "--wait: exit status"
[ "$out" = "$(printf 'start\nend')" ] || rp_fail "--wait: output is $out"
out=$(cli --wait s)
[ $? -eq 4 ] || rp_fail "second --wait: exit status"

# A pane closed before its command ends is an error.
cli -k c -- sleep 30 >/dev/null || rp_fail "c: start"
(sleep 1 && cli --close c) &
err=$(cli --wait c 2>&1)
[ $? -eq 1 ] || rp_fail "closed pane: exit status"
case $err in *"pane was closed before the command finished"*) ;; *) rp_fail "closed pane: $err" ;; esac
wait

# No such pane.
err=$(cli --wait nope 2>&1) && rp_fail "--wait nope succeeded"
case $err in *"no pane labelled nope"*) ;; *) rp_fail "--wait nope: $err" ;; esac

# Usage errors.
cli --timeout 5 l -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--timeout without -w"
cli --wait >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--wait without a label"
cli --after 5 l -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--after is gone"
exit 0
