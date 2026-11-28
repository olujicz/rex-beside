#!/bin/sh
# Command panes report their state to Rex (OSC 7501), --status lists it,
# and --tail reads a pane, or a failed command's saved output.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

cli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }
id_of() { rp_blocks | jq -r --arg w "$RP_WINDOW" --arg l "$1" '.blocks[] | select(.window_id == $w and .label == $l) | .block_id'; }
record() { # record LABEL: the pane's root status record as {state,app,title,msg}
    rex api call com.superlogical.terminal.program_status \
        "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$(id_of "$1")\",\"args\":{}}" |
        jq -c '[.records[] | select(.id == null) | {state, app, title, msg}][0]'
}

cli server -- sh -c 'echo listening; sleep 60' >/dev/null || rp_fail "open server"
cli failing -- sh -c 'echo "trace line"; exit 3' >/dev/null || rp_fail "open failing"
cli stopped -k -- sh -c 'kill -INT $$' >/dev/null || rp_fail "open stopped"
cli kept -k -- sh -c 'echo fine' >/dev/null || rp_fail "open kept"
rp_wait "[ \"\$(record kept | jq -r .state)\" = done ]" 10 || rp_fail "kept never reported done: $(record kept)"

# Each state, with the app, the label as title and a useful message.
[ "$(record server | jq -c '[.state, .app, .title]')" = '["working","beside","server"]' ] ||
    rp_fail "server record: $(record server)"
[ "$(record failing | jq -c '[.state, .msg]')" = '["error","Exit 3 after 0s"]' ] ||
    rp_fail "failing record: $(record failing)"
[ "$(record stopped | jq -r .state)" = idle ] || rp_fail "interrupted record: $(record stopped)"
record kept | jq -e '.msg | startswith("Finished in ")' >/dev/null || rp_fail "kept record: $(record kept)"

# --status lists the panes in reading order with their state.
out=$(cli --status) || rp_fail "--status failed: $out"
printf '%s\n' "$out" | grep -q '^server  *working  *Running sh -c echo listening; sleep 60$' || rp_fail "--status server: $out"
printf '%s\n' "$out" | grep -q '^failing  *error  *Exit 3 after 0s$' || rp_fail "--status failing: $out"
[ "$(cli --status failing | wc -l | tr -d ' ')" = 1 ] || rp_fail "--status LABEL: $(cli --status failing)"
err=$(cli --status nope 2>&1) && rp_fail "--status of a missing label succeeded"

# A Markdown pane says which file it shows.
printf '# notes\n' >"$RP_TMP/notes.md"
REX_BESIDE_MARKDOWN_VIEWER='["sh","-c","sleep 60","viewer"]' cli "$RP_TMP/notes.md" >/dev/null || rp_fail "open markdown"
cli --status markdown | grep -q "^markdown  *running  *Showing .*notes.md$" || rp_fail "markdown status: $(cli --status markdown)"

# --tail reads a live pane, then the saved output once the pane is closed.
rp_wait "cli --tail server | grep -q listening" 5 || rp_fail "--tail server: $(cli --tail server)"
cli --close failing || rp_fail "close failing"
out=$(cli --tail failing 2>&1) || rp_fail "--tail of a closed failed pane: $out"
printf '%s' "$out" | grep -q "output saved when it failed" || rp_fail "--tail saved notice: $out"
printf '%s' "$out" | grep -q "^trace line$" || rp_fail "--tail saved output: $out"
[ -f "$XDG_STATE_HOME/rex-beside/runs/failing.log" ] || rp_fail "no saved log"
err=$(cli --tail nope 2>&1) && rp_fail "--tail of an unknown label succeeded"
printf '%s' "$err" | grep -q "no saved output" || rp_fail "--tail unknown: $err"
cli --tail 2>/dev/null; [ $? -eq 2 ] || rp_fail "--tail without a label"

# status = false runs the command unwrapped: no record.
REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_REPO/tests/fixtures/init_nostatus.lua \
    "$RP_REPO/bin/beside" plain -k -- sh -c 'echo plain' >/dev/null || rp_fail "open plain"
sleep 1
[ "$(record plain)" = null ] || rp_fail "status=false still reported: $(record plain)"
exit 0
