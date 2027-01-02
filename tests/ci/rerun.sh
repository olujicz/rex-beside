#!/bin/sh
# Starts a failed run's jobs again if none of them really failed: each one
# that did not pass was cancelled before its first step, which is what
# happens when it gets no runner. Only the newest run of its branch is
# restarted. .github/workflows/rerun.yml runs this. Needs gh.
#
# Reads GH_REPO (owner/name), RUN_ID, WORKFLOW_ID, BRANCH and EVENT.
set -eu
: "${GH_REPO:?}" "${RUN_ID:?}" "${WORKFLOW_ID:?}" "${BRANCH:?}" "${EVENT:?}"

# One line for each job that did not pass: unstarted or failed.
jobs=$(gh api --paginate "repos/$GH_REPO/actions/runs/$RUN_ID/jobs?per_page=100" --jq '
    .jobs[] | select(.conclusion != "success" and .conclusion != "skipped")
    | if .conclusion == "cancelled" and (.steps | length) == 0 then "unstarted" else "failed" end')
if [ -z "$jobs" ] || printf '%s\n' "$jobs" | grep -qx failed; then
    echo "Not only jobs without a runner; left alone"
    exit 0
fi

newest=$(gh api -X GET "repos/$GH_REPO/actions/workflows/$WORKFLOW_ID/runs" \
    -f branch="$BRANCH" -f event="$EVENT" -F per_page=1 --jq '.workflow_runs[0].id')
if [ "$newest" != "$RUN_ID" ]; then
    echo "Run $newest is newer on $BRANCH; left alone"
    exit 0
fi

echo "Only jobs without a runner; rerunning them"
gh run rerun "$RUN_ID" --failed
