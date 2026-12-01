#!/bin/sh
# Tests for install.sh, against temporary directories only. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP/bin" "$RP_TMP/config"
printf 'rex.bind("ctrl+a", "x")\n' >"$RP_TMP/config/init.lua"
before=$(cksum <"$RP_TMP/config/init.lua")
# The user's own CLAUDE_CONFIG_DIR and CODEX_HOME must never reach a test
# install.
unset CODEX_HOME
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

# Uninstall takes out the keys block and says to remove the setup line,
# which would fail once the module is gone. The rest of init.lua stays.
rp_shim
inst >/dev/null
printf 'require("rex-beside").setup{}\n' >>"$RP_TMP/config/init.lua"
REX_CONFIG=$RP_TMP/config/init.lua "$RP_REPO/bin/beside" keys --install >/dev/null || rp_fail "keys install"
out=$(inst --uninstall) || rp_fail "uninstall with keys failed: $out"
grep -q 'rex-beside keys' "$RP_TMP/config/init.lua" && rp_fail "keys block left after uninstall"
grep -qx 'rex.bind("ctrl+a", "x")' "$RP_TMP/config/init.lua" || rp_fail "uninstall changed the user's lines"
printf '%s' "$out" | grep -qF 'Remove require("rex-beside").setup{}' || rp_fail "no setup hint: $out"
printf 'rex.bind("ctrl+a", "x")\n' >"$RP_TMP/config/init.lua"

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

# --skills adds Claude Code's session-start hook to settings.json once,
# keeps everything else there, and --uninstall takes out only that hook.
settings=$RP_TMP/home/.claude/settings.json
hook=$RP_REPO/hooks/session-start.sh
ours() { jq --arg h "$hook" '[.hooks.SessionStart[]?.hooks[]? | select((.command | ltrimstr("\"") | rtrimstr("\"")) == $h)] | length' "$settings"; }
rm -f "$settings"
out=$(inst_skills) || rp_fail "skills install without settings.json failed: $out"
[ "$(ours)" = 1 ] || rp_fail "no hook in a new settings.json: $(cat "$settings")"
printf '%s' "$out" | grep -qF "added the session-start hook to $settings" || rp_fail "no hook message: $out"
inst_skills >/dev/null || rp_fail "second skills install failed"
[ "$(ours)" = 1 ] || rp_fail "hook added twice"
inst_skills --uninstall >/dev/null || rp_fail "uninstall with the hook failed"
[ "$(ours)" = 0 ] || rp_fail "uninstall left the hook"
# Other settings and hooks stay, and a hook added by hand with a bare path
# counts as this one.
cat >"$settings" <<EOF
{"model":"x","hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"other"}]},{"hooks":[{"type":"command","command":"$hook"}]}],"Stop":[{"hooks":[{"type":"command","command":"s"}]}]}}
EOF
keep=$(jq -S '.model, .hooks.Stop, .hooks.SessionStart[0]' "$settings")
inst_skills >/dev/null || rp_fail "skills install over existing settings failed"
[ "$(ours)" = 1 ] || rp_fail "hook added beside one added by hand"
[ "$(jq -S '.model, .hooks.Stop, .hooks.SessionStart[0]' "$settings")" = "$keep" ] || rp_fail "install changed other settings"
inst_skills --uninstall >/dev/null
[ "$(ours)" = 0 ] || rp_fail "uninstall left the hand-added hook"
[ "$(jq -S '.model, .hooks.Stop, .hooks.SessionStart[0]' "$settings")" = "$keep" ] || rp_fail "uninstall changed other settings"
[ "$(jq '.hooks.SessionStart | length' "$settings")" = 1 ] || rp_fail "uninstall left an empty hook group"
# A settings.json that is a link (dotfiles) stays a link.
mv "$settings" "$RP_TMP/real-settings.json" && ln -s "$RP_TMP/real-settings.json" "$settings"
inst_skills >/dev/null || rp_fail "skills install through a settings link failed"
[ -L "$settings" ] || rp_fail "settings.json link replaced by a file"
[ "$(ours)" = 1 ] || rp_fail "no hook through the settings link"
inst_skills --uninstall >/dev/null
rm "$settings"
# Settings that aren't JSON are left alone, and the install says so.
printf '{ broken\n' >"$settings"
err=$(inst_skills 2>&1) && rp_fail "install over broken settings.json succeeded"
printf '%s' "$err" | grep -qF "$settings isn't valid JSON" || rp_fail "broken settings message: $err"
[ "$(cat "$settings")" = "{ broken" ] || rp_fail "broken settings.json changed"
inst_skills --uninstall >/dev/null 2>&1
rm -f "$settings"

# With Codex, --skills adds the same hook to its hooks.json, once, and
# --uninstall takes it out; without Codex there is no hooks.json.
codex_hooks=$RP_TMP/home/.codex/hooks.json
rm -rf "$RP_TMP/home/.codex"
inst_skills >/dev/null || rp_fail "skills install without Codex failed"
[ -e "$codex_hooks" ] && rp_fail "wrote a Codex hooks.json without Codex"
mkdir -p "$RP_TMP/home/.codex"
out=$(inst_skills) || rp_fail "skills install with Codex failed: $out"
[ "$(settings=$codex_hooks ours)" = 1 ] || rp_fail "no hook in Codex hooks.json: $(cat "$codex_hooks")"
printf '%s' "$out" | grep -qF "added the session-start hook to $codex_hooks" || rp_fail "no Codex hook message: $out"
inst_skills >/dev/null
[ "$(settings=$codex_hooks ours)" = 1 ] || rp_fail "Codex hook added twice"
[ "$(ours)" = 1 ] || rp_fail "Claude hook missing beside the Codex one"
inst_skills --uninstall >/dev/null || rp_fail "uninstall with the Codex hook failed"
[ "$(settings=$codex_hooks ours)" = 0 ] || rp_fail "uninstall left the Codex hook"
rm -f "$settings" "$codex_hooks"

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

# leaf notes: none, leaf-markdown-viewer, the reader without and with its
# Rex plugin. A fake leaf on PATH answers --help.
fake_leaf() { # fake_leaf USAGE
    printf '#!/bin/sh\necho "%s"\n' "$1" >"$RP_TMP/leafbin/leaf"
    chmod +x "$RP_TMP/leafbin/leaf"
}
inst_leaf() { PATH="$RP_TMP/leafbin:/usr/bin:/bin" inst; }
leaf_lines() { printf '%s\n' "$1" | grep -E '^Note:.*(leaf reader|leaf rex install|leaf-markdown-viewer)'; }
mkdir -p "$RP_TMP/leafbin"
out=$(inst_leaf) || rp_fail "install without leaf failed: $out"
leaf_lines "$out" | grep -qF "brew install deepanshumishraa/tap/leaf" || rp_fail "no install note without leaf: $out"
fake_leaf "Usage:  leaf [OPTIONS] [file.md|directory|keyword]"
out=$(inst_leaf)
leaf_lines "$out" | grep -qF "is leaf-markdown-viewer" || rp_fail "no swap note for leaf-markdown-viewer: $out"
fake_leaf "Usage: leaf [open] [file.pdf | file.md]"
out=$(inst_leaf)
leaf_lines "$out" | grep -qF "leaf rex install" || rp_fail "no leaf rex install note: $out"
leaf_lines "$out" | grep -q brew && rp_fail "brew note with the reader installed: $out"
printf -- '-- >>> leaf >>>\n' >>"$RP_TMP/config/init.lua"
out=$(inst_leaf)
[ -z "$(leaf_lines "$out")" ] || rp_fail "leaf note with the plugin installed: $out"
out=$(PATH="$RP_TMP/leafbin:/usr/bin:/bin" inst --bin-only)
[ -z "$(leaf_lines "$out")" ] || rp_fail "leaf note with --bin-only: $out"
inst --uninstall >/dev/null
rm -rf "$RP_TMP/leafbin"
printf 'rex.bind("ctrl+a", "x")\n' >"$RP_TMP/config/init.lua"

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
