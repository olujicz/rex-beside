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

# The viewer is resolved with the caller's PATH and sent as an absolute path,
# because the Rex server's PATH may not have it.
mkdir -p "$RP_TMP/userbin" && printf '#!/bin/sh\n' >"$RP_TMP/userbin/myviewer" && chmod +x "$RP_TMP/userbin/myviewer"
PATH="$RP_TMP/userbin:$PATH" STUB_OUT=$RP_TMP/stub.json REX_BLOCK=$RP_BLOCK \
    REX_PANE_SCRIPT=$RP_REPO/tests/stub_show.lua "$RP_REPO/bin/leaf-pane" -v 'myviewer --flag' a.md >/dev/null ||
    rp_fail "stub run failed"
[ "$(jq -r .viewer "$RP_TMP/stub.json")" = '["'"$RP_TMP"'/userbin/myviewer","--flag"]' ] ||
    rp_fail "viewer not resolved by the wrapper: $(jq -r .viewer "$RP_TMP/stub.json")"

# The picker lists untracked and non-ASCII Markdown files, unquoted.
repo=$RP_TMP/pickrepo
mkdir -p "$repo/docs" && git -C "$repo" init -q && printf x >"$repo/docs/žćč.md" && printf x >"$repo/README.md" &&
    git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -qm init && printf x >"$repo/PLAN.md"
files=$(rex do -e "package.path = '$RP_REPO/lua/?.lua;' .. package.path
    local root, files = require('rex-pane')._internal.markdown_files('$repo/docs')
    return { root = root, files = files }") || rp_fail "markdown_files failed"
[ "$(printf '%s' "$files" | jq -c .files)" = '["PLAN.md","README.md","docs/žćč.md"]' ] ||
    rp_fail "picker files: $(printf '%s' "$files" | jq -c .files)"

# Module not loaded: the same hint as rex-pane.
err=$(REX_BLOCK=$RP_BLOCK REX_PANE_SCRIPT=/nonexistent.lua "$RP_REPO/bin/leaf-pane" a.md 2>&1)
[ "$err" = 'leaf-pane: add require("rex-pane").setup{} to your Rex init.lua' ] || rp_fail "hint: $err"
exit 0
