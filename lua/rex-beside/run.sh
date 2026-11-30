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
# clean TEXT MAX: TEXT without control characters, cut to MAX bytes. Bytes,
# as cut -c counts on GNU and in the C locale, but never half a UTF-8
# character: the sed drops a lead byte left without all its continuation
# bytes.
lead=$(printf '\300-\377') lead3=$(printf '\340-\377') lead4=$(printf '\360-\377') cont=$(printf '\200-\277')
clean() {
    printf '%s' "$1" | LC_ALL=C tr -d '\000-\037\177' | LC_ALL=C cut -b "1-$2" |
        LC_ALL=C sed -e "s/[$lead]\$//" -e "s/[$lead3][$cont]\$//" -e "s/[$lead4][$cont][$cont]\$//"
}
b64() { printf '%s' "$1" | base64 | tr -d '\n'; }
report() { # report STATE MESSAGE
    # shellcheck disable=SC1003 # \033\\ is ESC \, the sequence's terminator
    printf '\033]7501;state=%s:app=beside:title=%s:msg=%s\033\\' "$1" \
        "$(b64 "$(clean "$label" 60)")" "$(b64 "$(clean "$2" 200)")"
}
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
