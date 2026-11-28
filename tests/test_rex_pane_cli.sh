#!/bin/sh
# Tests for the bin/rex-pane wrapper.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

cli() { REX_BLOCK=$RP_BLOCK REX_PANE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/rex-pane" "$@"; }
dump=$RP_TMP/argv.json
nl=$(printf 'two\nlines')
tab=$(printf 'tab\there')

# Arguments reach the program unchanged.
out=$(cli dump -- sh "$RP_REPO/tests/argv_dump.sh" "$dump" \
    'a b' '"q"' "it's" '$HOME' 'back\slash' "$nl" "$tab" 'žćč 🚀' '') || rp_fail "rex-pane failed: $out"
rp_wait "[ -s '$dump' ]" 10 || rp_fail "the command never ran"
expected=$(jq -n --args '$ARGS.positional' -- 'a b' '"q"' "it's" '$HOME' 'back\slash' "$nl" "$tab" 'žćč 🚀' '')
[ "$(jq -c . "$dump")" = "$(printf '%s' "$expected" | jq -c .)" ] ||
    rp_fail "argv changed: $(jq -c . "$dump")"

# It prints the new block ID on one line.
printf '%s\n' "$out" | grep -qx 'block:[0-9a-f-]*' || rp_fail "output is not a block ID: $out"

# -p, -r and -k reach the action.
cli -p below -r 30 -k below -- true >/dev/null || rp_fail "flags rejected"
[ "$(rp_count_label below)" = 1 ] || rp_fail "no pane from -p below"

# Options may also follow the label.
cli after -p below -k -- true >/dev/null || rp_fail "options after the label rejected"
[ "$(rp_count_label after)" = 1 ] || rp_fail "no pane from options after the label"

# Backslashes survive with gawk too, when it is installed.
if command -v gawk >/dev/null 2>&1; then
    mkdir -p "$RP_TMP/gawk" && ln -sf "$(command -v gawk)" "$RP_TMP/gawk/awk"
    gdump=$RP_TMP/gargv.json
    PATH="$RP_TMP/gawk:$PATH" cli gdump -- sh "$RP_REPO/tests/argv_dump.sh" "$gdump" 'a\nb' 'c\d' >/dev/null ||
        rp_fail "gawk run failed"
    rp_wait "[ -s '$gdump' ]" 10 || rp_fail "gawk command never ran"
    [ "$(jq -c . "$gdump")" = "$(jq -nc --args '$ARGS.positional' -- 'a\nb' 'c\d')" ] ||
        rp_fail "gawk changed argv: $(jq -c . "$gdump")"
fi

# Outside Rex the command runs here.
[ "$(env -u REX_BLOCK "$RP_REPO/bin/rex-pane" x -- echo hi)" = hi ] || rp_fail "outside Rex did not run the command"

# Bad usage exits 2 with the usage text.
err=$("$RP_REPO/bin/rex-pane" x echo 2>&1)
[ $? -eq 2 ] || rp_fail "bad usage did not exit 2"
printf '%s' "$err" | grep -q '^Usage: rex-pane' || rp_fail "no usage text: $err"

# Module not loaded: one clear line, exit 1.
hint='rex-pane: add require("rex-pane").setup{} to your Rex init.lua'
err=$(REX_BLOCK=$RP_BLOCK REX_PANE_SCRIPT=/nonexistent.lua "$RP_REPO/bin/rex-pane" x -- true 2>&1)
[ $? -eq 1 ] || rp_fail "missing module did not exit 1"
[ "$err" = "$hint" ] || rp_fail "missing module message: $err"
exit 0
