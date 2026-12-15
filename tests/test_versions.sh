#!/bin/sh
# The manifests are valid JSON and every place that states the version
# agrees. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
for f in .claude-plugin/plugin.json .claude-plugin/marketplace.json .codex-plugin/plugin.json .agents/plugins/marketplace.json .antigravity-plugin/plugin.json hooks.json; do
    jq -e . "$RP_REPO/$f" >/dev/null || rp_fail "$f is not valid JSON"
done
v=$(rp_version)
[ "$(jq -r .version "$RP_REPO/.codex-plugin/plugin.json")" = "$v" ] || rp_fail "Codex manifest differs from $v"
[ "$(jq -r .version "$RP_REPO/.antigravity-plugin/plugin.json")" = "$v" ] || rp_fail "Antigravity manifest differs from $v"
grep -qx "version=$v" "$RP_REPO/bin/beside" || rp_fail "bin/beside differs from $v"
grep -qx "M.version = \"$v\"" "$RP_REPO/lua/rex-beside/core.lua" || rp_fail "lua/rex-beside/core.lua differs from $v"
grep -q "^## $v " "$RP_REPO/CHANGELOG.md" || rp_fail "CHANGELOG.md has no $v section"
# Amber's ^0.N.P matches only 0.N.x, so an older range never gets $v.
minor=${v%.*}
for f in README.md docs/configuration.md; do
    grep -q "version = \"^$minor\." "$RP_REPO/$f" || rp_fail "$f's Amber version range doesn't match $v"
done
p=$(sed -n 's/^protocol=//p' "$RP_REPO/bin/beside")
grep -qx "M.protocol = $p" "$RP_REPO/lua/rex-beside/core.lua" || rp_fail "protocol differs between bin/beside and core.lua"

exit 0
