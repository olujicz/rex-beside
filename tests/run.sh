#!/bin/sh
# Runs rex-pane's tests: Lua unit tests, then every tests/test_*.sh.
# Needs a running local Rex server, rex and jq.
cd "$(dirname "$0")/.." || exit 1
status=0

out=$(rex do tests/unit.lua 2>&1)
if [ "$out" = '"ok"' ]; then
    echo "unit: ok"
else
    printf 'unit: FAIL\n%s\n' "$out"
    status=1
fi

for t in tests/test_*.sh; do
    [ -e "$t" ] || continue
    if sh "$t"; then echo "$(basename "$t"): ok"; else echo "$(basename "$t"): FAIL"; status=1; fi
done
exit $status
