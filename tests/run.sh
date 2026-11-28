#!/bin/sh
# Runs rex-beside's tests: Lua unit tests, then every tests/test_*.sh.
# Needs a running local Rex server, rex and jq.
# --offline runs what needs no Rex, as CI does: the tests whose header says
# "Needs no Rex", and the unit tests under luajit or lua5.1.
cd "$(dirname "$0")/.." || exit 1
status=0

if [ "${1:-}" = --offline ]; then
    # shellcheck disable=SC2046 # test file names have no spaces
    set -- $(grep -l '^# .*Needs no Rex' tests/test_*.sh)
    lua=$(command -v luajit || command -v lua5.1 || command -v lua)
    if [ -z "$lua" ]; then
        echo "unit: SKIP (no luajit, lua5.1 or lua)"
    elif out=$("$lua" tests/unit_offline.lua "$PWD" 2>&1) && [ "$out" = ok ]; then
        echo "unit (offline): ok"
    else
        printf 'unit (offline): FAIL\n%s\n' "$out"
        status=1
    fi
else
    set -- tests/test_*.sh
    out=$(rex do tests/unit.lua 2>&1)
    if [ "$out" = '"ok"' ]; then
        echo "unit: ok"
    else
        printf 'unit: FAIL\n%s\n' "$out"
        status=1
    fi
fi

for t do
    [ -e "$t" ] || continue
    if sh "$t"; then echo "$(basename "$t"): ok"; else echo "$(basename "$t"): FAIL"; status=1; fi
done
exit $status
