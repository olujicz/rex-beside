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
{"atuin_id":"cdx1","session_id":"u-cdx1","harness":"codex","cwd":"$repo","title":"codex work","updated_at":"2099-01-01T00:00:00Z"}
{"atuin_id":"agy1","session_id":"u-agy1","harness":"antigravity","cwd":"$repo","title":"agy work","updated_at":"2099-01-01T00:00:00Z"}
{"atuin_id":"sub1","session_id":"u-sub1","harness":"claude-code","cwd":"$repo","parent_kind":"subagent"}
{"atuin_id":"cla1","session_id":"u-cla1","harness":"claude-code","cwd":"$repo","title":"claude work","updated_at":"2099-01-01T00:00:00Z"}
{"atuin_id":"old1","session_id":"u-old1","harness":"pi","cwd":"/elsewhere","title":"old pi work"}
EOF
cat >"$RP_TMP/bin/atuin" <<EOF
#!/bin/sh
case "\$1 \$2" in
    "threads list")
        if [ -f "$RP_TMP/atuin-mismatch" ]; then
            echo "daemon is build 18.26.0, client is build 18.25.1" >&2
            exit 1
        fi
        cat "$RP_TMP/threads.ndjson"
        ;;
    "config get")
        case "\$4" in
            threads.enabled)
                if [ -f "$RP_TMP/capture-off" ]; then echo false; else echo true; fi
                ;;
            output.enabled) echo false ;;
        esac
        ;;
    "threads search")
        # A subagent's thread matches first: one result isn't enough.
        printf '{"session":{"atuin_id":"sub1","harness":"claude-code","cwd":"$repo","parent_kind":"subagent"}}\n'
        case " \$* " in *" --limit 1 "*) exit 0 ;; esac
        printf '{"session":{"atuin_id":"old1","harness":"pi","cwd":"/elsewhere","title":"old pi work"}}\n' ;;
    "resume --help")
        if [ -f "$RP_TMP/no-fork" ]; then
            echo "  --fork-session   a different option"
        else
            echo "  --fork   fork a thread"
        fi
        ;;
    "resume "*) echo "\$*" >>"$log"; exec sleep 60 ;;
esac
EOF
chmod +x "$RP_TMP/bin/atuin"
# A fake agent pane: sleep, started under the name claude, in the repo.
ln -s "$(command -v sleep)" "$RP_TMP/bin/claude"
agent=$(rex run -s "$RP_SESSION" --shell=none --focus=false --split=right -b "$RP_BLOCK" -c "$repo" \
    --label claude --json -- "$RP_TMP/bin/claude" 120 | jq -r '.block_ids[0]') || rp_fail "open the agent pane"
sleep 1

path=$RP_TMP/bin:$PATH
from_agent() { REX_BLOCK=$agent rex do "$RP_HARNESS" --action "$@" search_path="$path"; }
label_of() { rp_blocks | jq -r --arg b "$1" '.blocks[] | select(.block_id == $b) | .label'; }

# Handoff picks the pane's agent's own thread, not the newer Codex one.
out=$(from_agent beside_handoff to=codex focus=0) || rp_fail "handoff: $out"
block=$(printf '%s' "$out" | jq -r .block_id)
[ "$(printf '%s' "$out" | jq -r .thread)" = cla1 ] || rp_fail "handoff thread: $out"
[ "$(label_of "$block")" = codex ] || rp_fail "handoff label: $(label_of "$block")"
rp_wait "grep -q '^resume cla1 --in codex$' '$log'" || rp_fail "resume not run: $(cat "$log" 2>/dev/null)"

# The same handoff again goes to the open pane instead of replacing it.
out=$(from_agent beside_handoff to=codex focus=0) || rp_fail "second handoff: $out"
[ "$(printf '%s' "$out" | jq -r .block_id)" = "$block" ] || rp_fail "second handoff opened another pane: $out"
[ "$(printf '%s' "$out" | jq -r .note)" = "already open" ] || rp_fail "second handoff note: $out"
[ "$(grep -c 'resume cla1' "$log")" = 1 ] || rp_fail "second handoff ran resume again"

# Same-agent handoffs fork instead of resuming the caller in place. The
# new pane leaves the caller and any other conversation of that type open.
out=$(from_agent beside_handoff to=claude focus=0) || rp_fail "Claude to Claude: $out"
fork_claude=$(printf '%s' "$out" | jq -r .block_id)
[ "$(label_of "$fork_claude")" = "claude 2" ] || rp_fail "Claude fork label: $out"
rp_wait "grep -q '^resume cla1 --fork$' '$log'" || rp_fail "Claude fork not run"
again=$(from_agent beside_handoff to=claude focus=0) || rp_fail "repeat Claude fork"
[ "$(printf '%s' "$again" | jq -r .block_id)" = "$fork_claude" ] || rp_fail "repeat opened another fork"
[ "$(grep -c '^resume cla1 --fork$' "$log")" = 1 ] || rp_fail "fork invoked twice"
rex block close -s "$RP_SESSION" "$fork_claude" || rp_fail "close Claude fork"

ln -s "$(command -v sleep)" "$RP_TMP/bin/codex"
codex_source=$(rex run -s "$RP_SESSION" --shell=none --focus=false --split=right -b "$RP_BLOCK" -c "$repo" \
    --label 'Codex source' --json -- "$RP_TMP/bin/codex" 120 | jq -r '.block_ids[0]') || rp_fail "open Codex source"
from_codex() { REX_BLOCK=$codex_source rex do "$RP_HARNESS" --action "$@" search_path="$path"; }

out=$(from_codex beside_handoff to=claude focus=0) || rp_fail "Codex to Claude: $out"
cross_claude=$(printf '%s' "$out" | jq -r .block_id)
[ "$(printf '%s' "$out" | jq -r .thread)" = cdx1 ] || rp_fail "Codex to Claude source thread: $out"
rp_wait "grep -q '^resume cdx1 --in claude-code$' '$log'" || rp_fail "Codex conversion not run"
rex block close -s "$RP_SESSION" "$cross_claude" || rp_fail "close converted Claude pane"

out=$(from_codex beside_handoff to=codex focus=0) || rp_fail "Codex to Codex: $out"
fork_codex=$(printf '%s' "$out" | jq -r .block_id)
[ "$(label_of "$fork_codex")" = "codex 2" ] || rp_fail "Codex fork label: $out"
rp_wait "grep -q '^resume cdx1 --fork$' '$log'" || rp_fail "Codex fork not run"
[ "$(label_of "$block")" = codex ] || rp_fail "Codex fork replaced the conversion"
cp "$RP_TMP/threads.ndjson" "$RP_TMP/threads.fresh"
sed 's/2099-01-01/2000-01-01/g' "$RP_TMP/threads.fresh" >"$RP_TMP/threads.ndjson"
from_codex beside_handoff to=codex 2>&1 | grep -q 'no conversation of this pane.s agent' ||
    rp_fail "Codex fork chose a stale conversation without an explicit ID"
mv "$RP_TMP/threads.fresh" "$RP_TMP/threads.ndjson"
rex block close -s "$RP_SESSION" "$fork_codex" || rp_fail "close Codex fork"
rex block close -s "$RP_SESSION" "$codex_source" || rp_fail "close fake Codex source"

ln -s "$(command -v sleep)" "$RP_TMP/bin/agy"
agy_source=$(rex run -s "$RP_SESSION" --shell=none --focus=false --split=right -b "$RP_BLOCK" -c "$repo" \
    --label 'agy' --json -- "$RP_TMP/bin/agy" 120 | jq -r '.block_ids[0]') || rp_fail "open agy source"
from_agy() { REX_BLOCK=$agy_source rex do "$RP_HARNESS" --action "$@" search_path="$path"; }

out=$(from_agent beside_handoff to=agy focus=0) || rp_fail "Claude to agy: $out"
cross_agy=$(printf '%s' "$out" | jq -r .block_id)
[ "$(label_of "$cross_agy")" = "agy 2" ] || rp_fail "Claude to agy label: $(label_of "$cross_agy")"
rp_wait "grep -q '^resume cla1 --in antigravity$' '$log'" || rp_fail "Claude to agy conversion not run"
rex block close -s "$RP_SESSION" "$cross_agy" || rp_fail "close converted agy pane"

out=$(from_agy beside_handoff to=claude focus=0) || rp_fail "agy to Claude: $out"
agy_to_claude=$(printf '%s' "$out" | jq -r .block_id)
[ "$(printf '%s' "$out" | jq -r .thread)" = agy1 ] || rp_fail "agy to Claude source thread: $out"
rp_wait "grep -q '^resume agy1 --in claude-code$' '$log'" || rp_fail "agy conversion not run"
rex block close -s "$RP_SESSION" "$agy_to_claude" || rp_fail "close agy converted Claude pane"

out=$(from_agy beside_handoff to=agy focus=0) || rp_fail "agy to agy: $out"
fork_agy=$(printf '%s' "$out" | jq -r .block_id)
[ "$(label_of "$fork_agy")" = "agy 2" ] || rp_fail "agy fork label: $out"
rp_wait "grep -q '^resume agy1 --fork$' '$log'" || rp_fail "agy fork not run"
rex block close -s "$RP_SESSION" "$fork_agy" || rp_fail "close agy fork"
rex block close -s "$RP_SESSION" "$agy_source" || rp_fail "close fake agy source"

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
{"atuin_id":"cla1","session_id":"u-cla1","harness":"claude-code","cwd":"$repo","title":"claude work","updated_at":"$now"}
EOF
out=$(from_agent beside_handoff to=pi focus=0 2>&1) && rp_fail "handoff guessed: $out"
printf '%s' "$out" | grep -q -- "--thread" || rp_fail "ambiguous handoff: $out"

# Claude Code's own record tells them apart, also where CLAUDE_CONFIG_DIR
# keeps it.
pid=$(rex api call com.superlogical.terminal.process \
    "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$agent\",\"args\":{}}" | jq -r .foreground.pid)
start=$(TZ=UTC LC_ALL=C /bin/ps -o lstart= -p "$pid")
mkdir -p "$RP_TMP/claude files/sessions"
printf '{"pid":%s,"sessionId":"u-cla1","procStart":"%s"}\n' "$pid" "$start" >"$RP_TMP/claude files/sessions/$pid.json"
line=$(REX_BLOCK=$agent REX_BESIDE_SCRIPT=$RP_HARNESS PATH=$path CLAUDE_CONFIG_DIR="$RP_TMP/claude files" \
    "$RP_REPO/bin/beside" handoff --no-focus codex) || rp_fail "handoff with CLAUDE_CONFIG_DIR"
[ "$line" = "$(printf '%s\tcodex\tclaude work' "$block")" ] || rp_fail "handoff with CLAUDE_CONFIG_DIR: $line"
mv "$RP_TMP/threads.keep" "$RP_TMP/threads.ndjson"

# Without atuin on the caller's PATH it says so.
out=$(REX_BLOCK=$agent rex do "$RP_HARNESS" --action beside_handoff to=pi search_path="$RP_TMP/nobin" 2>&1)
printf '%s' "$out" | grep -q "atuin is not installed" || rp_fail "no atuin: $out"

# The CLI prints block ID, agent and title.
line=$(REX_BLOCK=$agent REX_BESIDE_SCRIPT=$RP_HARNESS PATH=$path "$RP_REPO/bin/beside" handoff --no-focus codex) ||
    rp_fail "cli handoff"
[ "$line" = "$(printf '%s\tcodex\tclaude work' "$block")" ] || rp_fail "cli output: $line"
# A brief names a local file and hands it to a fresh agent with no Atuin
# executable on its PATH. A path with spaces is a single prompt argument.
mkdir -p "$RP_TMP/brief-bin"
cat >"$RP_TMP/brief-bin/codex" <<EOF
#!/bin/sh
printf '%s\n%s\n%s\n' "\$#" "\$PWD" "\$1" >"$RP_TMP/brief.log"
exec "$(command -v sleep)" 30
EOF
cp "$RP_TMP/brief-bin/codex" "$RP_TMP/brief-bin/claude"
cat >"$RP_TMP/brief-bin/agy" <<EOF
#!/bin/sh
printf '%s\n%s\n%s\n%s\n' "\$#" "\$PWD" "\$1" "\$2" >"$RP_TMP/brief.log"
exec "$(command -v sleep)" 30
EOF
chmod +x "$RP_TMP/brief-bin/codex" "$RP_TMP/brief-bin/claude" "$RP_TMP/brief-bin/agy"
printf '%s\n' 'Continue the fixture.' >"$repo/next steps.md"
brief_action() {
    REX_BLOCK=$agent rex do "$RP_HARNESS" --action beside_handoff \
        search_path="$RP_TMP/brief-bin" focus=0 "$@"
}
for dest in codex claude; do
    rm -f "$RP_TMP/brief.log"
    out=$(brief_action to="$dest" brief="next steps.md") || rp_fail "brief to $dest: $out"
    brief_block=$(printf '%s' "$out" | jq -r .block_id)
    rp_wait "test -s '$RP_TMP/brief.log'" || rp_fail "brief agent did not run"
    [ "$(sed -n '1p' "$RP_TMP/brief.log")" = 1 ] || rp_fail "brief prompt was split"
    [ "$(sed -n '2p' "$RP_TMP/brief.log")" = "$repo" ] || rp_fail "brief cwd"
    grep -Fq "$repo/next steps.md" "$RP_TMP/brief.log" || rp_fail "brief path absent from prompt"
    rex block close -s "$RP_SESSION" "$brief_block" || rp_fail "close brief pane"
done
rm -f "$RP_TMP/brief.log"
out=$(brief_action to=agy brief="next steps.md") || rp_fail "brief to agy: $out"
brief_block=$(printf '%s' "$out" | jq -r .block_id)
rp_wait "test -s '$RP_TMP/brief.log'" || rp_fail "brief agy did not run"
[ "$(sed -n '1p' "$RP_TMP/brief.log")" = 2 ] || rp_fail "agy brief args: $(cat "$RP_TMP/brief.log")"
[ "$(sed -n '2p' "$RP_TMP/brief.log")" = "$repo" ] || rp_fail "agy brief cwd"
[ "$(sed -n '3p' "$RP_TMP/brief.log")" = "--prompt-interactive" ] || rp_fail "agy brief flag"
grep -Fq "$repo/next steps.md" "$RP_TMP/brief.log" || rp_fail "agy brief path absent from prompt"
rex block close -s "$RP_SESSION" "$brief_block" || rp_fail "close agy brief pane"
brief_action to=codex brief=missing.md 2>&1 | grep -q 'not a readable file' || rp_fail "missing brief"
brief_action to=codex brief=. 2>&1 | grep -q 'not a readable file' || rp_fail "directory brief"
brief_action to=codex brief="next steps.md" thread=cla1 2>&1 | grep -q 'mutually exclusive' || rp_fail "brief and thread"

# A CLI relative path is relative to the command's working directory,
# which need not be the directory of the agent in the calling pane.
mkdir -p "$RP_TMP/other folder"
printf '%s\n' "Use this brief." >"$RP_TMP/other folder/next.md"
rm -f "$RP_TMP/brief.log"
out=$(
    cd "$RP_TMP/other folder" || exit 1
    REX_BLOCK=$agent REX_BESIDE_SCRIPT=$RP_HARNESS PATH=$RP_TMP/brief-bin:$PATH \
        "$RP_REPO/bin/beside" handoff --brief next.md --no-focus codex
) || rp_fail "CLI brief: $out"
brief_block=$(printf '%s' "$out" | cut -f1)
rp_wait "test -s '$RP_TMP/brief.log'" || rp_fail "CLI brief agent did not run"
grep -Fq "$RP_TMP/other folder/next.md" "$RP_TMP/brief.log" || rp_fail "CLI brief was resolved in the pane's cwd"
rex block close -s "$RP_SESSION" "$brief_block" || rp_fail "close CLI brief pane"

# Doctor exercises the selected Atuin executable and reports unavailable
# command output independently. A version mismatch is a warning, and its
# inline diagnostic doesn't contain the transcript of the captured thread.
doctor() {
    REX_BLOCK=$agent REX_BESIDE_SCRIPT=$RP_HARNESS PATH=$path "$RP_REPO/bin/beside" doctor
}
out=$(doctor)
printf '%s\n' "$out" | grep -q '^ok    Atuin thread lookup works' || rp_fail "readiness: $out"
printf '%s\n' "$out" | grep -q 'command output capture is off' || rp_fail "output setting: $out"
printf '%s\n' "$out" | grep -q 'claude work' && rp_fail "doctor exposed a thread title"
touch "$RP_TMP/atuin-mismatch"
out=$(doctor)
printf '%s\n' "$out" | grep -q '^WARN  Atuin thread lookup failed: daemon is build 18.26.0, client is build 18.25.1' ||
    rp_fail "mismatch: $out"
printf '%s\n' "$out" | grep -q 'beside handoff --brief FILE AGENT' || rp_fail "mismatch fallback"
rm "$RP_TMP/atuin-mismatch"
touch "$RP_TMP/capture-off" "$RP_TMP/no-fork"
out=$(doctor)
printf '%s\n' "$out" | grep -q '^WARN  Atuin thread capture is off' || rp_fail "capture disabled: $out"
printf '%s\n' "$out" | grep -q '^WARN  Atuin resume --fork is unavailable' || rp_fail "fork capability: $out"
from_agent beside_handoff to=claude thread=cla1 2>&1 | grep -q 'Atuin does not advertise resume --fork' ||
    rp_fail "same-agent handoff with old Atuin"
rm "$RP_TMP/capture-off" "$RP_TMP/no-fork"

# Its usage: an agent for handoff; one of THREAD and --search for resume.
cli() { REX_BLOCK=$agent REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@" 2>/dev/null; }
cli handoff
[ $? -eq 2 ] || rp_fail "handoff without an agent"
cli resume
[ $? -eq 2 ] || rp_fail "resume without a thread"
cli resume x --search y
[ $? -eq 2 ] || rp_fail "resume with THREAD and --search"
cli handoff --search y codex
[ $? -eq 2 ] || rp_fail "handoff took --search"
cli resume --brief file x
[ $? -eq 2 ] || rp_fail "resume took --brief"
cli handoff --thread x --brief file codex
[ $? -eq 2 ] || rp_fail "handoff took both --thread and --brief"
exit 0
