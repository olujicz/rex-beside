#!/bin/sh
# beside outside Rex: commands run here, Markdown opens in $PAGER and files
# in the editor, in the current terminal. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP"
cd "$RP_TMP" || rp_fail "cd"
out() { env -u REX_BLOCK "$RP_REPO/bin/beside" "$@"; }
dump="$RP_REPO/tests/argv_dump.sh"

# A command runs here and keeps its exit status.
[ "$(out x -- echo hi)" = hi ] || rp_fail "command did not run here"
out -w x -- sh -c 'exit 4'
[ $? -eq 4 ] || rp_fail "-w lost the exit status"
out --after 1 x -- sh -c 'exit 4'
[ $? -eq 4 ] || rp_fail "--after lost the exit status"
out --wait x 2>/dev/null
[ $? -eq 1 ] || rp_fail "--wait outside Rex did not exit 1"

# --watch runs here and ends with the converged line.
w=$(out w --watch --every 1 --until 'grep -q go' -- echo go) || rp_fail "--watch outside Rex"
printf '%s\n' "$w" | tail -n 1 | grep -Eq '^beside: converged after [0-9]+s \(1 rounds\)$' || rp_fail "--watch outside Rex: $w"
[ -z "$(find "$RP_TMP" -name 'beside-watch.*')" ] || rp_fail "--watch left a folder"

# Durations with leading zeros are decimal, not octal.
out --after 08m x -- true || rp_fail "--after 08m"
out w --watch --every 01 --timeout 09 -- true >/dev/null || rp_fail "--watch --every 01 --timeout 09"

# A watch needs at least a second between rounds and to run.
for bad in '--every 0' '--timeout 0' '--every 0s'; do
    # shellcheck disable=SC2086 # an option and its value
    out w --watch $bad -- true >/dev/null 2>&1
    [ $? -eq 2 ] || rp_fail "--watch $bad was accepted"
done

# Markdown opens in $PAGER, which may have arguments; piped Markdown too.
PAGER="sh $dump $RP_TMP/p1.json --flag" out "a b.md" || rp_fail "pager failed"
[ "$(jq -c . p1.json)" = '["--flag","a b.md"]' ] || rp_fail "pager got $(jq -c . p1.json)"
[ "$(printf '# hi\n' | PAGER="cat" out)" = "# hi" ] || rp_fail "piped Markdown did not reach the pager"

# --edit runs $VISUAL here at the first target's line, options may follow
# targets, and a file named like a target stays as it is.
VISUAL="sh $dump $RP_TMP/e.json" out --edit "a b.txt:4:2" c.txt:9 --no-focus || rp_fail "--edit outside Rex"
[ "$(jq -c . e.json)" = '["+4","a b.txt","c.txt"]' ] || rp_fail "--edit outside Rex got $(jq -c . e.json)"
: >"x:5"
VISUAL="sh $dump $RP_TMP/e2.json" out --edit "x:5" || rp_fail "--edit of x:5"
[ "$(jq -c . e2.json)" = '["x:5"]' ] || rp_fail "--edit of an existing x:5 got $(jq -c . e2.json)"

# A Markdown file that doesn't exist yet is created, as in Rex.
PAGER="cat" out new.md || rp_fail "pager on a new file"
[ -f new.md ] || rp_fail "new.md was not created"

# --agents needs Rex.
err=$(out --agents 2>&1); [ $? -eq 1 ] || rp_fail "--agents outside Rex: $err"
[ "$err" = "beside: not in a Rex pane" ] || rp_fail "--agents outside Rex said: $err"
# --review outside Rex runs tuicr here and points at it for the comments.
mkdir -p "$RP_TMP/rbin"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/tuicr.args"\n' "$RP_TMP" >"$RP_TMP/rbin/tuicr"
chmod +x "$RP_TMP/rbin/tuicr"
out=$(PATH="$RP_TMP/rbin:$PATH" out --review) || rp_fail "--review outside Rex failed: $out"
[ "$(tr '\n' ' ' <"$RP_TMP/tuicr.args")" = "--no-update-check -w " ] || rp_fail "tuicr args: $(cat "$RP_TMP/tuicr.args")"
[ "$out" = "beside: review finished; read the comments with tuicr" ] || rp_fail "--review outside Rex said: $out"
err=$(PATH=/usr/bin:/bin out --review 2>&1) && rp_fail "--review without tuicr succeeded"
case $err in *"no review tool found; install tuicr (brew install tuicr)"*) ;; *) rp_fail "no tuicr outside Rex: $err" ;; esac
exit 0
