#!/bin/sh
# beside handoff and beside resume open an Atuin thread beside the caller,
# with a fake atuin that lists threads and records what it is asked to resume.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

mkdir -p "$RP_TMP/repo" "$RP_TMP/bin" "$RP_TMP/nobin"
repo=$(cd "$RP_TMP/repo" && pwd -P)
log=$RP_TMP/atuin.log
# Newest first, as atuin lists them: a newer Codex thread in the same
# folder, a subagent's thread, then the Claude thread the pane runs.
cat >"$RP_TMP/threads.ndjson" <<EOF
{"atuin_id":"cdx1","session_id":"u-cdx1","harness":"codex","cwd":"$repo","title":"codex work"}
{"atuin_id":"sub1","session_id":"u-sub1","harness":"claude-code","cwd":"$repo","parent_kind":"subagent"}
{"atuin_id":"cla1","session_id":"u-cla1","harness":"claude-code","cwd":"$repo","title":"claude work"}
{"atuin_id":"old1","session_id":"u-old1","harness":"pi","cwd":"/elsewhere","title":"old pi work"}
EOF
cat >"$RP_TMP/bin/atuin" <<EOF
#!/bin/sh
case "\$1 \$2" in
    "threads list") cat "$RP_TMP/threads.ndjson" ;;
    "threads search")
        # A subagent's thread matches first: one result isn't enough.
        printf '{"session":{"atuin_id":"sub1","harness":"claude-code","cwd":"$repo","parent_kind":"subagent"}}\n'
        case " \$* " in *" --limit 1 "*) exit 0 ;; esac
        printf '{"session":{"atuin_id":"old1","harness":"pi","cwd":"/elsewhere","title":"old pi work"}}\n' ;;
    "resume "*) echo "\$*" >>"$log"; exec sleep 60 ;;
esac
EOF
chmod +x "$RP_TMP/bin/atuin"
# A fake agent pane: sleep, started under the name claude, in the repo.
ln -s "$(command -v sleep)" "$RP_TMP/bin/claude"
agent=$(rex run -s "$RP_SESSION" --shell=none --focus=false --split=right -b "$RP_BLOCK" -c "$repo" \
    --label agent --json -- "$RP_TMP/bin/claude" 120 | jq -r '.block_ids[0]') || rp_fail "open the agent pane"
sleep 1

path=$RP_TMP/bin:$PATH
from_agent() { REX_BLOCK=$agent rex do "$RP_HARNESS" --action "$@" search_path="$path"; }
label_of() { rp_blocks | jq -r --arg b "$1" '.blocks[] | select(.block_id == $b) | .label'; }

# Handoff picks the pane's agent's own thread, not the newer Codex one.
out=$(from_agent beside_handoff to=codex focus=0) || rp_fail "handoff: $out"
block=$(printf '%s' "$out" | jq -r .block_id)
[ "$(printf '%s' "$out" | jq -r .thread)" = cla1 ] || rp_fail "handoff thread: $out"
[ "$(label_of "$block")" = codex ] || rp_fail "handoff label: $(label_of "$block")"
rp_wait "grep -q 'resume cla1 --in codex' '$log'" || rp_fail "resume not run: $(cat "$log" 2>/dev/null)"

# The same handoff again goes to the open pane instead of replacing it.
out=$(from_agent beside_handoff to=codex focus=0) || rp_fail "second handoff: $out"
[ "$(printf '%s' "$out" | jq -r .block_id)" = "$block" ] || rp_fail "second handoff opened another pane: $out"
[ "$(printf '%s' "$out" | jq -r .note)" = "already open" ] || rp_fail "second handoff note: $out"
[ "$(grep -c 'resume cla1' "$log")" = 1 ] || rp_fail "second handoff ran resume again"

# Handing off to the agent it already runs in is refused.
from_agent beside_handoff to=claude 2>&1 | grep -q "already runs in claude" || rp_fail "handoff to itself"
from_agent beside_handoff to=vim 2>&1 | grep -q "to must be" || rp_fail "unknown agent"

# Resuming the conversation the pane runs is refused; another one opens.
from_agent beside_resume thread=cla 2>&1 | grep -q "running in this pane" || rp_fail "resume own thread"
out=$(from_agent beside_resume query="old pi" focus=0) || rp_fail "resume by query: $out"
[ "$(label_of "$(printf '%s' "$out" | jq -r .block_id)")" = pi ] || rp_fail "resume label: $out"
rp_wait "grep -q '^resume old1$' '$log'" || rp_fail "resume old1 not run: $(cat "$log")"

# A prefix two threads share is refused.
from_agent beside_resume thread=c 2>&1 | grep -q "ambiguous id c" || rp_fail "ambiguous prefix"

# Two Claude conversations in the repo, both updated since the agent
# started: handoff can't tell which is the pane's and asks for --thread.
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
cp "$RP_TMP/threads.ndjson" "$RP_TMP/threads.keep"
cat >"$RP_TMP/threads.ndjson" <<EOF
{"atuin_id":"cla2","session_id":"u-cla2","harness":"claude-code","cwd":"$repo","updated_at":"$now"}
{"atuin_id":"cla1","session_id":"u-cla1","harness":"claude-code","cwd":"$repo","updated_at":"$now"}
EOF
out=$(from_agent beside_handoff to=pi focus=0 2>&1) && rp_fail "handoff guessed: $out"
printf '%s' "$out" | grep -q -- "--thread" || rp_fail "ambiguous handoff: $out"
mv "$RP_TMP/threads.keep" "$RP_TMP/threads.ndjson"

# Without atuin on the caller's PATH it says so.
out=$(REX_BLOCK=$agent rex do "$RP_HARNESS" --action beside_handoff to=pi search_path="$RP_TMP/nobin" 2>&1)
printf '%s' "$out" | grep -q "atuin is not installed" || rp_fail "no atuin: $out"

# The CLI prints block ID, agent and title.
line=$(REX_BLOCK=$agent REX_BESIDE_SCRIPT=$RP_HARNESS PATH=$path "$RP_REPO/bin/beside" handoff --no-focus codex) ||
    rp_fail "cli handoff"
[ "$line" = "$(printf '%s\tcodex\tclaude work' "$block")" ] || rp_fail "cli output: $line"
# Its usage: an agent for handoff; one of THREAD and --search for resume.
cli() { REX_BLOCK=$agent REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@" 2>/dev/null; }
cli handoff; [ $? -eq 2 ] || rp_fail "handoff without an agent"
cli resume; [ $? -eq 2 ] || rp_fail "resume without a thread"
cli resume x --search y; [ $? -eq 2 ] || rp_fail "resume with THREAD and --search"
cli handoff --search y codex; [ $? -eq 2 ] || rp_fail "handoff took --search"
exit 0
