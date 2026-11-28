#!/bin/sh
# What is stated in more than one place agrees: the version, and the
# Markdown viewers tried in Lua and in bin/beside. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
v=$(rp_version)
[ "$(jq -r .version "$RP_REPO/.codex-plugin/plugin.json")" = "$v" ] || rp_fail "Codex manifest differs from $v"
grep -qx "version=$v" "$RP_REPO/bin/beside" || rp_fail "bin/beside differs from $v"
grep -qx "M.version = \"$v\"" "$RP_REPO/lua/rex-beside/core.lua" || rp_fail "lua/rex-beside/core.lua differs from $v"
grep -q "^## $v " "$RP_REPO/CHANGELOG.md" || rp_fail "CHANGELOG.md has no $v section"

lua_viewers=$(sed -n '/^local auto_viewers = {/,/^}/p' "$RP_REPO/lua/rex-beside/viewer.lua" |
    sed -n 's/^ *{ \(.*\) },$/\1/p' | tr -d '",' | paste -sd '|' -)
sh_viewers=$(sed -n 's/^ *for v in \(.*\); do$/\1/p' "$RP_REPO/bin/beside" |
    sed 's/" "/|/g; s/" /|/g; s/"//g')
[ -n "$lua_viewers" ] && [ "$lua_viewers" = "$sh_viewers" ] ||
    rp_fail "viewer lists differ: Lua '$lua_viewers', shell '$sh_viewers'"
exit 0
