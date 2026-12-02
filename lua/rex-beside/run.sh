#!/bin/sh
# Runs a side pane's command and reports its state to Rex with the Program
# Status Protocol (OSC 7501): working while it runs, then done, error (with
# the exit status) or idle (stopped by the user).
#
# Usage: run.sh LABEL MESSAGE COMMAND [ARGS...]
#   MESSAGE is what Rex shows while it runs; empty for "Running COMMAND".
#   It is always given, so a COMMAND can start with any word.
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
exit "$status"
