#!/bin/sh
# Every place that states rex-pane's version agrees. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
v=$(jq -r .version "$RP_REPO/.claude-plugin/plugin.json")
[ "$(jq -r .version "$RP_REPO/.codex-plugin/plugin.json")" = "$v" ] || rp_fail "Codex manifest differs from $v"
grep -qx "version=$v" "$RP_REPO/bin/rex-pane" || rp_fail "bin/rex-pane differs from $v"
grep -qx "M.version = \"$v\"" "$RP_REPO/lua/rex-pane.lua" || rp_fail "lua/rex-pane.lua differs from $v"
grep -q "^## $v " "$RP_REPO/CHANGELOG.md" || rp_fail "CHANGELOG.md has no $v section"
exit 0
