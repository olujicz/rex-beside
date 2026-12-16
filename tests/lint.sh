#!/bin/sh
# Checks formatting and lints: StyLua, the Lua language server,
# shfmt, shellcheck and Prettier. Changes nothing; run with --fix to apply
# the formatters. Needs stylua, lua-language-server, shfmt, shellcheck and
# prettier (brew install stylua lua-language-server shfmt shellcheck prettier).
# One that isn't installed is skipped, except in CI ($CI set), where it fails.
cd "$(dirname "$0")/.." || exit 1
fix=
[ "${1:-}" = --fix ] && fix=1
status=0
step() { # NAME CMD...: runs CMD and reports it
    name=$1
    shift
    if ! command -v "$1" >/dev/null 2>&1; then
        if [ -n "${CI:-}" ]; then
            echo "$name: FAIL ($1 not installed)"
            status=1
        else
            echo "$name: SKIP ($1 not installed)"
        fi
        return
    fi
    if out=$("$@" 2>&1); then
        echo "$name: ok"
    else
        printf '%s: FAIL\n%s\n' "$name" "$out"
        status=1
    fi
}

# Prettier reads .gitignore but not .git/info/exclude, so it would check
# local files git ignores; give it the files git would commit instead.
prettier_files=$(git ls-files -co --exclude-standard)

# shfmt's options: POSIX sh, 4-space indents, case patterns indented.
shfmt_opts='-p -i 4 -ci'
shell_files=$(grep -l '^#!/bin/sh' bin/* libexec/*.sh ./*.sh tests/*.sh tests/ci/*.sh .githooks/* demo/*.sh demo/project/*.sh lua/rex-beside/*.sh hooks/*.sh)

if [ -n "$fix" ]; then
    stylua lua libexec tests types
    # shellcheck disable=SC2086 # options and file names without spaces
    shfmt $shfmt_opts -w $shell_files
    # shellcheck disable=SC2086 # file names without spaces
    prettier --log-level warn --ignore-unknown --write $prettier_files
fi
step stylua stylua --check lua libexec tests types
lls_log=tests/tmp/lls.$$
step lua-language-server lua-language-server --check . --checklevel=Information --logpath="$lls_log"
rm -rf "$lls_log"
# shellcheck disable=SC2086 # options and file names without spaces
step shfmt shfmt $shfmt_opts -d $shell_files
# shellcheck disable=SC2086 # file names without spaces
step shellcheck shellcheck $shell_files
# shellcheck disable=SC2086 # file names without spaces
step prettier prettier --check --log-level warn --ignore-unknown $prettier_files
exit $status
