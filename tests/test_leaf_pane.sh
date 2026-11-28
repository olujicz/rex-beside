#!/bin/sh
# Tests for show_markdown and the bin/leaf-pane wrapper. A viewer that dumps
# its arguments stands in for a real one, so the tests see the exact path.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

lp() { REX_BLOCK=$RP_BLOCK REX_PANE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/leaf-pane" "$@"; }
dumper="sh $RP_REPO/tests/argv_dump.sh"
mkdir -p "$RP_TMP/sub"
cd "$RP_TMP/sub" || rp_fail "cd"

# A relative path with a space that doesn't exist yet: created, passed absolute.
lp -v "$dumper $RP_TMP/d1.json" "my notes.md" >/dev/null || rp_fail "leaf-pane failed"
[ -f "$RP_TMP/sub/my notes.md" ] || rp_fail "file was not created"
rp_wait "[ -s '$RP_TMP/d1.json' ]" 10 || rp_fail "viewer never ran"
[ "$(jq -r '.[0]' "$RP_TMP/d1.json")" = "$RP_TMP/sub/my notes.md" ] ||
    rp_fail "viewer got $(jq -c . "$RP_TMP/d1.json")"
[ "$(rp_count_label markdown)" -le 1 ] || rp_fail "more than one markdown pane"

# Piped Markdown goes to a temp stdin.md.
printf '# hi\n' | lp -v "$dumper $RP_TMP/d2.json" >/dev/null || rp_fail "piped leaf-pane failed"
rp_wait "[ -s '$RP_TMP/d2.json' ]" 10 || rp_fail "viewer never ran for stdin"
piped=$(jq -r '.[0]' "$RP_TMP/d2.json")
case $piped in */stdin.md) ;; *) rp_fail "stdin path: $piped" ;; esac
[ "$(cat "$piped")" = "# hi" ] || rp_fail "stdin content: $(cat "$piped")"

# The environment variable picks the viewer.
REX_PANE_MARKDOWN_VIEWER="$dumper $RP_TMP/d3.json" lp a.md >/dev/null || rp_fail "env viewer failed"
rp_wait "[ -s '$RP_TMP/d3.json' ]" 10 || rp_fail "env viewer never ran"
[ "$(jq -r '.[0]' "$RP_TMP/d3.json")" = "$RP_TMP/sub/a.md" ] || rp_fail "env viewer path"

# A viewer that isn't installed is named in the error.
err=$(lp -v mdfoo a.md 2>&1) && rp_fail "missing viewer succeeded"
printf '%s' "$err" | grep -q "markdown viewer not found: mdfoo" || rp_fail "missing viewer message: $err"

# A second file replaces the markdown pane.
lp -v '["sh","-c","sleep 30","viewer"]' a.md >/dev/null || rp_fail "first long viewer failed"
lp -v '["sh","-c","sleep 30","viewer"]' b.md >/dev/null || rp_fail "second long viewer failed"
[ "$(rp_count_label markdown)" = 1 ] || rp_fail "expected one markdown pane, got $(rp_count_label markdown)"

# A missing directory is an error, not a stray file.
err=$(lp -v less nodir/x.md 2>&1) && rp_fail "missing directory succeeded"
printf '%s' "$err" | grep -q "no such directory" || rp_fail "missing directory message: $err"

# Module not loaded: the same hint as rex-pane.
err=$(REX_BLOCK=$RP_BLOCK REX_PANE_SCRIPT=/nonexistent.lua "$RP_REPO/bin/leaf-pane" a.md 2>&1)
[ "$err" = 'leaf-pane: add require("rex-pane").setup{} to your Rex init.lua' ] || rp_fail "hint: $err"
exit 0
