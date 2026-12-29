#!/bin/sh
# Command panes report their state to Rex (OSC 7501), and --status lists it.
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
listeners() { # listeners LABEL: the ports Rex sees in the pane, and Python's in the system
    echo "Rex sees:"
    rex api call com.superlogical.terminal.ports \
        "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$(id_of "$1")\",\"args\":{}}" 2>&1
    echo "lsof sees:"
    lsof -nP -iTCP -sTCP:LISTEN 2>&1 | grep -i python
}

cli run server -- sh -c 'echo listening; sleep 60' >/dev/null || rp_fail "open server"
# Kept: Rex keeps a failed pane by itself only within a quarter of a second.
cli run failing -k -- sh -c 'echo "trace line"; exit 3' >/dev/null || rp_fail "open failing"
cli run stopped -k -- sh -c 'kill -INT $$' >/dev/null || rp_fail "open stopped"
cli run kept -k -- sh -c 'echo fine' >/dev/null || rp_fail "open kept"
rp_wait "[ \"\$(record kept | jq -r .state)\" = done ]" 10 || rp_fail "kept never reported done: $(record kept)"
rp_wait "[ \"\$(record failing | jq -r .state)\" = error ]" 10 || rp_fail "failing never reported: $(record failing)"

# Each state, with the app, the label as title and a useful message.
[ "$(record server | jq -c '[.state, .app, .title]')" = '["working","beside","server"]' ] ||
    rp_fail "server record: $(record server)"
# The run can cross a second boundary, so 0s or 1s.
record failing | jq -e '.state == "error" and (.msg | test("^Exit 3 after [01]s$"))' >/dev/null ||
    rp_fail "failing record: $(record failing)"
[ "$(record stopped | jq -r .state)" = idle ] || rp_fail "interrupted record: $(record stopped)"
record kept | jq -e '.msg | startswith("Finished in ")' >/dev/null || rp_fail "kept record: $(record kept)"

# --status lists the panes in reading order with their state.
out=$(cli status) || rp_fail "--status failed: $out"
printf '%s\n' "$out" | grep -q '^server  *working  *block:[0-9a-f-]* Running sh -c echo listening; sleep 60$' || rp_fail "--status server: $out"
printf '%s\n' "$out" | grep -q '^failing  *error  *block:[0-9a-f-]* Exit 3 after [01]s$' || rp_fail "--status failing: $out"
[ "$(cli status failing | wc -l | tr -d ' ')" = 1 ] || rp_fail "--status LABEL: $(cli status failing)"
# A port a command listens on comes before its detail. Not http.server: it
# looks up its host name before it listens, which can outlast the wait. A
# failure says whether the program listened and what Rex saw.
if command -v python3 >/dev/null 2>&1; then
    cli run web -- python3 -I -c 'import socket, time; s = socket.create_server(("127.0.0.1", 0)); time.sleep(60)' >/dev/null || rp_fail "run web"
    rp_wait 'cli status web | grep -q "^web  *working  *block:[0-9a-f-]* localhost:[0-9][0-9]* Running python3 "' 15 ||
        rp_fail "--status web: $(cli status web); $(listeners web)"
    cli close web >/dev/null
fi
cli status nope >/dev/null 2>&1 && rp_fail "--status of a missing label succeeded"

# Without -k, a command that fails late keeps its pane (Rex alone keeps
# one only within a quarter of a second); one that succeeds closes it.
cli run late -- sh -c 'sleep 0.5; exit 4' >/dev/null || rp_fail "open late"
cli run quick -- sh -c 'sleep 0.5' >/dev/null || rp_fail "open quick"
rp_wait "[ \"\$(record late | jq -r .state)\" = error ]" 10 || rp_fail "late failure: $(record late)"
rp_wait "[ \"\$(rp_count_label quick)\" = 0 ]" 10 || rp_fail "a success kept its pane"
sleep 1
[ "$(rp_count_label late)" = 1 ] || rp_fail "a late failure closed its pane"

# A Markdown pane says which file it shows.
printf '# notes\n' >"$RP_TMP/notes.md"
REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$(rp_harness_with long "{ markdown_viewer = { 'sh', '-c', 'sleep 60', 'viewer' } }") \
    "$RP_REPO/bin/beside" show "$RP_TMP/notes.md" >/dev/null || rp_fail "open markdown"
cli status markdown | grep -q "^markdown  *running  *block:[0-9a-f-]* Showing .*notes.md$" || rp_fail "markdown status: $(cli status markdown)"

exit 0
