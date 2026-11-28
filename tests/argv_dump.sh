#!/bin/sh
# Writes its arguments after the first as a JSON array to the file named by
# the first argument. Used to check that rex-beside passes argv unchanged.
out=$1
shift
jq -n '$ARGS.positional' --args -- "$@" >"$out.tmp" && mv "$out.tmp" "$out"
