#!/bin/sh
# rex-beside outside Rex: commands run here and Markdown opens in the viewer
# here, with the viewer given the same ways as inside Rex. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP"
cd "$RP_TMP" || rp_fail "cd"
out() { env -u REX_BLOCK -u REX_BESIDE_MARKDOWN_VIEWER -u REX_BESIDE_MARKDOWN_APP "$RP_REPO/bin/beside" "$@"; }
dump="$RP_REPO/tests/argv_dump.sh"

# A command runs here and keeps its exit status.
[ "$(out x -- echo hi)" = hi ] || rp_fail "command did not run here"
out -w x -- sh -c 'exit 4'
[ $? -eq 4 ] || rp_fail "-w lost the exit status"

# Words: the file is appended, or put where {file} is.
out -v "sh $dump $RP_TMP/w1.json --flag" "a b.md" || rp_fail "word viewer failed"
[ "$(jq -c . w1.json)" = "$(jq -nc --arg f "$RP_TMP/a b.md" '["--flag",$f]')" ] ||
    rp_fail "word viewer got $(jq -c . w1.json)"
out -v "sh $dump $RP_TMP/w2.json {file} --after" a.md || rp_fail "word {file} viewer failed"
[ "$(jq -c . w2.json)" = "$(jq -nc --arg f "$RP_TMP/a.md" '[$f,"--after"]')" ] ||
    rp_fail "word {file} viewer got $(jq -c . w2.json)"

# A JSON array, as accepted inside Rex: spaces and escapes survive, {file}
# is replaced, and the environment variable works the same way.
out -v '["sh","'"$dump"'","'"$RP_TMP"'/j1.json","two words","q\"uote","{file}"]' a.md ||
    rp_fail "JSON viewer failed"
[ "$(jq -c . j1.json)" = "$(jq -nc --arg f "$RP_TMP/a.md" '["two words","q\"uote",$f]')" ] ||
    rp_fail "JSON viewer got $(jq -c . j1.json)"
REX_BESIDE_MARKDOWN_VIEWER='["sh","'"$dump"'","'"$RP_TMP"'/j2.json"]' env -u REX_BLOCK "$RP_REPO/bin/beside" a.md ||
    rp_fail "JSON viewer from the environment failed"
[ "$(jq -c . j2.json)" = "$(jq -nc --arg f "$RP_TMP/a.md" '[$f]')" ] ||
    rp_fail "environment JSON viewer got $(jq -c . j2.json)"

# An auto-picked leaf follows light/dark mode unless the user chose a theme.
mkdir -p "$RP_TMP/fakebin" "$RP_TMP/xdg/leaf"
cat >"$RP_TMP/fakebin/leaf" <<EOF
#!/bin/sh
printf 'theme=%s args=%s\n' "\${LEAF_THEME:-}" "\$*" >"$RP_TMP/leaf.out"
EOF
chmod +x "$RP_TMP/fakebin/leaf"
auto() { env -u REX_BLOCK -u REX_BESIDE_MARKDOWN_VIEWER -u REX_BESIDE_MARKDOWN_APP \
    XDG_CONFIG_HOME="$RP_TMP/xdg" PATH="$RP_TMP/fakebin:$PATH" "$RP_REPO/bin/beside" "$@"; }
( unset LEAF_THEME; auto a.md ) || rp_fail "auto leaf failed"
[ "$(cat leaf.out)" = "theme=$(rp_leaf_theme) args=-w $RP_TMP/a.md" ] || rp_fail "auto leaf got: $(cat leaf.out)"
printf 'theme = "forest"\n' >"$RP_TMP/xdg/leaf/config.toml"
( unset LEAF_THEME; auto a.md ) || rp_fail "auto leaf with a config theme failed"
[ "$(cat leaf.out)" = "theme= args=-w $RP_TMP/a.md" ] || rp_fail "config theme was overridden: $(cat leaf.out)"
rm "$RP_TMP/xdg/leaf/config.toml"
( LEAF_THEME=forest auto a.md ) || rp_fail "auto leaf with LEAF_THEME failed"
[ "$(cat leaf.out)" = "theme=forest args=-w $RP_TMP/a.md" ] || rp_fail "LEAF_THEME was overridden: $(cat leaf.out)"

# A malformed array is an error, not a command named "[...".
err=$(out -v '["sh",' a.md 2>&1) && rp_fail "malformed JSON viewer ran"
printf '%s' "$err" | grep -q "viewer must be words or a JSON array of strings" || rp_fail "malformed message: $err"

# --edit runs the editor here, at the first target's line.
REX_BESIDE_EDITOR="sh $dump $RP_TMP/e.json" out --edit "a b.txt:4" c.txt || rp_fail "--edit outside Rex"
[ "$(jq -c . e.json)" = "$(jq -nc --arg a "$RP_TMP/a b.txt" --arg c "$RP_TMP/c.txt" '["+4",$a,$c]')" ] ||
    rp_fail "--edit outside Rex got $(jq -c . e.json)"
exit 0
