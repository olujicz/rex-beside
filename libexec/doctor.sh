#!/bin/sh
# Sourced by bin/beside: beside doctor [--fix]. It checks here what needs no
# Rex server (rex itself, the pane, the agent skill and session-start
# hooks, the keys, jq), so the report still helps outside a pane, and gets
# the module's own lines from the beside_doctor action. Expects $fix, and
# bin/beside's version, protocol and rex_call.

# shellcheck disable=SC2154 # lib, version and protocol come from bin/beside
# shellcheck source=libexec/keys.sh
. "$lib/keys.sh"

problems=0
# check ok|WARN|FAIL|-- TEXT: one line. A WARN or FAIL ends with its
# fix; -- is a check that can't run here.
check() {
    printf '%-5s %s\n' "$1" "$2"
    [ "$1" != FAIL ] || problems=$((problems + 1))
}
check ok "rex-beside $version ($0)"
if ! command -v rex >/dev/null 2>&1; then
    check FAIL "rex is not on PATH; fix: install Rex, or put its folder on PATH"
    exit 1
fi
check ok "$(rex version 2>/dev/null | sed -n 1p) ($(command -v rex)); rex-beside needs 0.1.0-preview.25 or later"
pane_only="module, viewers, editor and state file: checked only in a Rex pane"
if [ -z "${REX_BLOCK:-}" ]; then
    check FAIL "not in a Rex pane (REX_BLOCK is empty), so rex-beside runs commands here instead; fix: run beside doctor in a Rex pane"
    check -- "$pane_only"
elif ! rex block inspect "$REX_BLOCK" >/dev/null 2>&1; then
    check FAIL "REX_BLOCK names a pane Rex doesn't know: $REX_BLOCK; fix: run beside doctor in a pane of this Rex server"
    check -- "$pane_only"
else
    check ok "in Rex pane $REX_BLOCK"
    set -- search_path="$PATH"
    [ -z "${VISUAL:-}" ] || set -- "$@" visual="$VISUAL"
    [ -z "${EDITOR:-}" ] || set -- "$@" editor="$EDITOR"
    # The module's own lines: its version, viewers, editor, review
    # tool, features, state file, setup{} options and Atuin. The
    # first line is how many of them FAIL.
    if report=$(rex_call beside_doctor failed report -- "$@" script_version="$version" script_protocol="$protocol" 2>/dev/null); then
        problems=$((problems + $(printf '%s\n' "$report" | sed -n 1p)))
        printf '%s\n' "$report" | sed 1d
    elif module=$(rex_call beside_info version -- "$@" 2>/dev/null); then
        # A module from before beside_doctor can only say which it is.
        if [ "$module" != "$version" ]; then
            check WARN "module $module loaded in Rex, but this command is $version; fix: rex config reload"
        else
            check WARN "module $module loaded in Rex is older than this command; fix: rex config reload"
        fi
    else
        # Again for its error: its last line on stderr.
        check FAIL "$(rex_call beside_info -- "$@" 2>&1 >/dev/null | sed -n '$s/^beside: //p')"
    fi
fi
skills=''
claude=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
for d in "$claude/skills" "$HOME/.agents/skills" "$HOME/.gemini/config/skills"; do
    [ -e "$d/rex-beside/SKILL.md" ] && skills="${skills:+$skills, }$d"
done
# Plugin installs keep their own copy somewhere under plugins/.
for d in "$claude/plugins" "$HOME/.codex/plugins" "$HOME/.gemini/config/plugins"; do
    [ -d "$d" ] && [ -n "$(find "$d" -path '*/skills/rex-beside/SKILL.md' 2>/dev/null | sed -n 1p)" ] &&
        skills="${skills:+$skills, }$d"
done
if [ -n "$skills" ]; then
    check ok "agent skill in $skills"
else
    check WARN "agent skill not found in $claude, ~/.agents/skills or ~/.gemini/config (optional; see docs/agents.md)"
fi

# leaf's own agent integration (leaf agent setup): its skills and its
# plan-review hooks. Not a problem; the skill says which to use.
leaf_skills=''
for d in "$claude/skills" "$HOME/.agents/skills" "$HOME/.cursor/skills" "$HOME/.gemini/config/skills"; do
    found=''
    for s in leaf leaf-config leaf-design leaf-plan leaf-review leaf-sim; do
        [ -e "$d/$s/SKILL.md" ] && found="${found:+$found }$s"
    done
    [ -z "$found" ] || leaf_skills="${leaf_skills:+$leaf_skills; }$d ($found)"
done
[ -z "$leaf_skills" ] ||
    check ok "leaf's agent skills in $leaf_skills; beside review is used in place of leaf-review"
leaf_hooks=''
for hf in "$claude/settings.json" "${CODEX_HOME:-$HOME/.codex}/hooks.json" \
    "$HOME/.gemini/config/hooks.json" "$HOME/.grok/hooks/leaf-margin.json" \
    "$HOME/.cursor/hooks.json" "$HOME/.pi/agent/extensions/leaf-margin.ts"; do
    grep -qs 'leaf-margin' "$hf" && leaf_hooks="${leaf_hooks:+$leaf_hooks, }$hf"
done
[ -z "$leaf_hooks" ] ||
    check ok "leaf's plan-review hooks in $leaf_hooks; plans leave plan mode through leaf plan, in a pane beside doesn't track"

# Keys: bound when Rex's keymap names beside's actions.
keys_cfg=$(keys_config)
keys_in=$(keys_state "$keys_cfg" 2>/dev/null) || keys_in=unreadable
keymap=$(rex keymap 2>/dev/null)
bound=$(printf '%s\n' "$keymap" | grep -cE '[[:space:]]beside_[a-z_]+([[:space:]]|$)')
if [ -z "$keymap" ]; then
    check -- "keys: rex keymap printed nothing (is the Rex server running?)"
elif [ "$bound" != 0 ]; then
    check ok "keys: $bound bound to beside's actions"
elif [ -n "$fix" ] && { [ "$keys_in" = none ] || [ "$keys_in" = block ]; }; then
    kf_how=keys_install
    [ "$keys_in" = none ] || kf_how=keys_reload
    if kf_out=$($kf_how 2>&1); then
        printf '%s\n' "$kf_out" | sed 's/^/fixed /'
    else
        check WARN "keys: $kf_out"
    fi
else
    case $keys_in in
        none) check WARN "keys: none bound to beside's actions; fix: beside keys --install" ;;
        block) check WARN "keys: in $keys_cfg but not loaded; fix: rex config reload" ;;
        broken) check WARN "keys: broken rex-beside keys block in $keys_cfg; fix: mend its markers by hand" ;;
        *) check WARN "keys: can't read $keys_cfg; fix: make it readable" ;;
    esac
fi
if command -v jq >/dev/null 2>&1; then
    check ok "jq: $(command -v jq)"
else
    check WARN "jq not found (install.sh --skills needs it to add the session-start hook); fix: install jq"
fi
# The session-start hook, where install.sh linked the skill (a
# plugin brings its own) and the agent is installed: ~/.agents may be
# there without Codex, and install.sh adds no hook then.
for hf in "$claude/skills|$claude/settings.json" \
    "$HOME/.agents/skills|${CODEX_HOME:-$HOME/.codex}/hooks.json" \
    "$HOME/.gemini/config/skills|$HOME/.gemini/config/hooks.json"; do
    [ -L "${hf%%|*}/rex-beside" ] || continue
    [ -d "$(dirname "${hf#*|}")" ] || continue
    if grep -qs 'hooks/session-start\.sh' "${hf#*|}"; then
        check ok "session-start hook in ${hf#*|}"
    else
        check WARN "session-start hook missing from ${hf#*|}; fix: install.sh --skills"
    fi
done
[ $problems -eq 0 ]
exit
