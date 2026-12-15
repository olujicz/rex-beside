#!/bin/sh
# Runs the tests on a Rex server of their own, which it starts with an empty
# config and state and stops again, so they need no running Rex (CI) and
# don't touch yours. Needs rex and jq.
#
# Usage: tests/scratch.sh [TEST...]   TEST: a tests/test_*.sh; all by default
cd "$(dirname "$0")/.." || exit 1
# Short, since a Unix socket's path may be at most about 100 bytes long.
dir=$(mktemp -d /tmp/beside-rex.XXXXXX) || exit 1
server=''
trap '[ -z "$server" ] || { kill "$server"; wait "$server"; } 2>/dev/null; rm -rf "$dir"' EXIT
trap 'exit 1' HUP INT TERM
unset REX_BLOCK REX_SESSION REX_WINDOW REX_CLIENT
: >"$dir/init.lua"
REX_SERVER=unix://$dir/s REX_CONFIG=$dir/init.lua
export REX_SERVER REX_CONFIG
rex server run --listen "$REX_SERVER" --state-dir "$dir/state" --config "$REX_CONFIG" --restore=false \
    >"$dir/log" 2>&1 &
server=$!
i=0
until rex --autostart=false api call session.list '{}' >/dev/null 2>&1; do
    i=$((i + 1))
    if [ $i -gt 100 ] || ! kill -0 "$server" 2>/dev/null; then
        echo "scratch.sh: the Rex server didn't start:" >&2
        cat "$dir/log" >&2
        exit 1
    fi
    sleep 0.1
done
if [ $# -eq 0 ]; then
    sh tests/run.sh
    exit
fi
status=0
for t; do
    if sh "$t"; then echo "$(basename "$t"): ok"; else
        echo "$(basename "$t"): FAIL"
        status=1
    fi
done
exit $status
