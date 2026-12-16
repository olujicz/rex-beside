#!/bin/sh
# beside keys --install and --uninstall on a temporary Rex config, with rex
# faked by tests/rex_shim.sh. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP"
rp_shim
REX_CONFIG=$RP_TMP/init.lua
export REX_CONFIG
keys() { "$RP_REPO/bin/beside" keys "$@"; }
blocks() { grep -c 'rex-beside keys >>>' "$REX_CONFIG"; }

# Install appends once, keeps the lines, reloads; uninstall restores them.
printf 'rex.bind("ctrl+a", "x")' >"$REX_CONFIG"
keys --install | grep -q "^added the rex-beside keys to $REX_CONFIG" || rp_fail "install"
grep -qx 'config reload' "$RP_SHIM_LOG" || rp_fail "no reload"
keys --install >/dev/null && [ "$(blocks)" = 1 ] || rp_fail "second install"
grep -qx 'rex.bind("ctrl+cmd+b>r", "beside_review")' "$REX_CONFIG" || rp_fail "no binding"
keys --uninstall >/dev/null || rp_fail "uninstall"
[ "$(cat "$REX_CONFIG")" = 'rex.bind("ctrl+a", "x")' ] || rp_fail "round trip: $(cat "$REX_CONFIG")"

# Through a link the target is written; a link loop fails instead of hanging.
mv "$REX_CONFIG" "$RP_TMP/real.lua" && ln -s real.lua "$REX_CONFIG"
keys --install >/dev/null || rp_fail "install through a link"
[ -L "$REX_CONFIG" ] && [ "$(blocks)" = 1 ] || rp_fail "the link was replaced"
rm "$REX_CONFIG" && ln -s loop "$RP_TMP/loop" && ln -s loop "$REX_CONFIG"
keys --install >/dev/null 2>&1 && rp_fail "installed into a link loop"
rm -f "$REX_CONFIG" "$RP_TMP/loop"

# A block with its markers missing, swapped or repeated is left alone.
for bad in '-- >>> rex-beside keys >>>' '-- <<< rex-beside keys <<<\n-- >>> rex-beside keys >>>'; do
    printf 'a\n%b\nb\n' "$bad" >"$REX_CONFIG"
    sum=$(cksum <"$REX_CONFIG")
    keys --uninstall >/dev/null 2>&1 && rp_fail "uninstalled a broken block"
    keys --install >/dev/null 2>&1 && rp_fail "installed over a broken block"
    [ "$(cksum <"$REX_CONFIG")" = "$sum" ] || rp_fail "a broken block was changed"
done

# CRLF markers are found, so no second block; uninstall keeps the CRs.
{ printf 'a\n\n' && keys | sed 1d; } | awk '{ printf "%s\r\n", $0 }' >"$REX_CONFIG"
keys --install >/dev/null && [ "$(blocks)" = 1 ] || rp_fail "CRLF block twice"
keys --uninstall >/dev/null && [ "$(cat "$REX_CONFIG")" = "$(printf 'a\r')" ] || rp_fail "CRLF uninstall"

# A config that ends with return is refused, and the block printed.
printf 'local M = {}\nreturn M\n\n' >"$REX_CONFIG"
err=$(keys --install 2>&1) && rp_fail "appended after return"
printf '%s' "$err" | grep -q 'beside_review' || rp_fail "no block to paste: $err"
[ "$(blocks)" = 0 ] || rp_fail "return config changed"

# Also when that return spans lines; one indented in a function is none.
printf 'local x = 1\nreturn {\n  a = 1,\n}\n' >"$REX_CONFIG"
keys --install >/dev/null 2>&1 && rp_fail "appended after a return of several lines"
[ "$(blocks)" = 0 ] || rp_fail "multi-line return config changed"
printf 'local function f()\n    return {\n        1,\n    }\nend\nf()\n' >"$REX_CONFIG"
keys --install >/dev/null || rp_fail "refused a return in a function"
keys --uninstall >/dev/null

# When the temporary file can't be made next to it, the config is untouched.
mkdir "$RP_TMP/ro" && printf 'a\n' >"$RP_TMP/ro/init.lua" && chmod 555 "$RP_TMP/ro"
REX_CONFIG=$RP_TMP/ro/init.lua keys --install >/dev/null 2>&1
ro_status=$?
chmod 755 "$RP_TMP/ro"
[ "$ro_status" != 0 ] || rp_fail "installed without a temp file"
[ "$(cat "$RP_TMP/ro/init.lua")" = a ] || rp_fail "config changed without a temp file"

# The config is replaced whole, keeping its mode; a failed reload is only a note.
printf 'a\n' >"$REX_CONFIG" && chmod 640 "$REX_CONFIG"
out=$(RP_SHIM_FAIL='config reload' keys --install 2>&1) || rp_fail "a failed reload failed the install: $out"
printf '%s' "$out" | grep -q "wasn't reloaded" || rp_fail "no note about the reload: $out"
[ "$(blocks)" = 1 ] || rp_fail "not installed when the reload failed"
[ -n "$(find "$REX_CONFIG" -perm 640)" ] || rp_fail "mode not kept: $(ls -l "$REX_CONFIG")"
for left in "$RP_TMP"/init.lua.*; do
    [ ! -e "$left" ] || rp_fail "a temporary file was left: $left"
done
exit 0
