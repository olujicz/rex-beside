#!/bin/sh
# The Claude Code plugin's SessionStart hook: in a Rex pane with beside on
# PATH it tells the agent to show things beside the user; anywhere else it
# prints nothing. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
hook=$RP_REPO/hooks/session-start.sh
[ -x "$hook" ] || rp_fail "hooks/session-start.sh is missing or not executable"
jq -e '.hooks.SessionStart[0].hooks[0].command | contains("${CLAUDE_PLUGIN_ROOT}/hooks/session-start.sh")' \
    "$RP_REPO/hooks/hooks.json" >/dev/null || rp_fail "hooks/hooks.json doesn't run the hook"
jq -e '.["rex-beside"].SessionStart[0].command == "./hooks/session-start.sh --agy"' \
    "$RP_REPO/hooks.json" >/dev/null || rp_fail "hooks.json doesn't run the agy hook"

jq -e '.hooks.UserPromptSubmit[0].hooks[0].command | contains("/hooks/turn-start.sh")' \
    "$RP_REPO/hooks/hooks.json" >/dev/null || rp_fail "hooks/hooks.json doesn't run the turn hook"
# Only Claude Code's manifest names the wake hook: Codex reads hooks.json
# too, and would run a Stop hook in the foreground.
jq -e '[.hooks.Stop, .hooks.StopFailure] | all(.[0].hooks[0] | .asyncRewake and (.command | contains("/hooks/wake.sh")))' \
    "$RP_REPO/hooks/wake.json" >/dev/null || rp_fail "hooks/wake.json doesn't run the wake hook"
[ "$(jq -r .hooks "$RP_REPO/.claude-plugin/plugin.json")" = ./hooks/wake.json ] || rp_fail "the plugin doesn't name wake.json"
jq -e '.hooks | has("Stop") | not' "$RP_REPO/hooks/hooks.json" >/dev/null || rp_fail "a Stop hook in hooks.json"

# A PATH with beside, and one without it (sh's own tools only).
mkdir -p "$RP_TMP/withbin"
ln -sf "$RP_REPO/bin/beside" "$RP_TMP/withbin/beside"
base=/usr/bin:/bin

out=$(env -u REX_BLOCK PATH="$RP_TMP/withbin:$base" "$hook") || rp_fail "hook failed outside Rex"
[ -z "$out" ] || rp_fail "hook printed outside Rex: $out"
out=$(REX_BLOCK=block:test PATH="$base" "$hook") || rp_fail "hook failed without beside"
[ -z "$out" ] || rp_fail "hook printed without beside: $out"
out=$(REX_BLOCK=block:test PATH="$RP_TMP/withbin:$base" "$hook") || rp_fail "hook failed in Rex"
case $out in *diff*"rex-beside skill"*) ;; *) rp_fail "hook output in Rex: $out" ;; esac
case $out in *"production"*"beside cowork"*) ;; *) rp_fail "hook doesn't mention the shared shell: $out" ;; esac

# With --agy, the hook outputs valid protojson for Antigravity's SessionStart.
out=$(env -u REX_BLOCK PATH="$RP_TMP/withbin:$base" "$hook" --agy) || rp_fail "agy hook failed outside Rex"
[ "$out" = "{}" ] || rp_fail "agy hook outside Rex: $out"
out=$(REX_BLOCK=block:test PATH="$base" "$hook" --agy) || rp_fail "agy hook failed without beside"
[ "$out" = "{}" ] || rp_fail "agy hook without beside: $out"
out=$(REX_BLOCK=block:test PATH="$RP_TMP/withbin:$base" "$hook" --agy) || rp_fail "agy hook failed in Rex"
msg=$(printf '%s\n' "$out" | jq -er '.injectSteps[0].systemMessage.systemMessage') || rp_fail "agy hook invalid JSON: $out"
case $msg in *diff*"beside cowork"*"rex-beside skill"*) ;; *) rp_fail "agy hook message: $msg" ;; esac

# Multiline features output with quotes and backslashes stays valid JSON.
mkdir -p "$RP_TMP/stubbin"
cat >"$RP_TMP/stubbin/beside" <<'EOF'
#!/bin/sh
printf 'output\ton\nplans\toff "quoted" \\path\n'
EOF
chmod +x "$RP_TMP/stubbin/beside"
out=$(REX_BLOCK=block:test PATH="$RP_TMP/stubbin:$base" "$hook" --agy) || rp_fail "agy hook with features failed"
msg=$(printf '%s\n' "$out" | jq -er '.injectSteps[0].systemMessage.systemMessage') || rp_fail "agy hook features invalid JSON: $out"
case $msg in *'plans	off "quoted" \path'*) ;; *) rp_fail "agy hook features escaping: $msg" ;; esac

exit 0
