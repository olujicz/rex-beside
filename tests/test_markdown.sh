#!/bin/sh
# Tests for show_markdown and rex-beside's Markdown mode. A viewer that dumps
# its arguments stands in for a real one, so the tests see the exact path.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

lp() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS TMPDIR=$RP_TMP/t "$RP_REPO/bin/beside" "$@"; }
mkdir -p "$RP_TMP/t"
dumper="sh $RP_REPO/tests/argv_dump.sh"
mkdir -p "$RP_TMP/sub"
cd "$RP_TMP/sub" || rp_fail "cd"

# A relative path with a space that doesn't exist yet: created, passed absolute.
lp -v "$dumper $RP_TMP/d1.json" "my notes.md" >/dev/null || rp_fail "rex-beside FILE failed"
[ -f "$RP_TMP/sub/my notes.md" ] || rp_fail "file was not created"
rp_wait "[ -s '$RP_TMP/d1.json' ]" 10 || rp_fail "viewer never ran"
[ "$(jq -r '.[0]' "$RP_TMP/d1.json")" = "$RP_TMP/sub/my notes.md" ] ||
    rp_fail "viewer got $(jq -c . "$RP_TMP/d1.json")"
[ "$(rp_count_label markdown)" -le 1 ] || rp_fail "more than one markdown pane"

# Piped Markdown goes to a stdin file for the calling pane.
printf '# hi\n' | lp -v "$dumper $RP_TMP/d2.json" >/dev/null || rp_fail "piped rex-beside failed"
rp_wait "[ -s '$RP_TMP/d2.json' ]" 10 || rp_fail "viewer never ran for stdin"
piped=$(jq -r '.[0]' "$RP_TMP/d2.json")
case $piped in "$RP_TMP"/t/*/stdin-*.md) ;; *) rp_fail "stdin path: $piped" ;; esac
[ "$(cat "$piped")" = "# hi" ] || rp_fail "stdin content: $(cat "$piped")"

# Piping again reuses that file instead of leaving another behind; "-" works too.
printf '# again\n' | lp -v "$dumper $RP_TMP/d2b.json" - >/dev/null || rp_fail "second pipe failed"
rp_wait "[ -s '$RP_TMP/d2b.json' ]" 10 || rp_fail "viewer never ran for the second pipe"
[ "$(jq -r '.[0]' "$RP_TMP/d2b.json")" = "$piped" ] || rp_fail "second pipe used a new file"
[ "$(cat "$piped")" = "# again" ] || rp_fail "second pipe content: $(cat "$piped")"
[ "$(find "$RP_TMP/t" -name 'stdin-*' | wc -l | tr -d ' ')" = 1 ] || rp_fail "stdin files piled up"

# Stale stdin files are cleaned up.
stale=$(dirname "$piped")/stdin-old.md
: >"$stale" && touch -t 202001010000 "$stale"
printf x | lp -v "$dumper $RP_TMP/d2c.json" >/dev/null || rp_fail "third pipe failed"
[ -e "$stale" ] && rp_fail "stale stdin file left"

# -p and -r reach the Markdown pane; -k and -w are for commands only.
PATH="$RP_TMP/userbin:$PATH" STUB_OUT=$RP_TMP/stubpr.json REX_BLOCK=$RP_BLOCK \
    REX_BESIDE_SCRIPT=$RP_REPO/tests/stub_show.lua "$RP_REPO/bin/beside" -p below -r 30 a.md >/dev/null ||
    rp_fail "stub -p -r run failed"
[ "$(jq -c '[.place, .ratio]' "$RP_TMP/stubpr.json")" = '["below",30]' ] ||
    rp_fail "-p/-r not sent: $(jq -c . "$RP_TMP/stubpr.json")"
lp -k a.md >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "-k with Markdown was accepted"
lp -w a.md >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "-w with Markdown was accepted"

# The environment variable picks the viewer.
REX_BESIDE_MARKDOWN_VIEWER="$dumper $RP_TMP/d3.json" lp a.md >/dev/null || rp_fail "env viewer failed"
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

# The wrapper sends the viewer as given, with the caller's PATH to find it on.
mkdir -p "$RP_TMP/userbin"
cat >"$RP_TMP/userbin/myviewer" <<EOF
#!/bin/sh
printf '%s\n' "\$0" "\$@" >"$RP_TMP/myviewer.out"
EOF
chmod +x "$RP_TMP/userbin/myviewer"
PATH="$RP_TMP/userbin:$PATH" STUB_OUT=$RP_TMP/stub.json REX_BLOCK=$RP_BLOCK \
    REX_BESIDE_SCRIPT=$RP_REPO/tests/stub_show.lua "$RP_REPO/bin/beside" -v 'myviewer --flag' a.md >/dev/null ||
    rp_fail "stub run failed"
[ "$(jq -r .viewer "$RP_TMP/stub.json")" = 'myviewer --flag' ] ||
    rp_fail "wrapper changed the viewer: $(jq -r .viewer "$RP_TMP/stub.json")"
[ "$(jq -r .search_path "$RP_TMP/stub.json")" = "$RP_TMP/userbin:$PATH" ] ||
    rp_fail "wrapper did not send its PATH"

# Lua finds the viewer on search_path even when its own PATH lacks it, and
# runs it by absolute path.
REX_BLOCK=$RP_BLOCK rex do "$RP_HARNESS" --action beside_markdown path="$RP_TMP/sub/a.md" \
    viewer='myviewer --flag' search_path="$RP_TMP/userbin:/usr/bin:/bin" >/dev/null ||
    rp_fail "show_markdown with search_path failed"
rp_wait "[ -s '$RP_TMP/myviewer.out' ]" 10 || rp_fail "viewer from search_path never ran"
[ "$(cat "$RP_TMP/myviewer.out")" = "$(printf '%s\n' "$RP_TMP/userbin/myviewer" --flag "$RP_TMP/sub/a.md")" ] ||
    rp_fail "viewer from search_path got: $(cat "$RP_TMP/myviewer.out")"

# An auto-picked leaf starts in a theme that follows light/dark mode when
# the user chose none, and in the user's own theme otherwise.
mkdir -p "$RP_TMP/leafbin" "$RP_TMP/xdg/leaf"
cat >"$RP_TMP/leafbin/leaf" <<EOF
#!/bin/sh
printf 'theme=%s args=%s\n' "\${LEAF_THEME:-}" "\$*" >"$RP_TMP/leaf.out"
EOF
chmod +x "$RP_TMP/leafbin/leaf"
auto_leaf() {
    rm -f "$RP_TMP/leaf.out"
    env -u LEAF_THEME XDG_CONFIG_HOME="$RP_TMP/xdg" REX_BLOCK="$RP_BLOCK" rex do "$RP_HARNESS" --action beside_markdown \
        path="$RP_TMP/sub/a.md" search_path="$RP_TMP/leafbin:/usr/bin:/bin" >/dev/null || rp_fail "auto leaf pane failed"
    rp_wait "[ -s '$RP_TMP/leaf.out' ]" 10 || rp_fail "auto leaf never ran"
}
auto_leaf
[ "$(cat "$RP_TMP/leaf.out")" = "theme=$(rp_leaf_theme) args=-w $RP_TMP/sub/a.md" ] ||
    rp_fail "auto leaf theme: $(cat "$RP_TMP/leaf.out")"
printf 'theme = "forest"\n' >"$RP_TMP/xdg/leaf/config.toml"
auto_leaf
[ "$(cat "$RP_TMP/leaf.out")" = "theme= args=-w $RP_TMP/sub/a.md" ] ||
    rp_fail "leaf config theme overridden: $(cat "$RP_TMP/leaf.out")"

# The picker lists untracked and non-ASCII Markdown files, unquoted.
repo=$RP_TMP/pickrepo
mkdir -p "$repo/docs" && git -C "$repo" init -q && printf x >"$repo/docs/žćč.md" && printf x >"$repo/README.md" &&
    git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -qm init && printf x >"$repo/PLAN.md"
files=$(rex do -e "package.path = '$RP_REPO/lua/?.lua;$RP_REPO/lua/?/init.lua;' .. package.path
    local root, files = require('rex-beside')._internal.markdown_files('$repo/docs')
    return { root = root, files = files }") || rp_fail "markdown_files failed"
[ "$(printf '%s' "$files" | jq -c .files)" = '["PLAN.md","README.md","docs/žćč.md"]' ] ||
    rp_fail "picker files: $(printf '%s' "$files" | jq -c .files)"

# Module not loaded: the same hint as rex-beside.
err=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=/nonexistent.lua "$RP_REPO/bin/beside" a.md 2>&1)
[ "$err" = 'beside: add require("rex-beside").setup{} to your Rex init.lua, or run rex config reload' ] || rp_fail "hint: $err"
exit 0
