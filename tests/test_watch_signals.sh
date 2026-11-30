#!/bin/sh
# watch.sh leaves no temp files behind when it is stopped, also when its
# pane is closed (SIGHUP). Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT

for sig in HUP INT TERM; do
    dir=$RP_TMP/$sig
    mkdir -p "$dir"
    TMPDIR=$dir sh "$RP_REPO/lua/rex-beside/watch.sh" w 1 30 '' '' -- sh -c 'sleep 5; exit 1' >/dev/null 2>&1 &
    pid=$!
    rp_wait "[ -n \"\$(ls '$dir')\" ]" 5 || rp_fail "$sig: watch.sh made no temp file"
    kill -"$sig" "$pid"
    wait "$pid" 2>/dev/null
    left=$(ls "$dir")
    [ -z "$left" ] || rp_fail "$sig: left $left behind"
done
exit 0
