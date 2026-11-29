#!/bin/sh
# beside --after and --wait: fast commands return at once, slow ones are
# followed in a pane and collected with --wait, and the job outlives the
# caller. Uses a test-private TMPDIR for job folders.
set -u
. "$(dirname "$0")/lib.sh"
# shellcheck disable=SC2329 # runs from the trap
cleanup() {
    for f in "$RP_TMP"/rex-beside-*/job-*/pgid; do
        [ -f "$f" ] && kill -KILL "-$(cat "$f")" 2>/dev/null
    done
    rp_session_stop
}
trap cleanup EXIT
rp_session_start
TMPDIR=$RP_TMP
export TMPDIR

cli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }
jobs_left() { find "$RP_TMP" -type d -name 'job-*' 2>/dev/null; }

# Fast: byte-exact output, the status, no pane and no folder left.
cli --after 5 q -- sh -c 'printf "a\nb"; printf e >&2; exit 3' >"$RP_TMP/o" 2>"$RP_TMP/e"
[ $? -eq 3 ] || rp_fail "fast: exit status"
printf 'a\nb' | cmp -s - "$RP_TMP/o" || rp_fail "fast: stdout is not byte-exact"
[ "$(cat "$RP_TMP/e")" = e ] || rp_fail "fast: stderr is $(cat "$RP_TMP/e")"
[ "$(rp_count_label q)" = 0 ] || rp_fail "fast: a pane was opened"
[ -z "$(jobs_left)" ] || rp_fail "fast: left a job folder"

# Slow without -w: 75, the block ID, a pane, then --wait collects it once.
out=$(cli --after 1 s -- sh -c 'echo start; sleep 3; echo end; exit 4' 2>"$RP_TMP/e")
[ $? -eq 75 ] || rp_fail "slow: exit status is not 75"
printf '%s\n' "$out" | grep -qx 'block:[0-9a-f-]*' || rp_fail "slow: stdout is not a block ID: $out"
grep -q 'still running after 1s; following it in pane s' "$RP_TMP/e" || rp_fail "slow: stderr is $(cat "$RP_TMP/e")"
[ "$(rp_count_label s)" = 1 ] || rp_fail "slow: no pane"
out=$(cli --wait s)
[ $? -eq 4 ] || rp_fail "--wait: exit status"
[ "$out" = "$(printf 'start\nend')" ] || rp_fail "--wait: output is $out"
err=$(cli --wait s 2>&1) && rp_fail "second --wait succeeded"
case $err in *"no command labelled s"*) ;; *) rp_fail "second --wait: $err" ;; esac
rp_wait "[ -z \"\$(jobs_left)\" ]" 10 || rp_fail "--wait left a job folder: $(jobs_left)"

# --wait --timeout gives up with 75.
cli --after 0 t -- sleep 5 >/dev/null 2>&1
err=$(cli --wait t --timeout 1 2>&1)
[ $? -eq 75 ] || rp_fail "--timeout: exit status"
case $err in *"t is still running"*) ;; *) rp_fail "--timeout: $err" ;; esac
cli --wait t >/dev/null || rp_fail "--wait t after the timeout"

# -w keeps waiting, prints the output, and leaves the pane open.
out=$(cli --after 1 -w s2 -- sh -c 'sleep 2; echo ok' 2>/dev/null) || rp_fail "-w: exit status"
[ "$out" = ok ] || rp_fail "-w: output is $out"
[ "$(rp_count_label s2)" = 1 ] || rp_fail "-w: the pane did not stay open"
rp_wait "cli --status s2 | grep -q '^s2  *done'" 10 || rp_fail "-w: the pane never reported done: $(cli --status s2)"
rp_wait "[ -z \"\$(jobs_left)\" ]" 10 || rp_fail "-w: left a job folder: $(jobs_left)"
cli --after 1 -w s6 -- sh -c 'sleep 2; exit 3' >/dev/null 2>&1
[ $? -eq 3 ] || rp_fail "-w failing: exit status"
rp_wait "cli --status s6 | grep -q '^s6  *error'" 10 || rp_fail "-w failing: the pane never reported error: $(cli --status s6)"
rp_wait "[ -z \"\$(jobs_left)\" ]" 10 || rp_fail "-w failing: left a job folder: $(jobs_left)"

# The caller being killed while -w waits doesn't stop the job.
(
    set -m
    cli --after 0 -w s3 -- sh -c 'sleep 2; echo survived' >/dev/null 2>&1 &
    echo $! >"$RP_TMP/waiter.pid"
)
rp_wait "[ -s '$RP_TMP/waiter.pid' ]" || rp_fail "survival: no waiter"
sleep 0.5
kill -KILL "-$(cat "$RP_TMP/waiter.pid")" 2>/dev/null
out=$(cli --wait s3) || rp_fail "survival: exit status"
[ "$out" = survived ] || rp_fail "survival: got '$out'"

# Closing the pane mid-run leaves the job detached; --wait still works.
cli --after 0 s4 -- sh -c 'sleep 2; echo late' >/dev/null 2>&1
id=$(rp_blocks | jq -r --arg w "$RP_WINDOW" '.blocks[] | select(.window_id == $w and .label == "s4") | .block_id')
rex api call block.close "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$id\"}" >/dev/null || rp_fail "closing the pane"
rp_wait "[ \"\$(rp_count_label s4)\" = 0 ]" || rp_fail "s4 pane still there"
cli --status | grep -q '^s4  *detached' || rp_fail "status: $(cli --status)"
out=$(cli --wait s4)
[ "$out" = late ] || rp_fail "closed pane: --wait gave '$out'"
# No pane followed it to the end, so its folder is left for job_cleanup.
for d in "$RP_TMP"/rex-beside-*/job-*; do
    [ "$(cat "$d/label" 2>/dev/null)" = s4 ] && [ ! -f "$d/kind" ] && rm -rf "$d"
done

# A running job's label can't be reused or closed.
cli --after 0 s5 -- sleep 3 >/dev/null 2>&1
err=$(cli --after 0 s5 -- true 2>&1)
[ $? -eq 1 ] || rp_fail "label reuse: exit status"
case $err in *"still running"*) ;; *) rp_fail "label reuse: $err" ;; esac
cli --close s5 >/dev/null 2>&1 && rp_fail "--close stopped a running job"
cli --wait s5 >/dev/null || rp_fail "--wait s5"

# Two jobs in one tab stay apart.
cli --after 0 a -- sh -c 'sleep 1; echo AAA' >/dev/null 2>&1
cli --after 0 b -- sh -c 'sleep 1; echo BBB' >/dev/null 2>&1
[ "$(cli --wait b)" = BBB ] || rp_fail "concurrency: b"
[ "$(cli --wait a)" = AAA ] || rp_fail "concurrency: a"

# Output without a trailing newline comes back byte-exact from --wait.
cli --after 0 n -- sh -c 'sleep 1; printf "x\ny"' >/dev/null 2>&1
cli --wait n >"$RP_TMP/n.out" || rp_fail "--wait n"
printf 'x\ny' | cmp -s - "$RP_TMP/n.out" || rp_fail "--wait is not byte-exact"

# A runner killed outright: --wait says so and returns 1.
cli --after 0 k -- sleep 30 >/dev/null 2>&1
job_pgid() { # job_pgid LABEL: the pgid file's content of the job with that label
    for d in "$RP_TMP"/rex-beside-*/job-*; do
        [ "$(cat "$d/label" 2>/dev/null)" = "$1" ] && [ -s "$d/pgid" ] && cat "$d/pgid" && return 0
    done
    return 1
}
rp_wait "job_pgid k" || rp_fail "killed: no pgid file"
pg=$(job_pgid k)
[ -n "$pg" ] || rp_fail "killed: no pgid"
kill -KILL "-$pg"
cli --wait k >/dev/null 2>"$RP_TMP/k.err"
[ $? -eq 1 ] || rp_fail "killed: exit status"
grep -q 'the k command ended without reporting its status' "$RP_TMP/k.err" || rp_fail "killed: stderr is $(cat "$RP_TMP/k.err")"
rp_wait "[ -z \"\$(jobs_left)\" ]" 10 || rp_fail "killed: left a job folder: $(jobs_left)"

# Only the runner killed: the command goes on in its group, so the job is
# still running (its label taken), and is lost only once the group is gone.
cli --after 0 k2 -- sh -c 'sleep 4; echo never' >/dev/null 2>&1
rp_wait "job_pgid k2" || rp_fail "runner killed: no pgid file"
kill -0 "-$(job_pgid k2)" 2>/dev/null || rp_fail "runner killed: the runner leads no group"
kill -KILL "$(job_pgid k2)"
cli --wait k2 --timeout 2 >/dev/null 2>&1
[ $? -eq 75 ] || rp_fail "runner killed: taken for lost while the command runs"
cli --after 0 k2 -- true >/dev/null 2>&1 && rp_fail "runner killed: the label was free while the command runs"
cli --wait k2 >/dev/null 2>"$RP_TMP/k2.err"
[ $? -eq 1 ] || rp_fail "runner killed: final exit status"
grep -q 'the k2 command ended without reporting its status' "$RP_TMP/k2.err" || rp_fail "runner killed: $(cat "$RP_TMP/k2.err")"
rp_wait "[ -z \"\$(jobs_left)\" ]" 10 || rp_fail "runner killed: left a job folder: $(jobs_left)"

# A failed pane after the job started: beside says so and waits for the
# result, instead of exiting 1 while the command runs on.
out=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_REPO/tests/stub_noshow.lua "$RP_REPO/bin/beside" \
    --after 1 np -- sh -c 'sleep 2; echo shown; exit 3' 2>"$RP_TMP/np.err")
[ $? -eq 3 ] || rp_fail "no pane: exit status; $(cat "$RP_TMP/np.err")"
[ "$out" = shown ] || rp_fail "no pane: output is $out"
grep -q 'np is running without a pane' "$RP_TMP/np.err" || rp_fail "no pane: stderr is $(cat "$RP_TMP/np.err")"
rp_wait "[ -z \"\$(jobs_left)\" ]" 10 || rp_fail "no pane: left a job folder: $(jobs_left)"

# Leading zeros are decimal.
cli --after 08 z -- true || rp_fail "--after 08"

# Without job control (dash, no tty) the runner shares its starter's group:
# a running job must not be taken for a lost one.
if command -v dash >/dev/null 2>&1; then
    mkdir -p "$RP_TMP/nojc"
    ln -sf "$(command -v dash)" "$RP_TMP/nojc/sh"
    printf '#!/bin/sh\nexit 1\n' >"$RP_TMP/nojc/setsid"
    chmod +x "$RP_TMP/nojc/setsid"
    out=$(PATH="$RP_TMP/nojc:$PATH" REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS dash "$RP_REPO/bin/beside" \
        --after 5 -w nj -- sh -c 'sleep 2; echo real' 2>"$RP_TMP/nj.err") || rp_fail "no job control: exit status; $(cat "$RP_TMP/nj.err")"
    [ "$out" = real ] || rp_fail "no job control: got '$out' $(cat "$RP_TMP/nj.err")"
    [ ! -s "$RP_TMP/nj.err" ] || rp_fail "no job control: stderr $(cat "$RP_TMP/nj.err")"
fi

# Usage errors.
err=$(cli --after 5x l -- true 2>&1)
[ $? -eq 2 ] || rp_fail "bad duration: exit status"
case $err in *"bad duration"*) ;; *) rp_fail "bad duration: $err" ;; esac
cli --after 5 l true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--after without --"
cli --after 5 -k l -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--after with -k"
cli --timeout 5 l >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--timeout without --wait"
cli --wait >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--wait without a label"

rp_wait "[ -z \"\$(jobs_left)\" ]" 10 || rp_fail "left job folders: $(jobs_left)"
exit 0
