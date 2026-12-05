#!/bin/sh
# Runs rex-beside's tests: Lua unit tests, the pane logic against a fake Rex
# (tests/unit_fake.lua, under luajit or lua5.1), then every tests/test_*.sh.
# Needs a running local Rex server, rex and jq.
# --offline runs what needs no Rex, as CI does: the tests whose header says
# "Needs no Rex", and the unit tests and fake Rex tests under luajit or lua5.1.
cd "$(dirname "$0")/.." || exit 1
status=0

# unit_offline runs the unit tests without Rex; unit_fake runs the pane
# logic against a fake Rex, which is quick, so it runs either way.
lua=$(command -v luajit || command -v lua5.1 || command -v lua)
if [ "${1:-}" = --offline ]; then
    # shellcheck disable=SC2046 # test file names have no spaces
    set -- $(grep -l '^# .*Needs no Rex' tests/test_*.sh)
    units="unit_offline unit_fake"
else
    set -- tests/test_*.sh
    units=unit_fake
    out=$(rex do tests/unit.lua 2>&1)
    if [ "$out" = '"ok"' ]; then
        echo "unit: ok"
    else
        printf 'unit: FAIL\n%s\n' "$out"
        status=1
    fi
fi

for unit in $units; do
    if [ -z "$lua" ]; then
        echo "$unit: SKIP (no luajit, lua5.1 or lua)"
    elif out=$("$lua" "tests/$unit.lua" "$PWD" 2>&1) && [ "$out" = ok ]; then
        echo "$unit: ok"
    else
        printf '%s: FAIL\n%s\n' "$unit" "$out"
        status=1
    fi
done

for t; do
    [ -e "$t" ] || continue
    if sh "$t"; then echo "$(basename "$t"): ok"; else
        echo "$(basename "$t"): FAIL"
        status=1
    fi
done
exit $status
