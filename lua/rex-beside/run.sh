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
# pane after a success), BESIDE_SESSION and BESIDE_REVEAL (reveal.lua).
# Then a success or a stop closes the pane, and any other status brings
# it into view, so a failure is never missed.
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
if [ "${BESIDE_HIDDEN:-}" = 1 ]; then
    case $status in
        0) [ -n "${BESIDE_KEEP:-}" ] || rex block close "$REX_BLOCK" >/dev/null 2>&1 ;;
        130 | 143) rex block close "$REX_BLOCK" >/dev/null 2>&1 ;;
        *) rex do "$BESIDE_REVEAL" >/dev/null 2>&1 ;;
    esac
fi
exit "$status"
