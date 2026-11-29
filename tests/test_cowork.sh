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

# A command never replaces it.
cli cowork -- true >/dev/null 2>&1 && rp_fail "a command replaced the cowork shell"
[ "$(cli --cowork)" = "$id" ] || rp_fail "the cowork shell changed after a command tried its label"

# A bare --close leaves it; closing it by name closes it.
cli --close >/dev/null 2>&1
[ "$(rp_count_label cowork)" = 1 ] || rp_fail "a bare --close closed the cowork shell"
cli --close cowork >/dev/null || rp_fail "--close cowork"
[ "$(rp_count_label cowork)" = 0 ] || rp_fail "--close cowork left it open"
exit 0
