#!/bin/sh
# beside doctor outside a Rex pane, with rex faked by tests/rex_shim.sh: the
# line format, and doctor --fix adding the keys once. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP/home"
rp_shim
unset REX_BLOCK CLAUDE_CONFIG_DIR XDG_CONFIG_HOME CODEX_HOME
HOME=$RP_TMP/home REX_CONFIG=$RP_TMP/init.lua
export HOME REX_CONFIG
doctor() { "$RP_REPO/bin/beside" doctor "$@"; }

out=$(doctor) && rp_fail "doctor outside Rex passed"
bad=$(printf '%s\n' "$out" | grep -vE '^(ok   |FAIL |WARN |--   ) ')
[ -z "$bad" ] || rp_fail "lines in no known format: $bad"
printf '%s\n' "$out" | grep -q '^FAIL  not in a Rex pane.*; fix: ' || rp_fail "FAIL without a fix: $out"
printf '%s\n' "$out" | grep -q "^WARN  keys: none bound.*; fix: beside keys --install" || rp_fail "keys: $out"

out=$(doctor --fix)
printf '%s\n' "$out" | grep -qx "fixed added the rex-beside keys to $REX_CONFIG" || rp_fail "--fix: $out"
# As Rex would after the reload, the keymap now lists the bindings.
sed -n 's/^rex.bind("\([^"]*\)", "\([^"]*\)")$/\1 \2 - init.lua/p' "$REX_CONFIG" >>"$RP_KEYMAP"
sum=$(cksum <"$REX_CONFIG")
out=$(doctor --fix)
printf '%s\n' "$out" | grep -q '^fixed' && rp_fail "second --fix changed something: $out"
printf '%s\n' "$out" | grep -qx "ok    keys: 10 bound to beside's actions" || rp_fail "keys after --fix: $out"
[ "$(cksum <"$REX_CONFIG")" = "$sum" ] || rp_fail "second --fix changed the config"

# The Codex hook is looked for in $CODEX_HOME, where install.sh puts it.
mkdir -p "$HOME/.agents/skills" "$RP_TMP/codex"
ln -s "$RP_REPO/skills/rex-beside" "$HOME/.agents/skills/rex-beside"
printf '{"hooks":{"SessionStart":[{"hooks":[{"command":"/x/hooks/session-start.sh"}]}]}}' >"$RP_TMP/codex/hooks.json"
out=$(CODEX_HOME=$RP_TMP/codex doctor)
printf '%s\n' "$out" | grep -qx "ok    session-start hook in $RP_TMP/codex/hooks.json" || rp_fail "CODEX_HOME hook: $out"
# ~/.agents without Codex: install.sh adds no hook, so none is missing.
out=$(CODEX_HOME=$RP_TMP/no-codex doctor)
printf '%s\n' "$out" | grep -q "no-codex" && rp_fail "hook checked without Codex: $out"

# Antigravity (~/.gemini/config): skill, plugin and session-start hook.
mkdir -p "$HOME/.gemini/config/skills" "$HOME/.gemini/config/plugins/rex-beside/skills/rex-beside"
ln -s "$RP_REPO/skills/rex-beside" "$HOME/.gemini/config/skills/rex-beside"
: >"$HOME/.gemini/config/plugins/rex-beside/skills/rex-beside/SKILL.md"
printf '{"rex-beside":{"SessionStart":[{"type":"command","command":"/x/hooks/session-start.sh --agy"}]}}' \
    >"$HOME/.gemini/config/hooks.json"
out=$(CODEX_HOME=$RP_TMP/codex doctor)
printf '%s\n' "$out" | grep -q "$HOME/.gemini/config/skills" || rp_fail "agy skill not reported: $out"
printf '%s\n' "$out" | grep -q "$HOME/.gemini/config/plugins" || rp_fail "agy plugin not reported: $out"
printf '%s\n' "$out" | grep -qx "ok    session-start hook in $HOME/.gemini/config/hooks.json" || rp_fail "agy hook: $out"

# leaf's own skills and plan-review hooks (leaf agent setup), when there.
printf '%s\n' "$out" | grep -q "leaf's" && rp_fail "leaf reported without its skills: $out"
for s in leaf-review leaf-plan; do
    mkdir -p "$HOME/.claude/skills/$s" && : >"$HOME/.claude/skills/$s/SKILL.md"
done
printf '{"hooks":{"PermissionRequest":[{"matcher":"ExitPlanMode","hooks":[{"command":"leaf hook claude # leaf-margin"}]}]}}' \
    >"$HOME/.claude/settings.json"
printf '{"hooks":{"Stop":[{"hooks":[{"command":"leaf hook codex # leaf-margin"}]}]}}' >"$RP_TMP/codex/hooks.json"
out=$(CODEX_HOME=$RP_TMP/codex doctor)
printf '%s\n' "$out" | grep -qx "ok    leaf's agent skills in $HOME/.claude/skills (leaf-plan leaf-review); .*" ||
    rp_fail "leaf skills: $out"
printf '%s\n' "$out" |
    grep -qx "ok    leaf's plan-review hooks in $HOME/.claude/settings.json, $RP_TMP/codex/hooks.json; .*" ||
    rp_fail "leaf hooks: $out"
exit 0
