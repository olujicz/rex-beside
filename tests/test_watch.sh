#!/bin/sh
# beside --watch: polls a status command in a pane until it converges, fails
# or times out.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

cli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }

# A status command that prints "step N", N counting up on each call.
cat >"$RP_TMP/counter.sh" <<'SH'
#!/bin/sh
n=$(cat "$1" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >"$1"
echo "step $n"
SH

# Converges: exit 0, the last output and the closing line, once.
out=$(cli w1 --watch --every 1 --until "grep -q 'step 2'" -w -- sh "$RP_TMP/counter.sh" "$RP_TMP/c1" 2>/dev/null) || rp_fail "converge: exit status"
printf '%s\n' "$out" | tail -n 1 | grep -Eq '^beside: converged after [0-9]+s \(2 rounds\)$' || rp_fail "converge: output is $out"
printf '%s\n' "$out" | grep -qx 'step 2' || rp_fail "converge: no last output in $out"
[ "$(printf '%s\n' "$out" | grep -c '^w1 · round')" = 1 ] || rp_fail "converge: earlier rounds were kept: $out"
# The output changed in the last round.
printf '%s\n' "$out" | grep -Eq '^w1 · round 2 · .* left · changed [01]s ago$' || rp_fail "converge: header is $out"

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
[ $(($(date +%s) - start)) -le 6 ] || rp_fail "timeout: took too long"

# Output that stays the same: the header counts from the first round.
cli w7 --watch --every 1 --timeout 4 --until false -w -- echo same >"$RP_TMP/w7.out" 2>/dev/null
grep -Eq '^w7 · round [0-9]+ · .* changed [2-9]s ago$' "$RP_TMP/w7.out" || rp_fail "unchanged: $(cat "$RP_TMP/w7.out")"

# Without -w: exit 0 and a block ID; the pane works and --wait collects it.
out=$(cli w6 --watch --every 1 --until "grep -q 'step 3'" -- sh "$RP_TMP/counter.sh" "$RP_TMP/c6" 2>/dev/null) || rp_fail "no -w: exit status"
printf '%s\n' "$out" | grep -qx 'block:[0-9a-f-]*' || rp_fail "no -w: stdout is not a block ID: $out"
rp_wait "cli --status w6 | grep -q '^w6  *working'" 10 || rp_fail "no -w: status is $(cli --status w6)"
# While it runs, the pane reports what it watches.
cli --status w6 | grep -q 'Watching sh ' || rp_fail "status detail: $(cli --status w6)"
out=$(cli --wait w6) || rp_fail "no -w: --wait exit status"
printf '%s\n' "$out" | tail -n 1 | grep -Eq '^beside: converged after' || rp_fail "no -w: --wait gave $out"

# --bar: the compact view, with the percentage from --progress, in a pane
# right below the caller.
out=$(cli wb --watch --bar --every 1 --progress "sed 's/step \(.*\)/\1 of 4/'" --until "grep -q 'step 2'" -w -- sh "$RP_TMP/counter.sh" "$RP_TMP/cb" 2>/dev/null) || rp_fail "bar: exit status"
printf '%s\n' "$out" | grep -q '^wb █* 100%$' || rp_fail "bar: no full bar in $out"
printf '%s\n' "$out" | grep -q '^beside: converged after' || rp_fail "bar: no closing line in $out"
cli close wb >/dev/null 2>&1

# Variables go in the command: a pane gets Rex's environment, not the caller's.
# shellcheck disable=SC2016 # the inner shell expands it
out=$(cli w5 --watch --every 1 -w -- env BESIDE_T_ENV=xyz sh -c 'echo "$BESIDE_T_ENV"' 2>/dev/null)
case $out in *xyz*) ;; *) rp_fail "environment: $out" ;; esac

# A status command that hangs is cut off at --timeout.
start=$(date +%s)
cli w8 --watch --every 1 --timeout 2 -w -- sleep 30 >"$RP_TMP/w8.out" 2>/dev/null
[ $? -eq 124 ] || rp_fail "hung round: exit status"
[ $(($(date +%s) - start)) -le 6 ] || rp_fail "hung round: took $(($(date +%s) - start))s"
grep -q 'round 1 did not finish' "$RP_TMP/w8.out" || rp_fail "hung round: $(cat "$RP_TMP/w8.out")"

# Ctrl+C in the pane stops it with 130.
id=$(cli w9 --watch --every 1 --until false -- echo x 2>/dev/null)
rp_wait "cli --status w9 | grep -q '^w9  *working'" 10 || rp_fail "Ctrl+C: never ran"
rex send-key -s "$RP_SESSION" -b "$id" ctrl+c >/dev/null 2>&1 || rp_fail "Ctrl+C: send-key failed"
cli --wait w9 --timeout 5 >"$RP_TMP/w9.out" 2>/dev/null
[ $? -eq 130 ] || rp_fail "Ctrl+C: exit status; $(cat "$RP_TMP/w9.out")"
grep -q 'beside: stopped after' "$RP_TMP/w9.out" || rp_fail "Ctrl+C: $(cat "$RP_TMP/w9.out")"


# Usage errors.
cli --watch --every 0 x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--every 0"
cli --watch --timeout 0 x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--watch --timeout 0"
cli --until true x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--until without --watch"
cli --every 1 x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--every without --watch"
cli --watch -k x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--watch with -k"
cli --watch x >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--watch without --"
cli --bar x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--bar without --watch"
cli --progress cat x -- true >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--progress without --watch"
exit 0
