#!/bin/sh
# Markdown piped to beside: empty stdin keeps the last document, and an
# interrupted pipe leaves no part file behind. A fake rex that only logs its
# calls stands in, as none of this needs the action. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP/bin" "$RP_TMP/t"
calls=$RP_TMP/calls
printf '#!/bin/sh\ncat >/dev/null\necho called >>"%s"\n' "$calls" >"$RP_TMP/bin/rex"
chmod +x "$RP_TMP/bin/rex"
b() { REX_BLOCK=block:test PATH="$RP_TMP/bin:$PATH" TMPDIR=$RP_TMP/t "$RP_REPO/bin/beside" "$@"; }
dir=$RP_TMP/t/rex-beside-$(id -u)
doc=$dir/stdin-block_test.md

printf '# kept\n' | b show >/dev/null || rp_fail "piping a document failed"
[ "$(cat "$doc")" = '# kept' ] || rp_fail "piped document: $(cat "$doc")"
: >"$calls"

# Empty stdin is a usage error that keeps the last document.
for args in show 'show -p right'; do
    # shellcheck disable=SC2086 # no arguments, or an option and its value
    err=$(b $args </dev/null 2>&1)
    [ $? -eq 2 ] || rp_fail "beside $args with empty stdin did not exit 2"
    printf '%s' "$err" | grep -q '^Usage: beside' || rp_fail "beside $args with empty stdin said: $err"
    [ "$(cat "$doc")" = '# kept' ] || rp_fail "beside $args with empty stdin replaced the document"
done
[ ! -s "$calls" ] || rp_fail "empty stdin called rex"
[ -z "$(find "$dir" -name 'part.*')" ] || rp_fail "empty stdin left a part file"

# A pipe interrupted while beside reads it leaves no part file. (Not INT:
# a background job ignores it, and sh can't trap what it starts ignoring.)
for sig in HUP TERM; do
    mkfifo "$RP_TMP/fifo"
    # Not through b, so $! is beside itself.
    REX_BLOCK=block:test PATH="$RP_TMP/bin:$PATH" TMPDIR=$RP_TMP/t "$RP_REPO/bin/beside" show <"$RP_TMP/fifo" >/dev/null 2>&1 &
    pid=$!
    exec 3>"$RP_TMP/fifo"
    printf '# half\n' >&3
    rp_wait "[ -n \"\$(find '$dir' -name 'part.*' -size +0)\" ]" 5 || rp_fail "$sig: no part file while reading"
    kill -"$sig" "$pid"
    # sh runs the trap once cat, reading, returns.
    exec 3>&-
    wait "$pid"
    [ -z "$(find "$dir" -name 'part.*')" ] || rp_fail "$sig: left $(find "$dir" -name 'part.*')"
    [ "$(cat "$doc")" = '# kept' ] || rp_fail "$sig: replaced the document"
    rm -f "$RP_TMP/fifo"
done

# Part files older than a day are cleaned up with old stdin files.
touch -t 200001010000 "$dir/part.old"
printf '# new\n' | b show >/dev/null || rp_fail "piping again failed"
[ ! -e "$dir/part.old" ] || rp_fail "an old part file was not removed"
exit 0
