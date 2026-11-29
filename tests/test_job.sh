#!/bin/sh
# The detached job runner (beside --_job): output files, exit status,
# watching until a check passes, failing, timing out and Ctrl+C. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
mkdir -p "$RP_TMP"
# shellcheck disable=SC2329 # runs from the trap
cleanup() {
    for f in "$RP_TMP"/*/pgid; do
        [ -f "$f" ] && kill -KILL "-$(cat "$f")" 2>/dev/null
    done
    rm -rf "$RP_TMP"
}
trap cleanup EXIT
cd "$RP_TMP" || rp_fail "cd"
job() { sh "$RP_REPO/bin/beside" --_job "$@"; }
done_in() { rp_wait "[ -f $1/status ]" "$2"; }
# own_group CMD...: CMD in its own process group, whose ID is then in $sub.
# detach() in bin/beside does the same, so the starter below really is a
# different group from the runner. Like detach(), it avoids & without job
# control, which would make CMD ignore SIGINT.
own_group() {
    rm -f starter.pid
    if command -v setsid >/dev/null 2>&1 && setsid -f true 2>/dev/null; then
        setsid -f sh -c 'echo $$ >starter.pid.tmp; mv starter.pid.tmp starter.pid; exec "$@"' sh "$@" </dev/null >/dev/null 2>&1
    else
        (
            set -m
            sh -c 'echo $$ >starter.pid.tmp; mv starter.pid.tmp starter.pid; exec "$@"' sh "$@" </dev/null >/dev/null 2>&1 &
        )
    fi
    rp_wait "[ -f starter.pid ]" || rp_fail "starter did not start"
    sub=$(cat starter.pid)
}
cat >starter.sh <<'SH'
# starter.sh ARGS...: starts a runner as start_job does, then idles so
# its own group can be killed.
# The same as detach() in bin/beside.
if command -v setsid >/dev/null 2>&1 && setsid -f true 2>/dev/null; then
    setsid -f sh "$RP_REPO/bin/beside" --_job "$@" </dev/null >/dev/null 2>&1
else
    set -m
    sh "$RP_REPO/bin/beside" --_job "$@" </dev/null >/dev/null 2>&1 &
    set +m
fi
sleep 8
SH
last() { tail -n 1 "$1/view"; }

# run: stdout and stderr byte-exact in separate files, status, pgid.
mkdir D1
job run D1 -- sh -c 'printf "a\nb"; printf e >&2; exit 3'
[ $? -eq 3 ] || rp_fail "run did not exit with the command's status"
printf 'a\nb' | cmp -s - D1/out || rp_fail "out is not byte-exact"
[ "$(cat D1/err)" = e ] || rp_fail "err is $(cat D1/err)"
[ "$(cat D1/status)" = 3 ] || rp_fail "status is $(cat D1/status)"
case $(cat D1/pgid) in '' | *[!0-9]*) rp_fail "pgid is '$(cat D1/pgid)'" ;; esac

# stdin is /dev/null.
mkdir D2
job run D2 -- cat &
done_in D2 2 || rp_fail "cat did not finish: stdin is not /dev/null"
[ ! -s D2/out ] || rp_fail "cat printed something"

# Arguments arrive unchanged.
mkdir D3
job run D3 -- sh "$RP_REPO/tests/argv_dump.sh" F 'a b' '"q"' "it's" || rp_fail "argv run"
[ "$(jq -c . F)" = '["a b","\"q\"","it'"'"'s"]' ] || rp_fail "argv got $(jq -c . F)"

# Detached: killing the starter's process group leaves the runner running.
mkdir D4
own_group sh starter.sh run D4 -- sh -c 'sleep 2; echo late' 
rp_wait "[ -f D4/pgid ]" || rp_fail "detached runner did not start"
kill -KILL "-$sub" 2>/dev/null
done_in D4 6 || rp_fail "detached job did not finish after its starter was killed"
[ "$(cat D4/out)" = late ] && [ "$(cat D4/status)" = 0 ] || rp_fail "detached job output/status wrong"

# watch converges when UNTIL matches.
cat >count.sh <<'SH'
n=$(cat C 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >C
echo "step $n"
SH
mkdir W1
job watch W1 w1 1 30 "grep -q 'step 3'" '' -- sh count.sh || rp_fail "watch did not converge: exit $?"
[ "$(cat W1/status)" = 0 ] || rp_fail "converged status is $(cat W1/status)"
last W1 | grep -Eq '^beside: converged after [0-9]+s \(3 rounds\)$' || rp_fail "closing line: $(last W1)"
sed -n 1p W1/view | grep -q '^w1 · round 3 · ' || rp_fail "header: $(sed -n 1p W1/view)"

# Without UNTIL the status command's own success ends it.
mkdir W2
( sleep 2; : >W2/flag ) &
job watch W2 w2 1 30 '' '' -- test -f W2/flag || rp_fail "no-UNTIL exit $?"
[ "$(cat W2/status)" = 0 ] || rp_fail "no-UNTIL status is $(cat W2/status)"

# FAIL matching stops it with 1.
mkdir W3
job watch W3 w3 1 30 'false' "grep -q Degraded" -- echo Degraded
[ $? -eq 1 ] || rp_fail "FAIL exit code"
[ "$(cat W3/status)" = 1 ] || rp_fail "FAIL status is $(cat W3/status)"
last W3 | grep -Eq '^beside: failed after .*: the --fail check matched$' || rp_fail "fail line: $(last W3)"

# Timeout gives 124.
mkdir W4
job watch W4 w4 1 2 'false' '' -- echo nope
[ $? -eq 124 ] || rp_fail "timeout exit code"
[ "$(cat W4/status)" = 124 ] || rp_fail "timeout status is $(cat W4/status)"
last W4 | grep -q '^beside: timed out after' || rp_fail "timeout line: $(last W4)"

# A flaky status command is shown and the job keeps going.
mkdir W5
job watch W5 w5 1 2 'false' '' -- sh -c 'exit 7'
[ $? -eq 124 ] || rp_fail "flaky exit code"
grep -q '^(status command exited 7)$' W5/view || rp_fail "exit line missing: $(cat W5/view)"
[ "$(cat W5/status)" = 124 ] || rp_fail "flaky status is $(cat W5/status)"

# Ctrl+C in the pane (SIGINT to the group) stops a watch with 130.
mkdir W6
own_group sh starter.sh watch W6 w6 1 60 'false' '' -- echo hi
rp_wait "[ -f W6/view ]" || rp_fail "watch did not start"
kill -INT "-$(cat W6/pgid)"
done_in W6 5 || rp_fail "watch did not stop on SIGINT"
[ "$(cat W6/status)" = 130 ] || rp_fail "SIGINT status is $(cat W6/status)"
last W6 | grep -q '^beside: stopped after' || rp_fail "stop line: $(last W6)"

# Ctrl+C with a long EVERY stops promptly, and the runner exits with 130 too.
mkdir W7
own_group sh starter.sh watch W7 w7 30 600 'false' '' -- echo hi
rp_wait "[ -f W7/view ]" || rp_fail "long-every watch did not start"
kill -INT "-$(cat W7/pgid)"
done_in W7 3 || rp_fail "watch with EVERY=30 did not stop within 3s of SIGINT"
[ "$(cat W7/status)" = 130 ] || rp_fail "long-every SIGINT status is $(cat W7/status)"

# A status command that hangs is cut off at --timeout: 124 in time, with its
# partial output and a closing line. Once as a runner that leads its own
# group (the CLI's case), once as one that doesn't (dash without a tty).
mkdir W8
start=$(date +%s)
job watch W8 w8 1 2 '' '' -- sh -c 'echo partial; sleep 30'
[ $? -eq 124 ] || rp_fail "hung round: exit code"
[ $(($(date +%s) - start)) -le 4 ] || rp_fail "hung round: took $(($(date +%s) - start))s"
grep -q '^partial$' W8/view || rp_fail "hung round: view is $(cat W8/view)"
last W8 | grep -q '^beside: timed out after .* (round 1 did not finish)$' || rp_fail "hung round: $(last W8)"
mkdir W9
own_group sh starter.sh watch W9 w9 1 2 '' '' -- sleep 30
done_in W9 4 || rp_fail "hung round in its own group: not cut off in time"
[ "$(cat W9/status)" = 124 ] || rp_fail "hung round in its own group: status $(cat W9/status)"
mkdir W10
job watch W10 w10 1 2 'sleep 30' '' -- echo hi
[ $? -eq 124 ] || rp_fail "hung --until check: exit code"
last W10 | grep -q '^beside: timed out after' || rp_fail "hung --until check: $(last W10)"

# The runner writes when it started.
[ "$(cat D1/started)" -le "$(date +%s)" ] || rp_fail "started is '$(cat D1/started)'"

# follow.sh: shows a job in the pane and exits with its status.
FOLLOW=$RP_REPO/lua/rex-beside/follow.sh
# detached DIR KIND ARGS...: starts a runner in its own group, as the CLI does.
detached() {
    d=$1
    shift
    echo "$1" >"$d/type" # written by start_job in the CLI
    echo "$1" >"$d/kind"
    own_group sh "$RP_REPO/bin/beside" --_job "$@"
    rp_wait "[ -f $d/pgid ]" || rp_fail "runner for $d did not start"
}

mkdir F1
detached F1 run F1 -- sh -c "printf 'one\n'; sleep 1; printf 'two'"
sh "$FOLLOW" F1 >F1.txt || rp_fail "follow exit code for a good job"
[ "$(cat F1.txt)" = "$(printf 'one\ntwo')" ] || rp_fail "follow printed: $(cat F1.txt)"

mkdir F2
detached F2 run F2 -- sh -c 'echo oops >&2; exit 5'
sh "$FOLLOW" F2 >F2.txt
[ $? -eq 5 ] || rp_fail "follow did not exit with the job's status"
tail -n 1 F2.txt | grep -q '^beside: exit 5 after ' || rp_fail "follow's last line: $(tail -n 1 F2.txt)"
grep -q oops F2.txt || rp_fail "follow lost stderr"

mkdir F3
rm -f C
detached F3 watch F3 f3 1 30 "grep -q 'step 2'" '' -- sh count.sh
sh "$FOLLOW" F3 >F3.txt || rp_fail "follow exit code for a converged watch"
grep -q '^beside: converged after ' F3.txt || rp_fail "follow lost the closing line: $(cat -v F3.txt)"

# Ctrl+C in the pane: follow forwards it to the job's group and exits with its status.
mkdir F4
detached F4 run F4 -- sleep 30
# shellcheck disable=SC2016 # $1 and $? expand in the started shell
own_group sh -c 'trap : INT; sh "$1" F4 >F4.txt; echo $? >F4.rc' x "$FOLLOW"
fsub=$sub
sleep 1
kill -INT "-$fsub"
done_in F4 5 || rp_fail "Ctrl+C did not reach the job"
[ "$(cat F4/status)" = 130 ] || rp_fail "job status after Ctrl+C is $(cat F4/status)"
rp_wait "[ -f F4.rc ]" 5 || rp_fail "follow did not exit after Ctrl+C"
[ "$(cat F4.rc)" = 130 ] || rp_fail "follow exit after Ctrl+C is $(cat F4.rc)"

# follow killed with -9: the job still finishes.
mkdir F5
detached F5 run F5 -- sh -c 'sleep 2; echo fin'
own_group sh "$FOLLOW" F5
kill -KILL "-$sub" 2>/dev/null
done_in F5 6 || rp_fail "job did not finish after follow was killed"
[ "$(cat F5/status)" = 0 ] || rp_fail "job status after follow was killed is $(cat F5/status)"
# A watch the CLI collected before follow.sh started (kind gone): the pane
# still shows its view and closing line.
mkdir F6
echo watch >F6/type
job watch F6 f6 1 30 '' '' -- echo ready
sh "$FOLLOW" F6 >F6.txt || rp_fail "follow exit code for a collected watch"
grep -q '^ready$' F6.txt || rp_fail "collected watch: no output: $(cat -v F6.txt)"
grep -q '^beside: converged after ' F6.txt || rp_fail "collected watch: no closing line: $(cat -v F6.txt)"

# The time in "exit N after T" counts from the job's start, not the pane's.
mkdir F7
echo run >F7/type
echo $(($(date +%s) - 100)) >F7/started
echo 5 >F7/status
sh "$FOLLOW" F7 >F7.txt
tail -n 1 F7.txt | grep -q '^beside: exit 5 after 1m4[01]s$' || rp_fail "exit time: $(tail -n 1 F7.txt)"
exit 0
