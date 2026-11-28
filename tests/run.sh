#!/bin/sh
# Runs rex-pane's tests: Lua unit tests, then every tests/test_*.sh.
# Needs a running local Rex server, rex and jq.
# --offline runs only the installer tests, which need no Rex (as in CI).
cd "$(dirname "$0")/.." || exit 1
status=0

if [ "${1:-}" = --offline ]; then
    set -- tests/test_install.sh tests/test_install_skills.sh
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
