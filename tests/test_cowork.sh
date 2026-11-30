#!/bin/sh
# The cowork shell: a shared shell on the right of the caller, where the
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

# Opening it puts one cowork pane on the right of the caller.
id=$(rp_do beside_cowork shell='["/bin/sh"]' | jq -r .block_id) || rp_fail "open cowork"
case $id in block:*) ;; *) rp_fail "no block ID: $id" ;; esac
[ "$(rp_count_label cowork)" = 1 ] || rp_fail "no cowork pane"
[ "$(x_of cowork)" -gt "$(x_of caller)" ] || rp_fail "cowork isn't right of the caller: $(xs | tr '\n' ';')"
# It takes setup's ratio (45%) of what the caller had.
[ "$(w_of cowork)" = 45 ] || rp_fail "cowork width: $(xs | tr '\n' ';')"

# A right stack starts after the shell, which stays next to the caller.
cli run side1 -p right -- sleep 60 >/dev/null 2>&1 || rp_fail "open side1"
[ "$(x_of side1)" -gt "$(x_of cowork)" ] || rp_fail "side1 isn't after the shell: $(xs | tr '\n' ';')"
[ "$(w_of caller)" = 55 ] || rp_fail "the caller shrank: $(xs | tr '\n' ';')"
cli --close side1 >/dev/null 2>&1 || rp_fail "close side1"

# Asking again gives the same pane.
again=$(cli --cowork) || rp_fail "--cowork again: $again"
[ "$again" = "$id" ] || rp_fail "--cowork again gave $again, want $id"
[ "$(rp_count_label cowork)" = 1 ] || rp_fail "a second cowork pane opened"

# Asked from inside the cowork pane itself (the palette moves focus there),
# it is still the same pane.
inside=$(REX_BLOCK=$id rex do "$RP_HARNESS" --action beside_cowork | jq -r .block_id)
[ "$inside" = "$id" ] || rp_fail "--cowork from the cowork pane gave $inside, want $id"
[ "$(rp_count_label cowork)" = 1 ] || rp_fail "a second cowork pane opened from inside it"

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

# The first --next takes what is already there as seen: nothing new (75).
cli --next --timeout 1 >/dev/null 2>&1
[ $? = 75 ] || rp_fail "the first --next reported what was there before"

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
# A redirect being typed ends like a prompt; it is still the user's line.
user_types 'echo a > '
cli --suggest 'ls' 2>/dev/null
[ $? = 3 ] || rp_fail "--suggest after a typed redirect didn't refuse: $(screen)"
# The user moved back to the start of what they typed.
rex send-key -s "$RP_SESSION" -b "$id" ctrl+a >/dev/null
cli --suggest 'ls' 2>/dev/null
[ $? = 3 ] || rp_fail "--suggest before the user's text didn't refuse: $(screen)"
rex send-key -s "$RP_SESSION" -b "$id" ctrl+e ctrl+u >/dev/null
# The shell's own read builtin waits for a line: not the prompt.
user_types 'read answer'
enter
sleep 1
cli --suggest 'yes' 2>/dev/null
[ $? = 3 ] || rp_fail "--suggest into read didn't refuse: $(screen)"
user_types 'no'
enter
# Far down the scrollback, the prompt is still found.
user_types 'seq 200'
enter
rp_wait "screen | grep -qx 200" 5 || rp_fail "seq didn't run"
cli --suggest 'echo deep' || rp_fail "--suggest below scrollback: $(screen | tail -n 3)"
rp_wait "last_line | grep -q '\\$ echo deep\$'" 5 || rp_fail "not typed below scrollback: $(screen)"
rex send-key -s "$RP_SESSION" -b "$id" ctrl+u >/dev/null

# --next reports what happened since the last report.
cli --next --timeout 2 >/dev/null 2>&1

# Two commands that finish between calls come back together.
user_types 'echo one'
enter
user_types 'echo two'
enter
rp_wait "screen | grep -qx two" 5 || rp_fail "commands didn't run: $(screen)"
out=$(cli --next --timeout 5) || rp_fail "--next after two commands: $out"
printf '%s\n' "$out" | sed -n 1p | grep -q '^finished (exit unknown)$' || rp_fail "header: $out"
printf '%s\n' "$out" | grep -qx one || rp_fail "missing one: $out"
printf '%s\n' "$out" | grep -qx two || rp_fail "missing two: $out"

# A command still running is reported once its output has been still for
# 3 seconds.
user_types "sh -c 'echo start; sleep 30'"
enter
out=$(cli --next --timeout 10) || rp_fail "--next while running: $out"
printf '%s\n' "$out" | sed -n 1p | grep -q '^still running: ' || rp_fail "running header: $out"
printf '%s\n' "$out" | grep -qx start || rp_fail "running output: $out"
rex send-key -s "$RP_SESSION" -b "$id" ctrl+c >/dev/null
rp_wait "cli --status cowork | grep -q '^cowork  *idle '" 10 || rp_fail "ctrl+c didn't stop it"

# After clear empties the screen, it still reports without error.
user_types 'clear'
enter
user_types 'echo after'
enter
out=$(cli --next --timeout 5) || rp_fail "--next after clear: $out"
printf '%s\n' "$out" | grep -qx after || rp_fail "after clear: $out"

# A line the user cancelled with Ctrl+C is reported with what it showed
# (bash prints no ^C, so it can look like a command with no output).
user_types 'kubectl delete pod api-1'
rex send-key -s "$RP_SESSION" -b "$id" ctrl+c >/dev/null
out=$(cli --next --timeout 5) || rp_fail "--next after ctrl+c: $out"
printf '%s\n' "$out" | grep -q 'kubectl delete pod api-1' || rp_fail "cancelled line: $out"

# A full-screen program is named, not dumped; after it, old output doesn't
# come back.
printf 'pager line\n' >"$RP_TMP/page.txt"
user_types "less $RP_TMP/page.txt"
enter
out=$(cli --next --timeout 10) || rp_fail "--next in less: $out"
printf '%s\n' "$out" | sed -n 1p | grep -q '^full-screen program: less' || rp_fail "full-screen header: $out"
printf '%s\n' "$out" | grep -q 'pager line' && rp_fail "full-screen screen dumped: $out"
user_types 'q'
user_types 'echo back'
enter
out=$(cli --next --timeout 5) || rp_fail "--next after less: $out"
printf '%s\n' "$out" | grep -qx back || rp_fail "after less: $out"
printf '%s\n' "$out" | grep -qx one && rp_fail "old output came back after less: $out"

# Long output: the last 200 lines, saying how many aren't shown, even past
# what one read of the scrollback holds.
user_types 'seq 1 200000; echo marker'
enter
rp_wait "screen | tail -n 3 | grep -qx marker" 30 || rp_fail "long output didn't finish"
out=$(cli --next --timeout 10) || rp_fail "--next after long output: $out"
printf '%s\n' "$out" | grep -qx marker || rp_fail "long output lacks marker: $(printf '%s' "$out" | tail -n 3)"
printf '%s\n' "$out" | sed -n 2p | grep -q 'not shown' || rp_fail "no note about lines not shown: $(printf '%s' "$out" | head -n 3)"
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" -le 203 ] || rp_fail "output not capped"
user_types 'echo later'
enter
out=$(cli --next --timeout 5) || rp_fail "--next after the long output: $out"
printf '%s\n' "$out" | grep -qx later || rp_fail "--next went quiet after long output: $out"

# A command never replaces it.
cli run cowork -- true >/dev/null 2>&1 && rp_fail "a command replaced the cowork shell"
[ "$(cli --cowork)" = "$id" ] || rp_fail "the cowork shell changed after a command tried its label"

# A bare --close leaves it; closing it by name closes it.
cli --close >/dev/null 2>&1
[ "$(rp_count_label cowork)" = 1 ] || rp_fail "a bare --close closed the cowork shell"
cli --close cowork >/dev/null || rp_fail "--close cowork"
[ "$(rp_count_label cowork)" = 0 ] || rp_fail "--close cowork left it open"

# When the shell exits, its pane closes: --next says so (1) and --suggest
# refuses (3).
id=$(rp_do beside_cowork shell='["/bin/sh"]' | jq -r .block_id) || rp_fail "reopen"
rp_wait "last_line | grep -q '\\$ *\$'" 10 || rp_fail "no prompt after reopening: $(screen)"
user_types 'exit'
enter
rp_wait "[ \"\$(rp_count_label cowork)\" = 0 ]" 10 || rp_fail "exit didn't close the pane"
err=$(cli --next --timeout 2 2>&1)
[ $? = 1 ] || rp_fail "--next after exit: $err"
cli --suggest ls 2>/dev/null
[ $? = 3 ] || rp_fail "--suggest without a cowork shell didn't refuse"
exit 0
