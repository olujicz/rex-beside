#!/bin/sh
# demo/run.sh runs start to finish in a throwaway session and cleans up.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start
command -v python3 >/dev/null 2>&1 || {
    echo "test_demo.sh: skipped, needs python3"; exit 0
}

# A viewer and an editor that just stay open stand in for the user's.
printf 'exec sleep 60\n' >"$RP_TMP/editor"
# A review tool that stays open until closed stands in for tuicr.
harness=$(rp_harness_with demo "{ markdown_viewer = { 'sh', '-c', 'sleep 60', 'viewer' },
    file_viewer = { 'sh', '-c', 'sleep 60', 'viewer' },
    review_tool = { name = 'fake', open = { 'sh', '-c', 'sleep 60', 'review', '{scope}' },
        comments = { 'true' }, scopes = { commits = { '{revset}' } } } }")
out=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$harness TMPDIR=$RP_TMP VISUAL="sh $RP_TMP/editor" \
    "$RP_REPO/demo/run.sh" --fast 2>&1) ||
    rp_fail "demo failed: $out"
for want in "1. A plan beside you" "Other agents" "beside handoff --brief NEXT.md codex" "A shared shell" "nothing runs until you press Enter" "ERROR add() returned the wrong total" "tests failed" \
    "exit status: 1" "all tests passed" "exit status: 0" "Opened add.sh at line 4 (editor)" "Opened public/index.html (viewer)" "Opened sketch.excalidraw (viewer)" "Exit 1 after" \
    "the hidden pane closed after the success" "Still ticking, out of sight again." "exit status: 75" "deployed v2" "converged after" "Opened a review of the fix (review)" "ctrl+cmd+b>r" "Done. Closing the demo's panes."; do
    printf '%s' "$out" | grep -qF "$want" || rp_fail "demo output lacks '$want': $out"
done

# Its panes are closed and its project copy is gone; the caller stays.
for label in markdown viewer devserver logs tests check ticker deploy live editor review cowork; do
    [ "$(rp_count_label "$label")" = 0 ] || rp_fail "demo left a $label pane"
done
[ -z "$(find "$RP_TMP" -maxdepth 1 -name 'rex-beside-demo.*')" ] || rp_fail "demo left its project copy"
rp_blocks | jq -e --arg b "$RP_BLOCK" '[.blocks[] | select(.block_id == $b)] | length == 1' >/dev/null ||
    rp_fail "demo closed the caller"
exit 0
