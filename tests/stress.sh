#!/bin/sh
# Runs COUNT full test suites (tests/run.sh) at once, ROUNDS times, to find
# races that only show on a busy machine, as when several agents test at
# once. Needs what tests/run.sh needs. Prints each failing test and exits 1
# when any failed.
#
# Usage: sh tests/stress.sh [COUNT [ROUNDS]]   (default 2 suites, 2 rounds)
cd "$(dirname "$0")/.." || exit 1
count=${1:-2} rounds=${2:-2}
logs=tests/tmp/stress.$$
mkdir -p "$logs"
trap 'rm -rf "$logs"' EXIT
status=0
round=1
while [ "$round" -le "$rounds" ]; do
    i=1
    while [ "$i" -le "$count" ]; do
        sh tests/run.sh >"$logs/$round.$i" 2>&1 &
        i=$((i + 1))
    done
    wait
    for log in "$logs/$round".*; do
        failed=$(grep 'FAIL' "$log")
        [ -z "$failed" ] && continue
        status=1
        printf 'round %s, suite %s:\n%s\n' "$round" "${log##*.}" "$failed"
    done
    round=$((round + 1))
done
[ "$status" = 0 ] && echo "stress: ok ($count suites at once, $rounds rounds)"
exit $status
