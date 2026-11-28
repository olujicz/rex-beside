#!/bin/sh
# demo/run.sh runs start to finish in a throwaway session and cleans up.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start
command -v python3 >/dev/null 2>&1 || { echo "test_demo.sh: skipped, needs python3"; exit 0; }

# A viewer that just stays open stands in for the user's.
# A stand-in editor too: it just stays open.
printf 'exec sleep 60\n' >"$RP_TMP/editor"
out=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS TMPDIR=$RP_TMP REX_BESIDE_EDITOR="sh $RP_TMP/editor" \
    REX_BESIDE_MARKDOWN_VIEWER='["sh","-c","sleep 60","viewer"]' "$RP_REPO/demo/run.sh" --fast 2>&1) ||
    rp_fail "demo failed: $out"
for want in "1. A plan beside you" "ERROR add() returned the wrong total" "tests failed" \
    "exit status: 1" "all tests passed" "exit status: 0" "as mixed" "Opened add.sh at line 4 (edit:add.sh)" "Exit 1 after" "Done. Closing the demo's panes."; do
    printf '%s' "$out" | grep -qF "$want" || rp_fail "demo output lacks '$want': $out"
done

# Its panes are closed and its project copy is gone; the caller stays.
for label in markdown devserver logs tests edit:add.sh; do
    [ "$(rp_count_label "$label")" = 0 ] || rp_fail "demo left a $label pane"
done
[ -z "$(find "$RP_TMP" -maxdepth 1 -name 'rex-beside-demo.*')" ] || rp_fail "demo left its project copy"
rp_blocks | jq -e --arg b "$RP_BLOCK" '[.blocks[] | select(.block_id == $b)] | length == 1' >/dev/null ||
    rp_fail "demo closed the caller"
exit 0
