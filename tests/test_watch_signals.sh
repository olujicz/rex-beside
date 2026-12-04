#!/bin/sh
# watch.sh keeps its temp files in a private folder and leaves none behind
# when it is stopped, also when its pane is closed (SIGHUP). Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT

for sig in HUP INT TERM; do
    dir=$RP_TMP/$sig
    mkdir -p "$dir"
    TMPDIR=$dir sh "$RP_REPO/lua/rex-beside/watch.sh" w 1 30 '' '' '' '' -- sh -c 'sleep 5; exit 1' >/dev/null 2>&1 &
    pid=$!
    rp_wait "[ -n \"\$(ls '$dir')\" ]" 5 || rp_fail "$sig: watch.sh made no temp file"
    # Its files are in a folder only this user can enter, never loose in TMPDIR.
    [ -n "$(find "$dir" -mindepth 1 -maxdepth 1 -type d -perm 700)" ] &&
        [ -z "$(find "$dir" -mindepth 1 -maxdepth 1 -type f)" ] ||
        rp_fail "$sig: temp files not in a private folder: $(ls -l "$dir")"
    kill -"$sig" "$pid"
    wait "$pid" 2>/dev/null
    left=$(ls "$dir")
    [ -z "$left" ] || rp_fail "$sig: left $left behind"
done

# At the deadline no process of the round survives, also one its TERM trap
# started after the first TERM.
kid=$RP_TMP/kid
# shellcheck disable=SC2016 # expanded by the status command's sh
# A 3-second deadline: the status command must have set its trap by then,
# which can take over a second on a busy machine.
TMPDIR=$RP_TMP sh "$RP_REPO/lua/rex-beside/watch.sh" w 1 3 '' '' '' '' -- \
    sh -c 'trap "sleep 37 & echo \$! >$1; wait" TERM; while :; do sleep 0.1; done' sh "$kid" >/dev/null 2>&1
[ -s "$kid" ] || rp_fail "the TERM trap never ran"
if kill -0 "$(cat "$kid")" 2>/dev/null; then
    kill "$(cat "$kid")"
    rp_fail "a process the TERM trap started survived"
fi
exit 0
