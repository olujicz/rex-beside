#!/bin/sh
# Tests for show_markdown and beside's Markdown mode. A viewer that dumps
# its arguments stands in for a real one, so the tests see the exact path.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

# lp HARNESS ARGS...: beside show, with rex-beside loaded by HARNESS.
lp() {
    h=$1; shift
    REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$h TMPDIR=$RP_TMP/t "$RP_REPO/bin/beside" show "$@"
}
# dumper NAME: a harness whose viewer writes its arguments to $RP_TMP/NAME.json.
dumper() { rp_harness_with "$1" "{ markdown_viewer = { 'sh', '$RP_REPO/tests/argv_dump.sh', '$RP_TMP/$1.json' } }"; }
mkdir -p "$RP_TMP/t" "$RP_TMP/sub"
cd "$RP_TMP/sub" || rp_fail "cd"

# A relative path with a space that doesn't exist yet: created, passed absolute.
lp "$(dumper d1)" "my notes.md" >/dev/null || rp_fail "beside FILE failed"
[ -f "$RP_TMP/sub/my notes.md" ] || rp_fail "file was not created"
rp_wait "[ -s '$RP_TMP/d1.json' ]" 10 || rp_fail "viewer never ran"
[ "$(jq -r '.[0]' "$RP_TMP/d1.json")" = "$RP_TMP/sub/my notes.md" ] ||
    rp_fail "viewer got $(jq -c . "$RP_TMP/d1.json")"
# The stand-in viewer exits at once, so its pane may already be gone; that
# it ran is checked above. Never more than one, though.
[ "$(rp_count_label markdown)" -le 1 ] || rp_fail "more than one markdown pane"

# Piped Markdown goes to a stdin file for the calling pane.
printf '# hi\n' | lp "$(dumper d2)" >/dev/null || rp_fail "piped beside failed"
rp_wait "[ -s '$RP_TMP/d2.json' ]" 10 || rp_fail "viewer never ran for stdin"
piped=$(jq -r '.[0]' "$RP_TMP/d2.json")
case $piped in "$RP_TMP"/t/*/stdin-*.md) ;; *) rp_fail "stdin path: $piped" ;; esac
[ "$(cat "$piped")" = "# hi" ] || rp_fail "stdin content: $(cat "$piped")"

# Piping again reuses that file instead of leaving another behind; "-" works too.
printf '# again\n' | lp "$(dumper d2b)" - >/dev/null || rp_fail "second pipe failed"
rp_wait "[ -s '$RP_TMP/d2b.json' ]" 10 || rp_fail "viewer never ran for the second pipe"
[ "$(jq -r '.[0]' "$RP_TMP/d2b.json")" = "$piped" ] || rp_fail "second pipe used a new file"
[ "$(cat "$piped")" = "# again" ] || rp_fail "second pipe content: $(cat "$piped")"
[ "$(find "$RP_TMP/t" -name 'stdin-*' | wc -l | tr -d ' ')" = 1 ] || rp_fail "stdin files piled up"

# Stale stdin files are cleaned up.
stale=$(dirname "$piped")/stdin-old.md
: >"$stale" && touch -t 202001010000 "$stale"
printf x | lp "$(dumper d2c)" >/dev/null || rp_fail "third pipe failed"
[ -e "$stale" ] && rp_fail "stale stdin file left"

# -k and -w are for commands only.
lp "$RP_HARNESS" -k a.md >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "-k with Markdown was accepted"
lp "$RP_HARNESS" -w a.md >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "-w with Markdown was accepted"

# A viewer that isn't installed is named in the error.
err=$(lp "$(rp_harness_with missing "{ markdown_viewer = { 'mdfoo' } }")" a.md 2>&1) && rp_fail "missing viewer succeeded"
printf '%s' "$err" | grep -q "markdown viewer not found: mdfoo" || rp_fail "missing viewer message: $err"

# A second file replaces the markdown pane.
long=$(rp_harness_with long "{ markdown_viewer = { 'sh', '-c', 'sleep 30', 'viewer' } }")
lp "$long" a.md >/dev/null || rp_fail "first long viewer failed"
lp "$long" b.md >/dev/null || rp_fail "second long viewer failed"
[ "$(rp_count_label markdown)" = 1 ] || rp_fail "expected one markdown pane, got $(rp_count_label markdown)"

# A missing directory is an error, not a stray file.
err=$(lp "$long" nodir/x.md 2>&1) && rp_fail "missing directory succeeded"
printf '%s' "$err" | grep -q "no such directory" || rp_fail "missing directory message: $err"

# A read-only file is shown, not refused for being unwritable.
printf '# ro\n' >"$RP_TMP/sub/ro.md" && chmod 444 "$RP_TMP/sub/ro.md"
lp "$(dumper d3)" ro.md >/dev/null || rp_fail "read-only file was refused"
rp_wait "[ -s '$RP_TMP/d3.json' ]" 10 || rp_fail "viewer never ran for the read-only file"

# An exported CDPATH doesn't change the path beside sends.
mkdir -p "$RP_TMP/sub/docs" "$RP_TMP/other/docs"
(CDPATH="$RP_TMP/other" && export CDPATH && lp "$(dumper d4)" docs/c.md >/dev/null) ||
    rp_fail "beside with CDPATH failed"
rp_wait "[ -s '$RP_TMP/d4.json' ]" 10 || rp_fail "viewer never ran with CDPATH"
[ "$(jq -r '.[0]' "$RP_TMP/d4.json")" = "$RP_TMP/sub/docs/c.md" ] ||
    rp_fail "CDPATH changed the path: $(jq -c . "$RP_TMP/d4.json")"

# The wrapper sends the caller's PATH to find the viewer on.
mkdir -p "$RP_TMP/userbin"
cat >"$RP_TMP/userbin/myviewer" <<EOF
#!/bin/sh
printf '%s\n' "\$0" "\$@" >"$RP_TMP/myviewer.out"
EOF
chmod +x "$RP_TMP/userbin/myviewer"
PATH="$RP_TMP/userbin:$PATH" STUB_OUT=$RP_TMP/stub.json REX_BLOCK=$RP_BLOCK \
    REX_BESIDE_SCRIPT=$RP_REPO/tests/stub_show.lua "$RP_REPO/bin/beside" show a.md >/dev/null ||
    rp_fail "stub run failed"
[ "$(jq -r .search_path "$RP_TMP/stub.json")" = "$RP_TMP/userbin:$PATH" ] ||
    rp_fail "wrapper did not send its PATH"

# Lua finds the viewer on search_path even when its own PATH lacks it, and
# runs it by absolute path.
REX_BLOCK=$RP_BLOCK rex do "$(rp_harness_with mine "{ markdown_viewer = { 'myviewer', '--flag' } }")" \
    --action beside_markdown path="$RP_TMP/sub/a.md" search_path="$RP_TMP/userbin:/usr/bin:/bin" >/dev/null ||
    rp_fail "show_markdown with search_path failed"
rp_wait "[ -s '$RP_TMP/myviewer.out' ]" 10 || rp_fail "viewer from search_path never ran"
[ "$(cat "$RP_TMP/myviewer.out")" = "$(printf '%s\n' "$RP_TMP/userbin/myviewer" --flag "$RP_TMP/sub/a.md")" ] ||
    rp_fail "viewer from search_path got: $(cat "$RP_TMP/myviewer.out")"

# The picker lists untracked and non-ASCII Markdown files, unquoted.
repo=$RP_TMP/pickrepo
mkdir -p "$repo/docs" && git -C "$repo" init -q && printf x >"$repo/docs/žćč.md" && printf x >"$repo/README.md" &&
    git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -qm init && printf x >"$repo/PLAN.md"
files=$(rex do -e "package.path = '$RP_REPO/lua/?.lua;$RP_REPO/lua/?/init.lua;' .. package.path
    local root, files = require('rex-beside')._internal.markdown_files('$repo/docs')
    return { root = root, files = files }") || rp_fail "markdown_files failed"
[ "$(printf '%s' "$files" | jq -c .files)" = '["PLAN.md","README.md","docs/žćč.md"]' ] ||
    rp_fail "picker files: $(printf '%s' "$files" | jq -c .files)"

# Module not loaded: the same hint as for commands.
err=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=/nonexistent.lua "$RP_REPO/bin/beside" show a.md 2>&1)
[ "$err" = 'beside: add require("rex-beside").setup{} to your Rex init.lua, or run rex config reload' ] || rp_fail "hint: $err"
exit 0
