#!/bin/sh
# Runs a status command again and again in a pane and shows its latest
# output, until it succeeds, the --until check passes, the --fail check
# matches or the time runs out. Runs under run.sh, which reports the state.
#
# Usage: watch.sh LABEL EVERY TIMEOUT UNTIL FAIL -- CMD [ARGS...]
#   EVERY and TIMEOUT are seconds; UNTIL and FAIL are sh commands that read
#   one round's output on stdin, or empty.
# Exits 0 (done), 1 (FAIL matched), 124 (timed out) or 130 (Ctrl+C).
label=$1 every=$2 timeout=$3 until_cmd=$4 fail_cmd=$5
shift 6

now() { date +%s; }
start=$(now)
deadline=$((start + timeout))
round=0 rc=0 pid=''
out=$(mktemp "${TMPDIR:-/tmp}/beside-watch.XXXXXX") || exit 1

# fmt_secs N: 45s, 2m13s or 1h02m.
fmt_secs() {
    if [ "$1" -lt 60 ]; then printf '%ds\n' "$1"
    elif [ "$1" -lt 3600 ]; then printf '%dm%02ds\n' $(($1 / 60)) $(($1 % 60))
    else printf '%dh%02dm\n' $(($1 / 3600)) $(($1 % 3600 / 60))
    fi
}

# stop PID: ends a command run in the background and the processes it
# started. They ignore Ctrl+C (sh runs background commands that way).
stop() {
    kids=$(pgrep -P "$1" 2>/dev/null)
    kill "$1" 2>/dev/null
    # shellcheck disable=SC2086 # a list of PIDs
    [ -z "$kids" ] || kill $kids 2>/dev/null
}

# run_until_deadline IN CMD...: runs CMD with stdin IN and its output in
# $out, and returns its status; 124 when the deadline cut it off.
run_until_deadline() {
    in=$1
    shift
    "$@" <"$in" >"$out.next" 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$(now)" -ge "$deadline" ]; then
            stop "$pid"
            wait "$pid" 2>/dev/null
            pid=''
            return 124
        fi
        sleep 0.2
    done
    wait "$pid"
    r=$?
    pid=''
    return $r
}

# show [CLOSING]: redraws the pane: a header, the last round's output, the
# status command's exit status when it failed, and the closing line.
show() {
    elapsed=$(($(now) - start))
    left=$((timeout - elapsed))
    [ "$left" -ge 0 ] || left=0
    printf '\033[H\033[2J\033[3J'
    printf '%s · round %s · %s elapsed · %s left\n' "$label" "$round" \
        "$(fmt_secs "$elapsed")" "$(fmt_secs "$left")"
    cat "$out"
    [ "$rc" -eq 0 ] || printf '(status command exited %s)\n' "$rc"
    [ -z "${1:-}" ] || printf 'beside: %s\n' "$1"
}

# finish STATUS CLOSING: the last view; never returns.
finish() {
    show "$2"
    rm -f "$out" "$out.next"
    exit "$1"
}

# shellcheck disable=SC2329 # runs from the trap
stopped() {
    [ -z "$pid" ] || stop "$pid"
    finish 130 "stopped after $(fmt_secs $(($(now) - start)))"
}
trap stopped INT TERM

while :; do
    [ "$(now)" -lt "$deadline" ] || finish 124 "timed out after $(fmt_secs $(($(now) - start)))"
    round=$((round + 1))
    run_until_deadline /dev/null "$@"
    rc=$?
    mv "$out.next" "$out"
    if [ "$rc" -eq 124 ] && [ "$(now)" -ge "$deadline" ]; then
        rc=0
        finish 124 "timed out after $(fmt_secs $(($(now) - start))) (round $round did not finish)"
    fi
    if [ -n "$fail_cmd" ] && run_until_deadline "$out" sh -c "$fail_cmd"; then
        finish 1 "failed after $(fmt_secs $(($(now) - start))): the --fail check matched"
    fi
    if [ -n "$until_cmd" ]; then
        run_until_deadline "$out" sh -c "$until_cmd" && ok=1 || ok=''
    else
        [ "$rc" -eq 0 ] && ok=1 || ok=''
    fi
    [ -z "$ok" ] || finish 0 "converged after $(fmt_secs $(($(now) - start))) ($round rounds)"
    show
    nap=$every
    left=$((deadline - $(now)))
    [ "$nap" -le "$left" ] || nap=$left
    [ "$nap" -le 0 ] || sleep "$nap"
done
