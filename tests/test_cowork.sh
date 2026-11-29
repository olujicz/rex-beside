#!/bin/sh
# The cowork shell: a shared shell on the left of the caller, where the
# user runs commands and an agent types suggestions and hears what happened.
# The test's shell is /bin/sh, so nothing depends on the tester's own shell.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

cli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }
# "label x" per pane in the test window, x in percent.
xs() {
    rp_view | jq -r --arg b "$RP_BLOCK" '
        .windows[].layers[] | select(tostring | contains($b)) | . as $layer
        | [.layout | .. | objects | select(has("block_id") and has("rect"))][] | . as $l
        | ($layer.blocks[] | select(.block_id == $l.block_id) | .label // "caller") as $lab
        | "\($lab) \($l.rect[0] * 100 | round) \($l.rect[2] * 100 | round)"'
}
x_of() { xs | awk -v l="$1" '$1 == l { print $2 }'; }
w_of() { xs | awk -v l="$1" '$1 == l { print $3 }'; }
rex api call session.set_block_label \
    "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$RP_BLOCK\",\"label\":\"caller\"}" >/dev/null

# Opening it puts one cowork pane on the left of the caller.
id=$(rp_do beside_cowork shell='["/bin/sh"]' | jq -r .block_id) || rp_fail "open cowork"
case $id in block:*) ;; *) rp_fail "no block ID: $id" ;; esac
[ "$(rp_count_label cowork)" = 1 ] || rp_fail "no cowork pane"
[ "$(x_of cowork)" -lt "$(x_of caller)" ] || rp_fail "cowork isn't left of the caller: $(xs | tr '\n' ';')"
# It takes setup's ratio (45%) of what the caller had.
[ "$(w_of cowork)" = 45 ] || rp_fail "cowork width: $(xs | tr '\n' ';')"

# Asking again gives the same pane.
again=$(cli --cowork) || rp_fail "--cowork again: $again"
[ "$again" = "$id" ] || rp_fail "--cowork again gave $again, want $id"
[ "$(rp_count_label cowork)" = 1 ] || rp_fail "a second cowork pane opened"

# --status lists it as idle while its shell waits at the prompt.
rp_wait "cli --status cowork | grep -q '^cowork  *idle '" 10 || rp_fail "status: $(cli --status cowork)"

# --suggest types at the empty prompt and runs nothing.
screen() { rex capture -s "$RP_SESSION" -b "$id" --trim --unwrap 2>/dev/null; }
last_line() { screen | sed '/^$/d' | tail -n 1; }
user_types() { rex send -s "$RP_SESSION" -b "$id" "$1" >/dev/null; }
enter() { rex send-key -s "$RP_SESSION" -b "$id" enter >/dev/null; }
rp_wait "last_line | grep -q '\\$ *\$'" 10 || rp_fail "no prompt: $(screen)"
cli --suggest 'echo hi' || rp_fail "--suggest at an empty prompt: $?"
rp_wait "last_line | grep -q '\\$ echo hi\$'" 5 || rp_fail "suggestion not typed: $(screen)"
sleep 1
screen | grep -qx 'hi' && rp_fail "the suggestion ran: $(screen)"

# It refuses (3) when the line isn't empty, while a command runs, and for
# text that could run or edit something.
cli --suggest 'ls' 2>/dev/null
[ $? = 3 ] || rp_fail "--suggest on a typed line didn't refuse"
last_line | grep -q 'echo hi$' || rp_fail "a refused suggestion changed the line: $(screen)"
rex send-key -s "$RP_SESSION" -b "$id" ctrl+u >/dev/null
user_types 'sleep 5'
enter
rp_wait "cli --status cowork | grep -q '^cowork  *working '" 5 || rp_fail "sleep not seen: $(cli --status cowork)"
err=$(cli --suggest 'ls' 2>&1)
[ $? = 3 ] || rp_fail "--suggest while a command runs didn't refuse"
case $err in *running*) ;; *) rp_fail "refusal reason: $err" ;; esac
cli --suggest "$(printf 'ls\nrm x')" 2>/dev/null
[ $? = 3 ] || rp_fail "--suggest with a newline didn't refuse"
rp_wait "cli --status cowork | grep -q '^cowork  *idle '" 10 || rp_fail "sleep never ended"

# A command never replaces it.
cli cowork -- true >/dev/null 2>&1 && rp_fail "a command replaced the cowork shell"
[ "$(cli --cowork)" = "$id" ] || rp_fail "the cowork shell changed after a command tried its label"

# A bare --close leaves it; closing it by name closes it.
cli --close >/dev/null 2>&1
[ "$(rp_count_label cowork)" = 1 ] || rp_fail "a bare --close closed the cowork shell"
cli --close cowork >/dev/null || rp_fail "--close cowork"
[ "$(rp_count_label cowork)" = 0 ] || rp_fail "--close cowork left it open"
exit 0
