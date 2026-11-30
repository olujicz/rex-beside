#!/bin/sh
# run.sh cuts the title and message it reports to Rex to a byte limit
# without splitting a UTF-8 character, in any locale. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"

# field NAME OUTPUT: the first report's NAME, decoded.
field() {
    printf '%s' "$2" | LC_ALL=C tr '\033' '\n' | LC_ALL=C sed -n "s/.*:$1=\([A-Za-z0-9+/=]*\).*/\1/p" | head -n 1 | base64 -d
}

a59=$(printf '%59s' '' | tr ' ' a)
a198=$(printf '%198s' '' | tr ' ' a)
for loc in C en_US.UTF-8; do
    # é is 2 bytes and € 3, across the 60- and 200-byte limits.
    out=$(LC_ALL=$loc sh "$RP_REPO/lua/rex-beside/run.sh" "${a59}é" "${a198}€x" true) ||
        rp_fail "$loc: run.sh failed"
    title=$(field title "$out")
    msg=$(field msg "$out")
    printf '%s' "$title" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || rp_fail "$loc: title is not UTF-8"
    printf '%s' "$msg" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || rp_fail "$loc: message is not UTF-8"
    [ "$title" = "$a59" ] || rp_fail "$loc: title: $title"
    [ "$msg" = "$a198" ] || rp_fail "$loc: message: $msg"
    # Whole characters within the limit stay.
    out=$(LC_ALL=$loc sh "$RP_REPO/lua/rex-beside/run.sh" 'žćč 🚀' 'ok' true)
    [ "$(field title "$out")" = 'žćč 🚀' ] || rp_fail "$loc: short title: $(field title "$out")"
done
exit 0
