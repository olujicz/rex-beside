#!/bin/sh
# beside news and the wake hook: a pane that ends leaves news for the pane
# that opened it, while setup's wake feature is on.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start
ON=$(rp_harness_with wake "{ agent = { wake = true } }")
cli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$ON "$RP_REPO/bin/beside" "$@"; }
off() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }

# Off by default: an error, and the hook stays quiet.
err=$(off news 2>&1) && rp_fail "news with the feature off succeeded"
case $err in *"wake = true"*) ;; *) rp_fail "off message: $err" ;; esac
mkdir -p "$RP_TMP/bin"
ln -s "$RP_REPO/bin/beside" "$RP_TMP/bin/beside"
hook() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$1 PATH=$RP_TMP/bin:$PATH "$RP_REPO/hooks/wake.sh" </dev/null; }
out=$(hook "$RP_HARNESS" 2>&1) || rp_fail "hook with the feature off: exit $?"
[ -z "$out" ] || rp_fail "hook with the feature off printed $out"
out=$(REX_BLOCK='' "$RP_REPO/hooks/wake.sh" 2>&1 </dev/null) || rp_fail "hook outside Rex: exit $?"
[ -z "$out" ] || rp_fail "hook outside Rex printed $out"

# Nothing running: no news, and -w has nothing to wait for.
[ -z "$(cli news -w)" ] || rp_fail "news without panes"

# A command that fails wakes the hook: exit 2, with the news on stderr.
cli run slow -- sh -c 'sleep 3; exit 7' >/dev/null || rp_fail "slow: start"
cli news -w --timeout 1 >/dev/null 2>&1
[ $? -eq 75 ] || rp_fail "news -w --timeout: exit status"
hook "$ON" >"$RP_TMP/hook.out" 2>"$RP_TMP/hook.err"
[ $? -eq 2 ] || rp_fail "hook: exit status, $(cat "$RP_TMP/hook.err")"
[ ! -s "$RP_TMP/hook.out" ] || rp_fail "hook printed on stdout"
grep -q '^- slow: error, Exit 7 after [0-9]*s; beside wait slow prints its output$' "$RP_TMP/hook.err" ||
    rp_fail "hook news: $(cat "$RP_TMP/hook.err")"
[ -z "$(cli news)" ] || rp_fail "news told twice"

# A pane that succeeded and closed itself is news too.
cli run quick -- true >/dev/null || rp_fail "quick: start"
rp_wait "[ \"\$(rp_count_label quick)\" = 0 ]" 10 || rp_fail "quick didn't close"
cli news | grep -q '^- quick: done, Finished in ' || rp_fail "no news of a closed pane"

# A result that -w or beside wait collected is no news, nor is a command
# the user stopped.
cli run -w got -- sh -c 'exit 3' >/dev/null 2>&1
[ $? -eq 3 ] || rp_fail "got: exit status"
cli run -k stopped -- sh -c 'exit 130' >/dev/null || rp_fail "stopped: start"
rp_wait "cli status stopped | grep -q '^stopped  *idle'" 10 || rp_fail "stopped never ended"
out=$(cli news) || rp_fail "news failed"
[ -z "$out" ] || rp_fail "unexpected news: $out"

# A later waiter takes over; one whose pane the user closes ends.
cli run -k long -- sleep 60 >/dev/null || rp_fail "long: start"
rm -f "$RP_TMP"/state/rex-beside/news/*/.waiter
cli news -w >"$RP_TMP/first" 2>&1 &
first=$!
rp_wait "[ -e '$RP_TMP'/state/rex-beside/news/*/.waiter ]" 10 || rp_fail "no waiter"
cli news -w --timeout 4 >/dev/null 2>&1
[ $? -eq 75 ] || rp_fail "second waiter: exit status"
kill -0 "$first" 2>/dev/null && rp_fail "the first waiter still waits"
wait "$first" || rp_fail "first waiter: exit $?"
[ ! -s "$RP_TMP/first" ] || rp_fail "first waiter printed $(cat "$RP_TMP/first")"
cli close long
[ -z "$(cli news -w)" ] || rp_fail "news of a pane that was closed"

# Usage errors.
for args in "news x" "news --timeout 5" "news -k" "run --asks -p hidden l -- true" "watch --asks l -- true"; do
    # shellcheck disable=SC2086 # the words are the arguments
    cli $args >/dev/null 2>&1
    [ $? -eq 2 ] || rp_fail "beside $args was accepted"
done
exit 0
