#!/bin/sh
# database.sh hands leaf the URL from its file, once, and says plainly when
# that file is gone. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP"
db=$RP_REPO/lua/rex-beside/database.sh

# A stand-in leaf prints what it got.
# shellcheck disable=SC2016 # expanded by the stand-in, not here
printf '#!/bin/sh\necho "$*"; echo "url=$DATABASE_URL"; echo "pw=${PGPASSWORD:-}"\n' >"$RP_TMP/leaf"
chmod +x "$RP_TMP/leaf"
printf 'postgres://h/db\nsecret\n' >"$RP_TMP/url"
out=$(sh "$db" "$RP_TMP/url" "$RP_TMP/leaf") || rp_fail "database.sh failed: $out"
[ "$out" = "$(printf 'open --database-url\nurl=postgres://h/db\npw=secret')" ] || rp_fail "leaf got: $out"
[ ! -e "$RP_TMP/url" ] || rp_fail "the URL file was left behind"

# Run again, the file is gone: one message saying so, no shell error.
err=$(sh "$db" "$RP_TMP/url" "$RP_TMP/leaf" 2>&1) && rp_fail "a missing file succeeded"
[ "$err" = "beside: no database URL in $RP_TMP/url (each is read once, then removed); run beside view again" ] ||
    rp_fail "missing file: $err"
exit 0
