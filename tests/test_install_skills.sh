#!/bin/sh
# Tests for install-skills.sh, against temporary directories only.
# Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
H=$RP_TMP/home
mkdir -p "$H"
inst() { env -u CLAUDE_CONFIG_DIR -u CODEX_HOME HOME="$H" sh "$RP_REPO/install-skills.sh" "$@"; }
skill=rex-beside

[ -x "$RP_REPO/install-skills.sh" ] || rp_fail "install-skills.sh is not executable"
for f in .claude-plugin/plugin.json .claude-plugin/marketplace.json .codex-plugin/plugin.json .agents/plugins/marketplace.json; do
    jq -e . "$RP_REPO/$f" >/dev/null || rp_fail "$f is not valid JSON"
done

# No agent folders: refuses and says what to pass.
err=$(inst 2>&1) && rp_fail "installed with no agent folders"
printf '%s' "$err" | grep -qF -- "--agent" || rp_fail "no hint: $err"

# Detects ~/.claude and ~/.codex and links into each.
mkdir -p "$H/.claude" "$H/.codex"
inst >/dev/null || rp_fail "install failed"
points_into_repo "$H/.claude/skills/$skill" || rp_fail "no Claude link"
points_into_repo "$H/.agents/skills/$skill" || rp_fail "no Codex link"
inst >/dev/null || rp_fail "second install failed"
inst --uninstall >/dev/null || rp_fail "uninstall failed"
[ -L "$H/.claude/skills/$skill" ] && rp_fail "Claude link left"
[ -L "$H/.agents/skills/$skill" ] && rp_fail "Codex link left"
rm -rf "$H/.claude" "$H/.codex" "$H/.agents"

# --agent creates the folder; only that agent is installed.
inst --agent codex >/dev/null || rp_fail "--agent codex failed"
points_into_repo "$H/.agents/skills/$skill" || rp_fail "--agent codex did not link"
[ -e "$H/.claude" ] && rp_fail "--agent codex touched ~/.claude"
inst --uninstall --agent codex >/dev/null

# CLAUDE_CONFIG_DIR is honoured.
HOME=$H CLAUDE_CONFIG_DIR=$RP_TMP/cc sh "$RP_REPO/install-skills.sh" --agent claude >/dev/null || rp_fail "CLAUDE_CONFIG_DIR failed"
points_into_repo "$RP_TMP/cc/skills/$skill" || rp_fail "CLAUDE_CONFIG_DIR ignored"

# --dir with --copy copies and marks the copy.
proj="$RP_TMP/my project/.agents/skills"
inst --dir "$proj" --copy >/dev/null || rp_fail "--dir --copy failed"
[ -f "$proj/$skill/SKILL.md" ] && [ ! -L "$proj/$skill" ] || rp_fail "no copy in --dir"
cmp -s "$proj/$skill/SKILL.md" "$RP_REPO/skills/$skill/SKILL.md" || rp_fail "copy differs"
inst --dir "$proj" --copy >/dev/null || rp_fail "copy over own copy failed"
inst --dir "$proj" --uninstall >/dev/null
[ -e "$proj/$skill" ] && rp_fail "copy left after uninstall"

# Someone else's skill with the same name is never replaced or removed.
mkdir -p "$proj/$skill" && printf 'mine\n' >"$proj/$skill/SKILL.md"
err=$(inst --dir "$proj" 2>&1) && rp_fail "replaced a foreign skill"
printf '%s' "$err" | grep -qF "$proj/$skill" || rp_fail "refusal does not name the folder: $err"
inst --dir "$proj" --uninstall >/dev/null
[ "$(cat "$proj/$skill/SKILL.md")" = mine ] || rp_fail "uninstall removed a foreign skill"
rm -rf "${proj:?}/$skill"

# Uninstall also clears the old ~/.codex/skills link from earlier versions.
mkdir -p "$H/.codex/skills" && ln -s "$RP_REPO/skills/$skill" "$H/.codex/skills/$skill"
inst --uninstall >/dev/null
[ -L "$H/.codex/skills/$skill" ] && rp_fail "legacy Codex link left"

# Installing removes the skill's link from before the rename to rex-beside.
mkdir -p "$H/.claude/skills" && ln -s "$RP_REPO/skills/rex-side-panes" "$H/.claude/skills/rex-side-panes"
inst --agent claude >/dev/null || rp_fail "install with the old skill link failed"
[ -L "$H/.claude/skills/rex-side-panes" ] && rp_fail "old rex-side-panes link left"
points_into_repo "$H/.claude/skills/$skill" || rp_fail "no rex-beside skill after replacing the old one"
inst --uninstall --agent claude >/dev/null

# Without a checkout (curl | sh) it downloads and copies.
mkdir -p "$RP_TMP/mirror/rex-beside-main" "$RP_TMP/elsewhere"
cp -R "$RP_REPO/skills" "$RP_TMP/mirror/rex-beside-main/"
tar -czf "$RP_TMP/src.tar.gz" -C "$RP_TMP/mirror" rex-beside-main
(cd "$RP_TMP/elsewhere" && env -u CLAUDE_CONFIG_DIR HOME="$H" REX_BESIDE_TARBALL="$RP_TMP/src.tar.gz" \
    sh -s -- --agent claude <"$RP_REPO/install-skills.sh" >/dev/null) || rp_fail "piped install failed"
t=$H/.claude/skills/$skill
[ -f "$t/SKILL.md" ] && [ ! -L "$t" ] || rp_fail "piped install did not copy"
(cd "$RP_TMP/elsewhere" && env -u CLAUDE_CONFIG_DIR HOME="$H" sh -s -- --uninstall <"$RP_REPO/install-skills.sh" >/dev/null)
[ -e "$t" ] && rp_fail "piped uninstall left the copy"

# install.sh --skills delegates here.
mkdir -p "$H/.claude"
HOME=$H sh "$RP_REPO/install.sh" --bin-only --prefix "$RP_TMP/bin" --skills >/dev/null || rp_fail "install.sh --skills failed"
points_into_repo "$H/.claude/skills/$skill" || rp_fail "install.sh --skills did not link"
exit 0
