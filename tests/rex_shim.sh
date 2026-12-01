#!/bin/sh
# Stands in for rex: logs each call to $RP_SHIM_LOG, prints $RP_KEYMAP for
# rex keymap and fakes rex config reload, so tests never reach a server or
# the user's config. Every other call fails.
printf '%s\n' "$*" >>"$RP_SHIM_LOG"
case $* in
    "config reload") exit 0 ;;
    keymap) cat "$RP_KEYMAP" ;;
    *) exit 1 ;;
esac
