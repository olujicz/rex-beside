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
out=$(cli run -w --timeout 10 q -- sh -c 'echo a; echo b; exit 3' 2>/dev/null)
[ $? -eq 3 ] || rp_fail "in time: exit status"
[ "$out" = "$(printf 'a\nb')" ] || rp_fail "in time: output is $out"

# Still running: 75, a message naming the pane, the pane stays open.
start=$(date +%s)
out=$(cli run -w --timeout 1 s -- sh -c 'echo start; sleep 3; echo end; exit 4' 2>"$RP_TMP/s.err")
[ $? -eq 75 ] || rp_fail "slow: exit status"
[ $(($(date +%s) - start)) -le 3 ] || rp_fail "slow: waited too long"
[ -z "$out" ] || rp_fail "slow: printed $out"
grep -q 's is still running in pane block:' "$RP_TMP/s.err" || rp_fail "slow: stderr is $(cat "$RP_TMP/s.err")"
cli status s | grep -q '^s  *working' || rp_fail "slow: status is $(cli status s)"

# --wait --timeout gives up with 75 too, then --wait collects it, as often
# as asked.
cli wait s --timeout 0 >/dev/null 2>&1
[ $? -eq 75 ] || rp_fail "--wait --timeout 0: exit status"
out=$(cli wait s)
[ $? -eq 4 ] || rp_fail "--wait: exit status"
[ "$out" = "$(printf 'start\nend')" ] || rp_fail "--wait: output is $out"
out=$(cli wait s)
[ $? -eq 4 ] || rp_fail "second --wait: exit status"

# A pane closed before its command ends is an error.
cli run -k c -- sleep 30 >/dev/null || rp_fail "c: start"
(sleep 1 && cli close c) &
err=$(cli wait c 2>&1)
[ $? -eq 1 ] || rp_fail "closed pane: exit status"
case $err in *"pane was closed before the command finished"*) ;; *) rp_fail "closed pane: $err" ;; esac
wait

# A pane gone before rex wait starts (exit 3, not found): a message, not
# a silent 3. A stand-in rex reports that; everything else is the real one.
mkdir -p "$RP_TMP/gone"
cat >"$RP_TMP/gone/rex" <<EOF
#!/bin/sh
case "\$1 \$2" in
    "wait block:"*) exit 3 ;;
    "block inspect") exit 1 ;;
esac
exec "$(command -v rex)" "\$@"
EOF
chmod +x "$RP_TMP/gone/rex"
cli run -k g -- sleep 30 >/dev/null || rp_fail "g: start"
err=$(PATH=$RP_TMP/gone:$PATH cli wait g 2>&1)
[ $? -eq 3 ] || rp_fail "gone pane: exit status"
case $err in *"g pane was closed before beside could wait for it"*) ;; *) rp_fail "gone pane: '$err'" ;; esac
cli close --force g

# Rex doesn't answer the question whether it still runs: said so, not "no
# pane labelled" from wait, and not "still running" from run.
mkdir -p "$RP_TMP/mute"
cat >"$RP_TMP/mute/rex" <<EOF
#!/bin/sh
if [ "\$1" = do ]; then
    cat >"$RP_TMP/mute/in"
    if grep -q beside_status "$RP_TMP/mute/in"; then
        echo "beside: no answer" >&2
        exit 1
    fi
    exec "$(command -v rex)" "\$@" <"$RP_TMP/mute/in"
fi
exec "$(command -v rex)" "\$@"
EOF
chmod +x "$RP_TMP/mute/rex"
err=$(PATH=$RP_TMP/mute:$PATH cli run -w --timeout 1 m -- sleep 30 2>&1 >/dev/null)
[ $? -eq 75 ] || rp_fail "no answer, run: exit status, $err"
case $err in *"didn't say whether m still runs"*) ;; *) rp_fail "no answer, run: $err" ;; esac
err=$(PATH=$RP_TMP/mute:$PATH cli wait m 2>&1)
[ $? -eq 1 ] || rp_fail "no answer, wait: exit status"
[ "$err" = "beside: no answer" ] || rp_fail "no answer, wait: $err"
cli close m

# No such pane.
err=$(cli wait nope 2>&1) && rp_fail "--wait nope succeeded"
case $err in *"no pane labelled nope"*) ;; *) rp_fail "--wait nope: $err" ;; esac

# A pane that closed itself after its command succeeded: exit 0, not
# "closed before the command finished".
cli run ok -- sleep 2 >/dev/null || rp_fail "ok: start"
cli wait ok >/dev/null 2>"$RP_TMP/ok.err" || rp_fail "--wait after success: $(cat "$RP_TMP/ok.err")"

# --timeout 0 at once, before the pane has reported anything, is still
# running, not an unlimited wait.
start=$(date +%s)
cli run -w --timeout 0 z -- sleep 5 >/dev/null 2>&1
[ $? -eq 75 ] || rp_fail "-w --timeout 0: exit status"
[ $(($(date +%s) - start)) -le 3 ] || rp_fail "-w --timeout 0 waited"
cli close z
# Leading zeros are decimal.
cli run -w --timeout 08 l0 -- true >/dev/null || rp_fail "-w --timeout 08"

# A command still running isn't replaced or closed without --force.
cli run -k run -- sleep 30 >/dev/null || rp_fail "run: start"
rp_wait "cli status run | grep -q '^run  *working'" 10 || rp_fail "run never reported working"
err=$(cli run run -- true 2>&1) && rp_fail "replaced a running command"
case $err in *"the run pane's command is still running"*"--force"*) ;; *) rp_fail "replace message: $err" ;; esac
cli close --finished || rp_fail "close --finished failed"
cli status run | grep -q '^run  *working' || rp_fail "close --finished closed a running command"
cli run --force run -- true >/dev/null || rp_fail "--force did not replace it"
# Naming the label closes it.
cli run -k named -- sleep 30 >/dev/null || rp_fail "named: start"
rp_wait "cli status named | grep -q '^named  *working'" 10 || rp_fail "named never reported working"
cli close named || rp_fail "--close LABEL of a running command"
cli run -k run2 -- sleep 30 >/dev/null || rp_fail "run2: start"
rp_wait "cli status run2 | grep -q '^run2  *working'" 10 || rp_fail "run2 never reported working"
cli close --all || rp_fail "close --all"
[ "$(rp_count_label run2)" = 0 ] || rp_fail "close --all left the pane"
cli status --force >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--force with --status"

# A status the command reports itself (OSC 7501) doesn't end it: it is still
# running for --timeout, and isn't replaced or closed without --force.
for state in blocked 'done'; do
    # shellcheck disable=SC2016 # $1 is the inner sh's
    set -- sh -c 'printf "\033]7501;state=%s:app=probe\033\\" "$1"; sleep 30' sh "$state"
    start=$(date +%s)
    cli run -w --timeout 2 own -- "$@" >/dev/null 2>&1
    [ $? -eq 75 ] || rp_fail "own $state: exit status"
    [ $(($(date +%s) - start)) -le 10 ] || rp_fail "own $state: --timeout ignored"
    err=$(cli run own -- true 2>&1) && rp_fail "own $state: replaced a running command"
    case $err in *"own pane's command is still running"*) ;; *) rp_fail "own $state: $err" ;; esac
    cli close --finished || rp_fail "own $state: close --finished failed"
    [ "$(rp_count_label own)" = 1 ] || rp_fail "own $state: close --finished closed it"
    cli close own || rp_fail "own $state: close"
done

# --asks: blocked while it runs (Rex marks the tab), and still running.
cli run --asks ask -- sh -c 'sleep 4; exit 5' >/dev/null || rp_fail "ask: start"
rp_wait "cli status ask | grep -q '^ask  *blocked.*Waiting for you: sh'" 10 || rp_fail "ask: $(cli status ask)"
status=$(rex api call "com.superlogical.terminal.program_status" \
    "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$(cli status ask | grep -o 'block:[^ ]*')\"}")
printf '%s' "$status" | jq -e '.records[0] | .state == "blocked" and .kind == "question"' >/dev/null ||
    rp_fail "ask: reported $status"
cli run ask -- true >/dev/null 2>&1 && rp_fail "ask: replaced while it asks"
cli wait ask --timeout 1 >/dev/null 2>&1
[ $? -eq 75 ] || rp_fail "ask: wait --timeout"
cli wait ask >/dev/null 2>&1
[ $? -eq 5 ] || rp_fail "ask: exit status"
cli status ask | grep -q '^ask  *error' || rp_fail "ask: after it ended: $(cli status ask)"

# Usage errors.
cli run --timeout 5 l -- true >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--timeout without -w"
cli wait >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--wait without a label"
cli run --after 5 l -- true >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--after is gone"
exit 0
