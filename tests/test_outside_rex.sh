#!/bin/sh
# beside outside Rex: commands run here, Markdown opens in $PAGER and files
# in the editor, in the current terminal. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP"
cd "$RP_TMP" || rp_fail "cd"
out() { env -u REX_BLOCK "$RP_REPO/bin/beside" "$@"; }
dump="$RP_REPO/tests/argv_dump.sh"

# A command runs here and keeps its exit status.
[ "$(out x -- echo hi)" = hi ] || rp_fail "command did not run here"
out -w x -- sh -c 'exit 4'
[ $? -eq 4 ] || rp_fail "-w lost the exit status"

# Markdown opens in $PAGER, which may have arguments; piped Markdown too.
PAGER="sh $dump $RP_TMP/p1.json --flag" out "a b.md" || rp_fail "pager failed"
[ "$(jq -c . p1.json)" = '["--flag","a b.md"]' ] || rp_fail "pager got $(jq -c . p1.json)"
[ "$(printf '# hi\n' | PAGER="cat" out)" = "# hi" ] || rp_fail "piped Markdown did not reach the pager"

# --edit runs $VISUAL here with the targets as given.
VISUAL="sh $dump $RP_TMP/e.json" out --edit "a b.txt:4" c.txt || rp_fail "--edit outside Rex"
[ "$(jq -c . e.json)" = '["a b.txt:4","c.txt"]' ] || rp_fail "--edit outside Rex got $(jq -c . e.json)"
exit 0
