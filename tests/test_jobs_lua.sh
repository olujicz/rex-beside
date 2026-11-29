#!/bin/sh
# Lua tracks job panes, keeps tracking a job after its pane closes, and
# protects a running job's label. Job folders are made by hand.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

id_of() { rp_blocks | jq -r --arg w "$RP_WINDOW" --arg l "$1" '.blocks[] | select(.window_id == $w and .label == $l) | .block_id'; }
status_of() { rp_do beside_status label="$1" | jq -r .report; }

J1=$RP_TMP/jobs/j1
J2=$RP_TMP/jobs/j2
mkdir -p "$J1" "$J2"
printf 'run\n' >"$J1/kind"
printf 'slow\n' >"$J1/label"
printf 'run\n' >"$J2/kind"
printf 'other\n' >"$J2/label"

# Showing a job opens a pane that reports working.
out=$(rp_do beside_job_show label=slow job_dir="$J1" place=below) || rp_fail "job_show failed: $out"
printf '%s' "$out" | jq -e '.block_id' >/dev/null || rp_fail "no block_id: $out"
[ "$(rp_count_label slow)" = 1 ] || rp_fail "no slow pane"
rp_wait "status_of slow | grep -q '^slow	working'" 10 || rp_fail "slow not working: $(status_of slow)"

# A running job's label is protected.
err=$(rp_do beside_job_check label=slow 2>&1) && rp_fail "job_check passed for a running job"
case $err in *"the slow pane is following a command that is still running; wait for it with beside --wait slow, or use another label"*) ;; *) rp_fail "check message: $err" ;; esac
err=$(rp_do beside_run label=slow argv='["true"]' 2>&1) && rp_fail "beside_run replaced a running job"
case $err in *"still running"*) ;; *) rp_fail "run message: $err" ;; esac
err=$(rp_do beside_close label=slow 2>&1) && rp_fail "closed a running job by label"
case $err in *"another label"*) rp_fail "close message offers another label: $err" ;; esac
case $err in *"still running; wait for it with beside --wait slow"*) ;; *) rp_fail "close message: $err" ;; esac
rp_do beside_close >/dev/null || rp_fail "bare close failed"
[ "$(rp_count_label slow)" = 1 ] || rp_fail "bare close closed the job pane"

# After its pane closes the job is still tracked.
rex api call block.close "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$(id_of slow)\"}" >/dev/null || rp_fail "block.close"
rp_wait "[ \"\$(rp_count_label slow)\" = 0 ]" 5 || rp_fail "pane still there"
status_of slow | grep -q '^slow	detached	Running; its pane is closed	-$' || rp_fail "detached status: $(status_of slow)"
rp_do beside_job_find label=slow | jq -e --arg d "$J1" '.job_dir == $d' >/dev/null || rp_fail "job_find"
err=$(rp_do beside_job_check label=slow 2>&1) && rp_fail "check passed while detached and running"

# Other jobs are kept apart.
rp_do beside_job_show label=other job_dir="$J2" place=below >/dev/null || rp_fail "show other"
rp_do beside_job_find label=other | jq -e --arg d "$J2" '.job_dir == $d' >/dev/null || rp_fail "find other"
rp_do beside_job_find label=slow | jq -e --arg d "$J1" '.job_dir == $d' >/dev/null || rp_fail "find slow after other"

# When it ends, it is done and unread, and the label is free.
printf '0\n' >"$J1/status"
status_of slow | grep -q '^slow	done	Finished, unread; beside --wait slow	-$' || rp_fail "done status: $(status_of slow)"
rp_do beside_job_check label=slow >/dev/null || rp_fail "check failed after the job ended"

# A failed one reports its exit status.
printf 'run\n' >"$J2/kind"
printf '3\n' >"$J2/status"
rp_wait "status_of other | grep -q 'Exit 3'" 10 || rp_fail "error status: $(status_of other)"

# Removing the folder (what --wait does) forgets the job.
rm -rf "$J1"
[ -z "$(status_of slow)" ] || rp_fail "status after removal: $(status_of slow)"
err=$(rp_do beside_job_find label=slow 2>&1) && rp_fail "find succeeded after removal"
case $err in *"no command labelled slow"*) ;; *) rp_fail "find message: $err" ;; esac

# A closed job's record survives an action run in another window, which
# rewrites the state file without seeing the job as its own.
J3=$RP_TMP/jobs/j3
mkdir -p "$J3"
printf 'run\n' >"$J3/kind"
printf 'keep\n' >"$J3/label"
rp_do beside_job_show label=keep job_dir="$J3" place=below >/dev/null || rp_fail "show keep"
rex api call block.close "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$(id_of keep)\"}" >/dev/null
rp_wait "[ \"\$(rp_count_label keep)\" = 0 ]" 5 || rp_fail "keep pane still there"
state=$XDG_STATE_HOME/rex-beside/panes.json
jq --arg d "$J3" 'map(if .job_dir == $d then .window_id = "elsewhere" else . end)' "$state" >"$state.new" && mv "$state.new" "$state"
status_of keep >/dev/null
rp_do beside_run label=filler argv='["true"]' >/dev/null || rp_fail "filler"
jq -e --arg d "$J3" 'any(.[]; .job_dir == $d)' "$state" >/dev/null || rp_fail "job record erased by another window's write"
jq --arg d "$J3" 'map(if .job_dir == $d then .window_id = "'"$RP_WINDOW"'" else . end)' "$state" >"$state.new" && mv "$state.new" "$state"

# A bare close of a finished, unread job's pane keeps its record.
printf '0\n' >"$J3/status"
rp_do beside_job_show label=keep job_dir="$J3" place=below >/dev/null || rp_fail "show keep again"
rp_wait "status_of keep | grep -q '^keep	done'" 10 || rp_fail "keep not done: $(status_of keep)"
rp_do beside_close >/dev/null || rp_fail "bare close of finished job"
rp_wait "[ \"\$(rp_count_label keep)\" = 0 ]" 5 || rp_fail "bare close left the pane"
status_of keep | grep -q '^keep	done	Finished, unread; beside --wait keep	-$' || rp_fail "unread status after close: $(status_of keep)"
rp_do beside_job_find label=keep | jq -e --arg d "$J3" '.job_dir == $d' >/dev/null || rp_fail "find after close"

exit 0
