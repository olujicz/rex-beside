#!/bin/sh
# Runs a side pane's command and reports its state to Rex with the Program
# Status Protocol (OSC 7501): working while it runs, then done, error (with
# the exit status) or idle (stopped by the user).
#
# Usage: run.sh LABEL COMMAND [ARGS...]
label=$1
shift
clean() { printf '%s' "$1" | tr -d '\000-\037\177' | cut -c "1-$2"; }
b64() { printf '%s' "$1" | base64 | tr -d '\n'; }
report() { # report STATE MESSAGE
    # shellcheck disable=SC1003 # \033\\ is ESC \, the sequence's terminator
    printf '\033]7501;state=%s:app=beside:title=%s:msg=%s\033\\' "$1" \
        "$(b64 "$(clean "$label" 60)")" "$(b64 "$(clean "$2" 200)")"
}
# Ctrl+C stops the command, not this script, so the outcome is reported.
trap : INT TERM
report working "Running $*"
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
