#!/bin/sh
# The state file under concurrent calls: panes opened at the same time are
# all recorded, so rex-beside can close every one of them.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

cli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }

n=8
i=1
while [ $i -le $n ]; do
    cli run "p$i" -- sleep 60 >/dev/null 2>"$RP_TMP/err$i" &
    i=$((i + 1))
done
wait

opened=$(rp_blocks | jq --arg w "$RP_WINDOW" '[.blocks[] | select(.window_id == $w and (.label // "" | startswith("p")))] | length')
[ "$opened" = "$n" ] || rp_fail "opened $opened of $n panes: $(cat "$RP_TMP"/err*)"
listed=$(cli status | wc -l | tr -d ' ')
[ "$listed" = "$n" ] || rp_fail "--status lists $listed of $n panes"
cli close --force >/dev/null || rp_fail "--close --force failed"
count() { rp_blocks | jq --arg w "$RP_WINDOW" '[.blocks[] | select(.window_id == $w)] | length'; }
left=$(count)
[ "$left" = 1 ] || rp_fail "$((left - 1)) panes left after --close --force"

# When the state can't be saved, beside fails and closes the pane it
# opened instead of leaving one it would never touch again.
chmod 500 "$XDG_STATE_HOME/rex-beside"
err=$(cli run unsaved -- sleep 60 2>&1 >/dev/null) && rp_fail "opened a pane it couldn't record"
chmod 700 "$XDG_STATE_HOME/rex-beside"
printf '%s\n' "$err" | grep -q "can't save rex-beside's state" || rp_fail "unsaved error: $err"
[ "$(count)" = 1 ] || rp_fail "the unrecorded pane stayed open"
exit 0
