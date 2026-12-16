#!/bin/sh
# After a restart of the Rex server, a pane whose command it ended is
# restarted, not running: wait says so, and it can be closed and replaced.
# Runs a server of its own, since it restarts it.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
# Short, since a Unix socket's path may be at most about 100 bytes long.
dir=$(mktemp -d /tmp/beside-restart.XXXXXX) || exit 1
server=''
stop_server() {
    [ -n "$server" ] || return 0
    kill "$server" 2>/dev/null
    (sleep 10 && kill -KILL "$server") >/dev/null 2>&1 &
    killer=$!
    wait "$server" 2>/dev/null
    kill "$killer" 2>/dev/null
    server=''
}
trap 'stop_server; rm -rf "$dir"' EXIT
trap 'exit 1' HUP INT TERM
fail() {
    echo "test_restart.sh: $*" >&2
    exit 1
}
unset REX_BLOCK REX_SESSION REX_WINDOW REX_CLIENT
REX_SERVER=unix://$dir/s REX_CONFIG=$dir/init.lua XDG_STATE_HOME=$dir/xdg
export REX_SERVER REX_CONFIG XDG_STATE_HOME
printf 'package.path = "%s/lua/?.lua;%s/lua/?/init.lua;" .. package.path\nrequire("rex-beside").setup{}\n' \
    "$repo" "$repo" >"$REX_CONFIG"
start_server() {
    rex server run --listen "$REX_SERVER" --state-dir "$dir/state" --config "$REX_CONFIG" >>"$dir/log" 2>&1 &
    server=$!
    i=0
    until rex --autostart=false api call session.list '{}' >/dev/null 2>&1; do
        i=$((i + 1))
        if [ $i -gt 100 ] || ! kill -0 "$server" 2>/dev/null; then
            fail "the Rex server didn't start: $(cat "$dir/log")"
        fi
        sleep 0.1
    done
}
cli() { "$repo/bin/beside" "$@"; }
# Waits up to 10 seconds for LABEL to have STATE.
until_state() {
    i=0
    until cli status "$1" 2>/dev/null | grep -q "^$1  *$2 "; do
        i=$((i + 1))
        [ $i -le 100 ] || fail "$1 isn't $2: $(cli status "$1" 2>&1)"
        sleep 0.1
    done
}

start_server
REX_BLOCK=$(rex new restart -c "$dir" --json | jq -r '.initial_windows[0].block_ids[0]') || fail "no session"
export REX_BLOCK
cli run dev -- sleep 600 >/dev/null || fail "run dev"
cli run bg -p hidden -- sleep 600 >/dev/null || fail "run bg"
until_state dev working
until_state bg working
stop_server
start_server
until_state dev restarted
until_state bg restarted

# Neither wait hangs: a shell runs in the pane, which rex wait would wait for.
for limit in '' '--timeout 5'; do
    # shellcheck disable=SC2086 # an option and its value, or nothing
    out=$(cli wait dev $limit 2>&1)
    [ $? -eq 3 ] || fail "wait dev $limit: $out"
    case $out in *"Rex server restarted"*) ;; *) fail "wait dev $limit says: $out" ;; esac
done

cli run dev -- sleep 600 >/dev/null || fail "run dev again"
until_state dev working
cli close --finished >/dev/null || fail "close --finished"
cli status bg >/dev/null 2>&1 && fail "close --finished left bg"
cli status dev | grep -q '^dev  *working ' || fail "close --finished closed dev"
exit 0
