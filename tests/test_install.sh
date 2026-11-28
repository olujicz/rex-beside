#!/bin/sh
# Tests for install.sh, against temporary directories only.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP/bin" "$RP_TMP/config"
printf 'rex.bind("ctrl+a", "x")\n' >"$RP_TMP/config/init.lua"
before=$(cksum <"$RP_TMP/config/init.lua")
inst() { HOME=$RP_TMP/home sh "$RP_REPO/install.sh" --prefix "$RP_TMP/bin" --config-dir "$RP_TMP/config" "$@"; }
points_into_repo() { [ -L "$1" ] && case $(readlink "$1") in "$RP_REPO"/*) true ;; *) false ;; esac; }

[ -x "$RP_REPO/install.sh" ] || rp_fail "install.sh is not executable"
out=$(inst) || rp_fail "install failed: $out"
points_into_repo "$RP_TMP/config/rex-pane.lua" || rp_fail "no Lua link"
points_into_repo "$RP_TMP/bin/rex-pane" || rp_fail "no rex-pane link"
printf '%s' "$out" | grep -qF "Add this line to $RP_TMP/config/init.lua: require(\"rex-pane\").setup{}" ||
    rp_fail "no require hint: $out"

# Idempotent.
inst >/dev/null || rp_fail "second install failed"

# init.lua untouched.
[ "$(cksum <"$RP_TMP/config/init.lua")" = "$before" ] || rp_fail "init.lua changed"

# Uninstall removes only our links.
inst --uninstall >/dev/null || rp_fail "uninstall failed"
for f in config/rex-pane.lua bin/rex-pane; do
    [ -e "$RP_TMP/$f" ] || [ -L "$RP_TMP/$f" ] && rp_fail "$f left after uninstall"
done
[ -f "$RP_TMP/config/init.lua" ] || rp_fail "uninstall removed init.lua"

# --bin-only links no Lua.
inst --bin-only >/dev/null || rp_fail "bin-only failed"
[ -e "$RP_TMP/config/rex-pane.lua" ] && rp_fail "bin-only linked the Lua module"
points_into_repo "$RP_TMP/bin/rex-pane" || rp_fail "bin-only did not link rex-pane"
inst --uninstall >/dev/null

# An existing regular file is never overwritten.
printf 'mine\n' >"$RP_TMP/bin/rex-pane"
err=$(inst 2>&1) && rp_fail "overwrote an existing file"
printf '%s' "$err" | grep -qF "$RP_TMP/bin/rex-pane" || rp_fail "refusal does not name the file: $err"
[ "$(cat "$RP_TMP/bin/rex-pane")" = mine ] || rp_fail "existing file changed"
rm "$RP_TMP/bin/rex-pane"

# --skills links into existing agent skill directories only.
mkdir -p "$RP_TMP/home/.claude/skills"
inst --skills >/dev/null || rp_fail "skills install failed"
points_into_repo "$RP_TMP/home/.claude/skills/rex-side-panes" || rp_fail "no Claude skill link"
[ -e "$RP_TMP/home/.codex" ] && rp_fail "created ~/.codex"
inst --uninstall --skills >/dev/null
[ -L "$RP_TMP/home/.claude/skills/rex-side-panes" ] && rp_fail "skill link left"

# Paths with spaces.
spaced="$RP_TMP/my bin"
HOME=$RP_TMP/home sh "$RP_REPO/install.sh" --bin-only --prefix "$spaced" >/dev/null || rp_fail "spaced prefix failed"
points_into_repo "$spaced/rex-pane" || rp_fail "no link in a spaced prefix"
printf 'mine\n' >"$spaced/rex-pane.tmp" && rm "$spaced/rex-pane" && mv "$spaced/rex-pane.tmp" "$spaced/rex-pane"
err=$(HOME=$RP_TMP/home sh "$RP_REPO/install.sh" --bin-only --prefix "$spaced" 2>&1) &&
    rp_fail "overwrote a file in a spaced prefix"
printf '%s' "$err" | grep -qF "$spaced/rex-pane" || rp_fail "spaced refusal: $err"
rm "$spaced/rex-pane"

# The leaf-pane link older versions made is removed; someone else's is kept.
ln -s "$RP_REPO/bin/leaf-pane" "$RP_TMP/bin/leaf-pane"
inst --bin-only >/dev/null || rp_fail "install with a legacy link failed"
[ -L "$RP_TMP/bin/leaf-pane" ] && rp_fail "legacy leaf-pane link left"
printf 'mine\n' >"$RP_TMP/bin/leaf-pane"
inst --bin-only >/dev/null || rp_fail "install with a foreign leaf-pane failed"
[ "$(cat "$RP_TMP/bin/leaf-pane")" = mine ] || rp_fail "foreign leaf-pane changed"
exit 0
