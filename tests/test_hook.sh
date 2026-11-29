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
case $out in *"production"*"beside --cowork"*) ;; *) rp_fail "hook doesn't mention the shared shell: $out" ;; esac

exit 0
