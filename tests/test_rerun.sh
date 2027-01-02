#!/bin/sh
# tests/ci/rerun.sh restarts a run only when every job that did not pass
# never started, and only the newest run of its branch. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP/bin"

# A gh that answers from $RP_TMP and records what it was asked to rerun.
cat >"$RP_TMP/bin/gh" <<'GH'
#!/bin/sh
if [ "$1 $2" = "run rerun" ]; then
    echo "$3 $4" >>"$RP_TMP/reruns"
    exit 0
fi
filter=
while [ $# -gt 0 ]; do
    case $1 in
        */jobs\?*) file=$RP_TMP/jobs.json ;;
        */runs) file=$RP_TMP/runs.json ;;
        --jq)
            shift
            filter=$1
            ;;
    esac
    shift
done
jq -r "$filter" "$file"
GH
chmod +x "$RP_TMP/bin/gh"

# check WANT NEWEST JOB...: a JOB is CONCLUSION:STEPS; WANT is rerun or leave.
check() {
    want=$1 newest=$2
    shift 2
    printf '%s\n' "$@" | jq -R 'split(":") | {conclusion: .[0], steps: [range(.[1] | tonumber)]}' |
        jq -s '{jobs: .}' >"$RP_TMP/jobs.json"
    printf '{"workflow_runs": [{"id": %s}]}\n' "$newest" >"$RP_TMP/runs.json"
    rm -f "$RP_TMP/reruns"
    PATH="$RP_TMP/bin:$PATH" GH_REPO=o/r RUN_ID=1 WORKFLOW_ID=2 BRANCH=main EVENT=push \
        sh "$RP_REPO/tests/ci/rerun.sh" >/dev/null || rp_fail "rerun.sh failed for $*"
    got=leave
    [ -e "$RP_TMP/reruns" ] && got=rerun
    [ "$got" = "$want" ] || rp_fail "$* (newest run $newest): got $got, want $want"
    [ "$got" = leave ] || [ "$(cat "$RP_TMP/reruns")" = "1 --failed" ] || rp_fail "reran the wrong jobs"
}

check rerun 1 success:6 cancelled:0
check rerun 1 cancelled:0 cancelled:0 skipped:0
check leave 1 success:6 failure:7
check leave 1 failure:6 cancelled:0
check leave 1 cancelled:6 cancelled:0
check leave 1 timed_out:6
check leave 1 success:6
check leave 3 success:6 cancelled:0

exit 0
