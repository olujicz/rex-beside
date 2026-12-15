#!/bin/sh
# Sourced by run.sh and watch.sh: reports a pane's state to Rex with the
# Program Status Protocol (OSC 7501). Expects $label.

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

# report STATE MESSAGE [PROGRESS [KIND]]: PROGRESS is 0 to 100, for working
# only; KIND is what a blocked pane waits for (question, permission, auth).
report() {
    r_progress=''
    [ -z "${3:-}" ] || r_progress=":progress=$3"
    [ -z "${4:-}" ] || r_progress="$r_progress:kind=$4"
    # shellcheck disable=SC1003,SC2154 # \033\\ is ESC \, the terminator; label comes from the sourcing script
    printf '\033]7501;state=%s:app=beside:title=%s%s:msg=%s\033\\' "$1" \
        "$(b64 "$(clean "$label" 60)")" "$r_progress" "$(b64 "$(clean "$2" 200)")"
}
