#!/bin/sh
# Tests for install.sh, against temporary directories only. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP/bin" "$RP_TMP/config"
printf 'rex.bind("ctrl+a", "x")\n' >"$RP_TMP/config/init.lua"
before=$(cksum <"$RP_TMP/config/init.lua")
# The user's own CLAUDE_CONFIG_DIR must never reach a test install.
inst() { env -u CLAUDE_CONFIG_DIR HOME="$RP_TMP/home" sh "$RP_REPO/install.sh" --prefix "$RP_TMP/bin" --config-dir "$RP_TMP/config" "$@"; }

[ -x "$RP_REPO/install.sh" ] || rp_fail "install.sh is not executable"
out=$(inst) || rp_fail "install failed: $out"
points_into_repo "$RP_TMP/config/rex-beside" || rp_fail "no Lua module link"
[ -f "$RP_TMP/config/rex-beside/init.lua" ] || rp_fail "the module link does not reach init.lua"
points_into_repo "$RP_TMP/bin/beside" || rp_fail "no rex-beside link"
printf '%s' "$out" | grep -qF "Add this line to $RP_TMP/config/init.lua: require(\"rex-beside\").setup{}" ||
    rp_fail "no require hint: $out"

# Idempotent.
inst >/dev/null || rp_fail "second install failed"

# init.lua untouched.
[ "$(cksum <"$RP_TMP/config/init.lua")" = "$before" ] || rp_fail "init.lua changed"

# Uninstall removes only our links.
inst --uninstall >/dev/null || rp_fail "uninstall failed"
for f in config/rex-beside bin/beside; do
    [ -e "$RP_TMP/$f" ] || [ -L "$RP_TMP/$f" ] && rp_fail "$f left after uninstall"
done
[ -f "$RP_TMP/config/init.lua" ] || rp_fail "uninstall removed init.lua"

# --bin-only links no Lua.
inst --bin-only >/dev/null || rp_fail "bin-only failed"
[ -e "$RP_TMP/config/rex-beside" ] && rp_fail "bin-only linked the Lua module"
points_into_repo "$RP_TMP/bin/beside" || rp_fail "bin-only did not link rex-beside"
inst --uninstall >/dev/null

# An existing regular file is never overwritten.
printf 'mine\n' >"$RP_TMP/bin/beside"
err=$(inst 2>&1) && rp_fail "overwrote an existing file"
printf '%s' "$err" | grep -qF "$RP_TMP/bin/beside" || rp_fail "refusal does not name the file: $err"
[ "$(cat "$RP_TMP/bin/beside")" = mine ] || rp_fail "existing file changed"
rm "$RP_TMP/bin/beside"

# --skills links the skill for the agents installed here, and only those.
err=$(env -u CLAUDE_CONFIG_DIR HOME="$RP_TMP/home" sh "$RP_REPO/install.sh" --bin-only --prefix "$RP_TMP/bin" --skills)
printf '%s' "$err" | grep -q "found neither" || rp_fail "no note without agents: $err"
inst_skills() { env -u CLAUDE_CONFIG_DIR HOME="$RP_TMP/home" sh "$RP_REPO/install.sh" --bin-only --prefix "$RP_TMP/bin" --skills "$@"; }
mkdir -p "$RP_TMP/home/.claude"
inst_skills >/dev/null || rp_fail "skills install failed"
points_into_repo "$RP_TMP/home/.claude/skills/rex-beside" || rp_fail "no Claude skill link"
[ -e "$RP_TMP/home/.agents" ] && rp_fail "created ~/.agents without Codex"
mkdir -p "$RP_TMP/home/.codex"
inst_skills >/dev/null || rp_fail "skills install with Codex failed"
points_into_repo "$RP_TMP/home/.agents/skills/rex-beside" || rp_fail "no Codex skill link"
inst_skills --uninstall >/dev/null
[ -L "$RP_TMP/home/.claude/skills/rex-beside" ] && rp_fail "Claude skill link left"
[ -L "$RP_TMP/home/.agents/skills/rex-beside" ] && rp_fail "Codex skill link left"
# A plain --uninstall removes the skill links too.
inst_skills >/dev/null || rp_fail "skills reinstall failed"
env -u CLAUDE_CONFIG_DIR HOME="$RP_TMP/home" sh "$RP_REPO/install.sh" --bin-only --prefix "$RP_TMP/bin" --uninstall >/dev/null
[ -L "$RP_TMP/home/.claude/skills/rex-beside" ] && rp_fail "plain uninstall left the skill link"
# Someone else's skill with the same name is never replaced.
mkdir -p "$RP_TMP/home/.claude/skills/rex-beside"
err=$(inst_skills 2>&1) && rp_fail "replaced a foreign skill"
printf '%s' "$err" | grep -qF "skills/rex-beside" || rp_fail "refusal does not name the skill: $err"
rm -rf "$RP_TMP/home/.claude" "$RP_TMP/home/.codex"

# Uninstall leaves a link that points elsewhere alone.
ln -s /usr/bin/true "$RP_TMP/bin/beside"
inst --uninstall >/dev/null
[ "$(readlink "$RP_TMP/bin/beside")" = /usr/bin/true ] || rp_fail "uninstall removed a foreign link"
rm "$RP_TMP/bin/beside"

# A link it can't make fails the install.
mkdir -p "$RP_TMP/ro" && chmod 555 "$RP_TMP/ro"
if ! touch "$RP_TMP/ro/x" 2>/dev/null; then
    err=$(HOME=$RP_TMP/home sh "$RP_REPO/install.sh" --bin-only --prefix "$RP_TMP/ro" 2>&1) &&
        rp_fail "install into a read-only folder succeeded: $err"
    printf '%s' "$err" | grep -q "couldn't link" || rp_fail "no link failure message: $err"
    printf '%s' "$err" | grep -q "^linked" && rp_fail "claimed it linked: $err"
fi
chmod 755 "$RP_TMP/ro"

# Paths with spaces.
spaced="$RP_TMP/my bin"
HOME=$RP_TMP/home sh "$RP_REPO/install.sh" --bin-only --prefix "$spaced" >/dev/null || rp_fail "spaced prefix failed"
points_into_repo "$spaced/beside" || rp_fail "no link in a spaced prefix"
printf 'mine\n' >"$spaced/beside.tmp" && rm "$spaced/beside" && mv "$spaced/beside.tmp" "$spaced/beside"
err=$(HOME=$RP_TMP/home sh "$RP_REPO/install.sh" --bin-only --prefix "$spaced" 2>&1) &&
    rp_fail "overwrote a file in a spaced prefix"
printf '%s' "$err" | grep -qF "$spaced/beside" || rp_fail "spaced refusal: $err"
rm "$spaced/beside"

exit 0
