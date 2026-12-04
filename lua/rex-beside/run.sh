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
# pane after a success or a stop), BESIDE_SESSION and BESIDE_REVEAL (reveal.lua).
# Then a success or a stop closes the pane (unless kept), and any other status brings
# it into view, so a failure is never missed.
#
# With BESIDE_CLOSE_UNLESS_FAILED=1 (a visible pane Rex keeps after any
# exit), a success or a stop closes the pane and a failure leaves it open.
label=$1 msg=$2
shift 2
# shellcheck source=lua/rex-beside/status.sh
. "$(dirname "$0")/status.sh"
# Ctrl+C stops the command, not this script, so the outcome is reported.
trap : INT TERM
report working "${msg:-Running $*}"
start=$(date +%s)
"$@"
status=$?
secs=$(($(date +%s) - start))
case $status in
    0) report 'done' "Finished in ${secs}s" ;;
    130 | 143) report idle "Stopped after ${secs}s" ;;
    *) report error "Exit $status after ${secs}s" ;;
esac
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
        *) rex do "$BESIDE_REVEAL" >/dev/null 2>&1 ;;
    esac
elif [ "${BESIDE_CLOSE_UNLESS_FAILED:-}" = 1 ]; then
    case $status in 0 | 130 | 143) close_later ;; esac
fi
exit "$status"
