#!/bin/sh
# Checks formatting and lints: StyLua, the Lua language server, shellcheck
# and Prettier. Changes nothing; run with --fix to apply the formatters.
# Needs stylua, lua-language-server, shellcheck and prettier
# (brew install stylua lua-language-server shellcheck prettier).
cd "$(dirname "$0")/.." || exit 1
fix=
[ "${1:-}" = --fix ] && fix=1
status=0
step() { # NAME CMD...: runs CMD and reports it
    name=$1
    shift
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "$name: SKIP ($1 not installed)"
        return
    fi
    if out=$("$@" 2>&1); then
        echo "$name: ok"
    else
        printf '%s: FAIL\n%s\n' "$name" "$out"
        status=1
    fi
}

shell_files=$(grep -l '^#!/bin/sh' bin/* ./*.sh tests/*.sh .githooks/* demo/*.sh demo/project/*.sh lua/rex-beside/*.sh hooks/*.sh)

if [ -n "$fix" ]; then
    stylua lua tests types
    prettier --log-level warn --write .
fi
step stylua stylua --check lua tests types
lls_log=tests/tmp/lls.$$
step lua-language-server lua-language-server --check . --checklevel=Information --logpath="$lls_log"
rm -rf "$lls_log"
# shellcheck disable=SC2086 # file names without spaces
step shellcheck shellcheck $shell_files
step prettier prettier --check --log-level warn .
exit $status
