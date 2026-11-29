#!/bin/sh
# beside --watch: polls a status command in a pane until it converges, fails
# or times out. Uses a test-private TMPDIR for job folders.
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

# A status command that prints "step N", N counting up on each call.
cat >"$RP_TMP/counter.sh" <<'SH'
#!/bin/sh
n=$(cat "$1" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >"$1"
echo "step $n"
SH

# Converges: exit 0 and the closing line is last.
out=$(cli w1 --watch --every 1 --until "grep -q 'step 2'" -w -- sh "$RP_TMP/counter.sh" "$RP_TMP/c1" 2>/dev/null) || rp_fail "converge: exit status"
printf '%s\n' "$out" | tail -n 1 | grep -Eq '^beside: converged after [0-9]+s \(2 rounds\)$' || rp_fail "converge: output is $out"
rp_wait "[ -z \"\$(jobs_left)\" ]" 10 || rp_fail "converge: left a job folder: $(jobs_left)"

# The check gets quotes and spaces unchanged.
cli w2 --watch --every 1 --until "grep -q 'a b'" -w -- echo 'a b' >/dev/null 2>&1 || rp_fail "quoted check: exit status"

# --fail ends with 1.
cli w3 --watch --every 1 --fail "grep -q Degraded" -w -- echo Degraded >"$RP_TMP/w3.out" 2>/dev/null
[ $? -eq 1 ] || rp_fail "--fail: exit status"
grep -q 'failed after' "$RP_TMP/w3.out" || rp_fail "--fail: output is $(cat "$RP_TMP/w3.out")"

# --timeout ends with 124 in time.
start=$(date +%s)
cli w4 --watch --every 1 --timeout 2 --until false -w -- echo x >/dev/null 2>&1
[ $? -eq 124 ] || rp_fail "timeout: exit status"
[ $(($(date +%s) - start)) -le 5 ] || rp_fail "timeout: took too long"

# Without -w: exit 0 and a block ID; the pane works, --wait collects it.
out=$(cli w6 --watch --every 1 --until "grep -q 'step 3'" -- sh "$RP_TMP/counter.sh" "$RP_TMP/c6" 2>/dev/null) || rp_fail "no -w: exit status"
printf '%s\n' "$out" | grep -qx 'block:[0-9a-f-]*' || rp_fail "no -w: stdout is not a block ID: $out"
rp_wait "cli --status w6 | grep -q '^w6  *working'" 10 || rp_fail "no -w: status is $(cli --status w6)"
out=$(cli --wait w6) || rp_fail "no -w: --wait exit status"
printf '%s\n' "$out" | tail -n 1 | grep -Eq '^beside: converged after' || rp_fail "no -w: --wait gave $out"

# The watcher sees the caller's environment.
# shellcheck disable=SC2016 # the inner shell expands it
out=$(BESIDE_T_ENV=xyz cli w5 --watch --every 1 -w -- sh -c 'echo "$BESIDE_T_ENV"' 2>/dev/null)
case $out in *xyz*) ;; *) rp_fail "environment: $out" ;; esac

# Converging on the first round with -w: the CLI has the result before the
# pane has started, and the pane still shows the output and closing line.
out=$(cli w7 --watch --every 1 -w -- echo READY 2>/dev/null) || rp_fail "first round: exit status"
id=$(rp_blocks | jq -r --arg w "$RP_WINDOW" '.blocks[] | select(.window_id == $w and .label == "w7") | .block_id')
[ -n "$id" ] || rp_fail "first round: no pane"
rp_wait "rex capture -s '$RP_SESSION' -b '$id' --trim --unwrap | grep -q '^beside: converged after'" 10 ||
    rp_fail "first round: the pane shows $(rex capture -s "$RP_SESSION" -b "$id" --trim --unwrap)"
rex capture -s "$RP_SESSION" -b "$id" --trim --unwrap | grep -qx READY || rp_fail "first round: no output in the pane"

# A status command that hangs is cut off at --timeout.
start=$(date +%s)
cli w8 --watch --every 1 --timeout 2 -w -- sleep 30 >"$RP_TMP/w8.out" 2>/dev/null
[ $? -eq 124 ] || rp_fail "hung round: exit status"
[ $(($(date +%s) - start)) -le 5 ] || rp_fail "hung round: took $(($(date +%s) - start))s"
grep -q 'round 1 did not finish' "$RP_TMP/w8.out" || rp_fail "hung round: $(cat "$RP_TMP/w8.out")"

# Leading zeros are decimal.
cli w9 --watch --every 01 --timeout 09 -w -- true >/dev/null 2>&1 || rp_fail "--timeout 09"

# When the pane can't be opened the watch still runs: beside says so, waits
# for it and exits with its result instead of 1.
out=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_REPO/tests/stub_noshow.lua "$RP_REPO/bin/beside" \
    w10 --watch --every 1 --until "grep -q 'step 2'" -- sh "$RP_TMP/counter.sh" "$RP_TMP/c10" 2>"$RP_TMP/w10.err") ||
    rp_fail "no pane: exit status; $(cat "$RP_TMP/w10.err")"
printf '%s\n' "$out" | tail -n 1 | grep -q '^beside: converged after' || rp_fail "no pane: output is $out"
grep -q 'no room for a pane' "$RP_TMP/w10.err" || rp_fail "no pane: the reason is missing: $(cat "$RP_TMP/w10.err")"
grep -q 'w10 is running without a pane' "$RP_TMP/w10.err" || rp_fail "no pane: stderr is $(cat "$RP_TMP/w10.err")"
[ "$(cat "$RP_TMP/c10")" = 2 ] || rp_fail "no pane: ran $(cat "$RP_TMP/c10") rounds"

# Usage errors.
cli --watch --every 0 x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--every 0"
cli --watch --timeout 0 x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--watch --timeout 0"
cli --until true x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--until without --watch"
cli --every 1 x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--every without --watch"
cli --watch --after 5 x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--watch with --after"
cli --watch -k x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--watch with -k"
cli --watch x >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--watch without --"

rp_wait "[ -z \"\$(jobs_left)\" ]" 10 || rp_fail "left job folders: $(jobs_left)"
exit 0
