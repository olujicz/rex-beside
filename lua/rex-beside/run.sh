#!/bin/sh
# Runs a side pane's command and reports its state to Rex with the Program
# Status Protocol (OSC 7501): working while it runs, then done, error (with
# the exit status) or idle (stopped by the user).
#
# Usage: run.sh LABEL MESSAGE COMMAND [ARGS...]
#   MESSAGE is what Rex shows while it runs; empty for "Running COMMAND".
#   It is always given, so a COMMAND can start with any word.
#
# In a hidden pane (a minimized float, which Rex keeps after the command
# exits), the module also sets BESIDE_HIDDEN=1, BESIDE_KEEP (1 to keep the
# pane after a success or a stop), BESIDE_SESSION and BESIDE_REVEAL
# (reveal.lua), or BESIDE_REVEAL_TEXT, its text, on a remote host, which
# doesn't have the file. Then a success or a stop closes the pane (unless kept), and
# any other status brings it into view, so a failure is never missed.
#
# With BESIDE_CLOSE_UNLESS_FAILED=1 (a visible pane Rex keeps after any
# exit), a success or a stop closes the pane and a failure leaves it open.
#
# With BESIDE_ASKS=1 (beside run --asks) it reports blocked instead of
# working while the command runs, so Rex marks the tab as waiting for you.
#
# BESIDE_NEWS is the news folder of the pane that opened this one (see
# news.lua), set while setup's wake feature is on: a command that ends on
# its own leaves a line there.
label=$1 msg=$2
shift 2
# shellcheck source=lua/rex-beside/status.sh
. "$(dirname "$0")/status.sh"
# Ctrl+C stops the command, not this script, so the outcome is reported.
trap : INT TERM
if [ "${BESIDE_ASKS:-}" = 1 ]; then
    report blocked "${msg:-Waiting for you: $*}" '' question
else
    report working "${msg:-Running $*}"
fi
start=$(date +%s)
"$@"
status=$?
secs=$(($(date +%s) - start))
case $status in
    0) report 'done' "Finished in ${secs}s" ;;
    130 | 143) report idle "Stopped after ${secs}s" ;;
    *) report error "Exit $status after ${secs}s" ;;
esac
# news STATE MESSAGE: leaves the line, named after this pane, in one move, so
# a reader never sees half of it.
news() {
    [ -d "${BESIDE_NEWS:-}" ] || return 0
    n_file=$BESIDE_NEWS/$(printf '%s' "$REX_BLOCK" | tr -c 'A-Za-z0-9-' '_')
    printf '%s\t%s\t%s\n' "$(clean "$label" 60)" "$1" "$2" >"$BESIDE_NEWS/.part.$$" &&
        mv -f "$BESIDE_NEWS/.part.$$" "$n_file"
}
case $status in
    0) news 'done' "Finished in ${secs}s" ;;
    130 | 143) ;; # the user stopped it, and knows
    *) news error "Exit $status after ${secs}s" ;;
esac 2>/dev/null
# Closing the pane ends this script, so it closes only after this script
# has exited (Rex keeps the pane until then): rex wait sees the command's
# status, not a closed pane. The job ignores the hangup when this script
# exits and holds none of the terminal open. It ignores it from the start:
# HUP is ignored here before the fork, since a trap set inside the job
# could come too late on a busy machine, and the hangup would kill it.
close_later() {
    trap '' HUP
    (
        sleep 0.3
        rex block close "$REX_BLOCK"
    ) </dev/null >/dev/null 2>&1 &
}
if [ "${BESIDE_HIDDEN:-}" = 1 ]; then
    case $status in
        0 | 130 | 143) [ -n "${BESIDE_KEEP:-}" ] || close_later ;;
        *)
            if [ -n "${BESIDE_REVEAL_TEXT:-}" ]; then
                printf '%s\n' "$BESIDE_REVEAL_TEXT" | rex do -
            else
                rex do "$BESIDE_REVEAL"
            fi >/dev/null 2>&1
            ;;
    esac
elif [ "${BESIDE_CLOSE_UNLESS_FAILED:-}" = 1 ]; then
    case $status in 0 | 130 | 143) close_later ;; esac
fi
exit "$status"
