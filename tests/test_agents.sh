#!/bin/sh
# beside_agents lists the other agent panes with their folder, branch,
# whether they share the caller's checkout, and why one is blocked;
# beside agents --peek prints the end of one's screen.
set -u
. "$(dirname "$0")/lib.sh"
# A folder outside any repository (tests/tmp is inside this one).
outside=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/beside-agents.XXXXXX")" && pwd -P)
trap 'rp_session_stop; rm -rf "$outside"' EXIT
rp_session_start

git_q() { git -c user.name=t -c user.email=t@example.com "$@" >/dev/null 2>&1; }
mkdir -p "$RP_TMP/repo" "$outside/plain" "$RP_TMP/bin"
git_q -C "$RP_TMP/repo" init -b main
git_q -C "$RP_TMP/repo" commit --allow-empty -m start
git_q -C "$RP_TMP/repo" worktree add -b side "$RP_TMP/wt b"
# A fake agent: sleep, started under the name claude.
ln -s "$(command -v sleep)" "$RP_TMP/bin/claude"
# Started directly, as agents are, not through rex-beside's run.sh.
fake() { rex run -s "$RP_SESSION" --shell=none --focus=false --split=right -b "$RP_BLOCK" -c "$1" --label "$2" -- "$3" 60 >/dev/null || rp_fail "open $2"; }
fake "$RP_TMP/repo" a1 "$RP_TMP/bin/claude"
fake "$RP_TMP/wt b" a2 "$RP_TMP/bin/claude"
fake "$outside/plain" a3 "$RP_TMP/bin/claude"
fake "$RP_TMP/repo" notagent sleep
# Script agents (gemini, aider) run under an interpreter: Rex reports python3.
printf '#!/usr/bin/env python3\nimport time\ntime.sleep(60)\n' >"$RP_TMP/bin/aider"
chmod +x "$RP_TMP/bin/aider"
fake "$RP_TMP/repo" a4 "$RP_TMP/bin/aider"
sleep 1

# The report shows folders under the home folder as ~/...
short=$(printf '%s' "$RP_TMP" | sed "s|^$HOME/|~/|")
report() { rp_do beside_agents cwd="$1" | jq -r .report | grep -F -e "$short" -e "$outside" ; }
out=$(report "$RP_TMP/repo")
tab=$(printf '\t')
printf '%s\n' "$out" | grep -q "^claude${tab}[a-z]*${tab}[^${tab}]*${tab}[^${tab}]*/repo${tab}main${tab}SAME CHECKOUT${tab}${tab}$" ||
    rp_fail "same checkout line: $out"
printf '%s\n' "$out" | grep -q "/wt b${tab}side${tab}same repo, own worktree${tab}${tab}$" || rp_fail "worktree line: $out"
printf '%s\n' "$out" | grep -q "/plain${tab}${tab}${tab}${tab}$" || rp_fail "plain line: $out"
printf '%s\n' "$out" | grep -q "^aider${tab}.*/repo${tab}main${tab}SAME CHECKOUT${tab}${tab}$" || rp_fail "script agent: $out"
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 4 ] || rp_fail "expected 4 agents under the test folder: $out"
[ "$(printf '%s\n' "$out" | head -1 | awk -F "$tab" '{ print $6 }')" = "SAME CHECKOUT" ] || rp_fail "SAME CHECKOUT not first: $out"

# From outside a repo, nothing shares the caller's checkout.
out=$(report "$outside/plain")
# Only the relation column counts: the checkout's own path may say "worktree".
printf '%s\n' "$out" | awk -F "$tab" '$6 != ""' | grep -q . && rp_fail "relation from a plain folder: $out"

# git comes from the caller's PATH, as every other program does.
mkdir -p "$RP_TMP/gitbin"
real_git=$(command -v git)
printf '#!/bin/sh\necho used >>"%s"\nexec "%s" "$@"\n' "$RP_TMP/git.log" "$real_git" >"$RP_TMP/gitbin/git"
chmod +x "$RP_TMP/gitbin/git"
rp_do beside_agents cwd="$RP_TMP/repo" search_path="$RP_TMP/gitbin:$PATH" >/dev/null || rp_fail "agents with search_path"
[ -s "$RP_TMP/git.log" ] || rp_fail "git wasn't taken from search_path"

# An agent that reports it is blocked, and why (OSC 7501, msg in base64),
# then waits with screen output to peek at. bash named claude keeps the
# name while it runs only builtins.
mkdir -p "$RP_TMP/bin2" "$outside/blocked"
ln -s "$(command -v bash)" "$RP_TMP/bin2/claude"
# shellcheck disable=SC2016 # expanded by the agent's bash
script='printf "\033]7501;state=blocked:kind=permission:msg=%s\033\\" "$(printf "waiting for approval to run git checkout" | base64)"
for i in {1..30}; do echo "peek line $i"; done
read -r _'
peek_block=$(rex run -s "$RP_SESSION" --shell=none --focus=false --split=right -b "$RP_BLOCK" \
    -c "$outside/blocked" --label blocked --json -- "$RP_TMP/bin2/claude" -c "$script" | jq -r '.block_id // .block_ids[0]') ||
    rp_fail "open blocked"
rp_wait "rp_do beside_agents cwd='$outside/blocked' | jq -r .report | grep -q '/blocked${tab}.*waiting'" ||
    rp_fail "blocked agent not listed: $(report "$outside/blocked")"
out=$(report "$outside/blocked" | grep /blocked)
printf '%s\n' "$out" | grep -Eq "^claude${tab}blocked${tab}.*${tab}[0-9]+[smhd]${tab}waiting for approval to run git checkout$" ||
    rp_fail "blocked line: $out"

# --peek by block ID and by row number: the screen's last 20 lines.
cli() { (cd "$outside/blocked" && REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"); }
want=$(for i in $(seq 11 30); do echo "peek line $i"; done)
out=$(cli agents --peek "$peek_block") || rp_fail "peek by block: $out"
[ "$out" = "$want" ] || rp_fail "peek by block printed: $out"
# This test's own folder: tests running at once list their agents too.
row=$(cli agents | grep -nF "$(basename "$outside")/blocked" | cut -d: -f1)
out=$(cli agents --peek "$row") || rp_fail "peek row $row: $out"
[ "$out" = "$want" ] || rp_fail "peek row $row printed: $out"
cli agents | grep -q "^$row  *claude  *blocked  *[0-9][0-9]*[smhd] .*  waiting for approval to run git checkout$" ||
    rp_fail "listing: $(cli agents)"
cli agents --peek 9999 2>/dev/null; [ $? -eq 2 ] || rp_fail "peek at no agent did not exit 2"
cli agents --peek "$RP_BLOCK" 2>/dev/null; [ $? -eq 2 ] || rp_fail "peek at a non-agent pane did not exit 2"
cli agents --peek 2>/dev/null; [ $? -eq 2 ] || rp_fail "peek without a target did not exit 2"
exit 0
