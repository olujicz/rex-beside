#!/bin/sh
# Reviews: beside_review opens a review tool beside the caller and
# beside_review_comments hands its comments back. tests/fake_review.sh
# stands in for the tool, so tuicr isn't needed.
set -u
. "$(dirname "$0")/lib.sh"
# A folder outside any git repository (tests/tmp is inside this one).
PLAIN=$(mktemp -d "${TMPDIR:-/tmp}/beside-plain.XXXXXX") || exit 1
trap 'rp_session_stop; rm -rf "$PLAIN"' EXIT
rp_session_start

F=$RP_TMP/f
REPO=$RP_TMP/repo
mkdir -p "$F" "$REPO"
fake="'sh', '$RP_REPO/tests/fake_review.sh'"
H=$(rp_harness_with fake "{ review_tool = { name = 'fake',
    open = { $fake, 'open', '$F', '{scope}' },
    comments = { $fake, 'comments', '$F' },
    scopes = { worktree = { 'worktree' }, commits = { 'commits', '{revset}' } } } }")
# rd ACTION ARGS...: the action from the fake-tool harness, from the repo.
rd() {
    a=$1; shift
    REX_BLOCK=$RP_BLOCK rex do "$H" --action "$a" cwd="$REPO" search_path="$PATH" "$@"
}
focused() { rp_view | jq -r --arg w "$RP_WINDOW" '.windows[] | select(.window_id == $w) | .focused_block_id'; }
review_id() { rp_blocks | jq -r --arg w "$RP_WINDOW" '.blocks[] | select(.window_id == $w and .label == "review") | .block_id'; }
# quit: the user quits the review; waits for its pane to close.
quit() {
    : >"$F/quit"
    rp_wait "[ \"\$(rp_count_label review)\" = 0 ]" 10 || rp_fail "review pane didn't close"
}

(cd "$REPO" && git init -q && echo a >a.txt && git add -A &&
    git -c user.name=t -c user.email=t@t commit -qm one && echo b >>a.txt) || rp_fail "repo setup"

# It opens one pane labelled review, runs the tool on the worktree, and
# takes focus.
out=$(rd beside_review) || rp_fail "beside_review failed: $out"
rp_wait "[ -s '$F/args' ]" 10 || rp_fail "the tool never ran"
[ "$(cat "$F/args")" = worktree ] || rp_fail "tool args: $(cat "$F/args")"
[ "$(rp_count_label review)" = 1 ] || rp_fail "expected one review pane"
[ "$(focused)" = "$(review_id)" ] || rp_fail "review pane not focused"
printf '%s' "$out" | jq -e '.tool == "fake"' >/dev/null || rp_fail "result: $out"

# While it's open, if_closed says so instead of reading.
out=$(rd beside_review_comments if_closed=1) || rp_fail "comments if_closed failed: $out"
printf '%s' "$out" | jq -e --arg b "$(review_id)" '.open == true and .block_id == $b' >/dev/null ||
    rp_fail "if_closed while open: $out"

# The user comments and quits: the comments come back as text and JSON.
cat >"$F/result.json" <<'EOF'
{"status":"ok","reviewed_files":1,"files":2,"comments":[
 {"path":"a.txt","start_line":2,"side":"new","body":"Why b?"},
 {"body":"Otherwise fine."}]}
EOF
quit
out=$(rd beside_review_comments if_closed=1) || rp_fail "comments failed: $out"
printf '%s' "$out" | jq -e '.status == "ok"' >/dev/null || rp_fail "status: $out"
[ "$(printf '%s' "$out" | jq -r .text)" = "Reviewed 1 of 2 files, 2 comments.

(review)
Otherwise fine.

a.txt:2 (new)
Why b?" ] || rp_fail "text: $(printf '%s' "$out" | jq -r .text)"
printf '%s' "$out" | jq -e '.json | fromjson | .comments | length == 2' >/dev/null || rp_fail "json: $out"
rm -f "$F/result.json" "$F/args"

# focus=0 keeps focus here; commits pass the revset; a second review
# replaces the first pane.
rd beside_review focus=0 >/dev/null || rp_fail "focus=0 review failed"
rp_wait "[ -s '$F/args' ]" 10 || rp_fail "the tool never ran (focus=0)"
[ "$(focused)" = "$RP_BLOCK" ] || rp_fail "focus=0 moved focus"
rm -f "$F/args"
rd beside_review scope=commits revset=HEAD~1..HEAD focus=0 >/dev/null || rp_fail "commits review failed"
rp_wait "[ -s '$F/args' ]" 10 || rp_fail "the tool never ran (commits)"
[ "$(tr '\n' ' ' <"$F/args")" = "commits HEAD~1..HEAD " ] || rp_fail "commits args: $(cat "$F/args")"
[ "$(rp_count_label review)" = 1 ] || rp_fail "a second review left two panes"

# Quitting with nothing done: nothing reviewed, not an error.
quit
out=$(rd beside_review_comments) || rp_fail "nothing reviewed failed: $out"
printf '%s' "$out" | jq -e '.status == "nothing_reviewed"' >/dev/null || rp_fail "nothing reviewed: $out"

# Comments that can't be read are an error with the tool's message.
: >"$F/broken"
err=$(rd beside_review_comments 2>&1) && rp_fail "broken comments succeeded"
case $err in *"couldn't read the review comments from fake: broken"*) ;; *) rp_fail "broken message: $err" ;; esac
rm -f "$F/broken"

# Unknown spec: --staged where the tool has no staged scope.
err=$(rd beside_review scope=staged 2>&1) && rp_fail "staged review succeeded"
case $err in *"fake can't review staged changes"*) ;; *) rp_fail "staged message: $err" ;; esac

# No review opened for a repo; not a repository; no tool installed.
REPO2=$RP_TMP/repo2
mkdir -p "$REPO2" || rp_fail "repo2 mkdir"
(cd "$REPO2" && git init -q) || rp_fail "repo2 setup"
err=$(REX_BLOCK=$RP_BLOCK rex do "$H" --action beside_review_comments cwd="$REPO2" 2>&1) &&
    rp_fail "comments without a review succeeded"
case $err in *"no review that rex-beside opened for $REPO2"*) ;; *) rp_fail "no review message: $err" ;; esac
before=$(rp_count_label review)
err=$(REX_BLOCK=$RP_BLOCK rex do "$H" --action beside_review cwd="$PLAIN" search_path="$PATH" 2>&1) &&
    rp_fail "review outside a repo succeeded"
case $err in *"$PLAIN is not in a git or jj repository"*) ;; *) rp_fail "not a repo message: $err" ;; esac
[ "$(rp_count_label review)" = "$before" ] || rp_fail "a pane opened outside a repo"
T=$(rp_harness_with tuicr "{ review_tool = 'tuicr' }")
err=$(REX_BLOCK=$RP_BLOCK rex do "$T" --action beside_review cwd="$REPO" search_path=/nonexistent 2>&1) &&
    rp_fail "review without tuicr succeeded"
case $err in *"review tool not found: tuicr"*) ;; *) rp_fail "no tuicr message: $err" ;; esac

# ---- The beside command ----------------------------------------------------
# rv ARGS...: beside with the fake-tool harness, from the repo.
rv() { (cd "$REPO" && REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$H "$RP_REPO/bin/beside" "$@"); }
two='{"status":"ok","comments":[{"path":"a.txt","start_line":1,"body":"One"},{"body":"Two"}]}'
rm -f "$F/args" "$F/result.json" "$F/quit"

# --review prints the pane's block ID.
out=$(rv review --no-focus) || rp_fail "--review failed: $out"
printf '%s\n' "$out" | grep -qx 'block:[0-9a-f-]*' || rp_fail "--review output: $out"
quit

# -w waits for the user, then prints the comments.
rv review -w --no-focus >"$RP_TMP/w.out" 2>"$RP_TMP/w.err" &
pid=$!
rp_wait "[ \"\$(rp_count_label review)\" = 1 ]" 10 || rp_fail "-w opened no pane"
printf '%s' "$two" >"$F/result.json"
quit
wait "$pid" || rp_fail "--review -w exited $?: $(cat "$RP_TMP/w.err")"
[ "$(sed -n 1p "$RP_TMP/w.out")" = "2 comments." ] || rp_fail "-w output: $(cat "$RP_TMP/w.out")"

# --json prints the result object.
rv review -w --json --no-focus >"$RP_TMP/j.out" &
pid=$!
rp_wait "[ \"\$(rp_count_label review)\" = 1 ]" 10 || rp_fail "--json opened no pane"
quit
wait "$pid" || rp_fail "--review -w --json failed"
jq -e '.status == "ok" and (.comments | length) == 2' "$RP_TMP/j.out" >/dev/null ||
    rp_fail "--json output: $(cat "$RP_TMP/j.out")"

# --timeout runs out while the review is open: 75, and how to resume.
rv review -w --timeout 1 --no-focus >/dev/null 2>"$RP_TMP/t.err"
[ $? -eq 75 ] || rp_fail "--timeout did not exit 75"
grep -q "the review is still open; run beside review --comments -w to keep waiting" "$RP_TMP/t.err" ||
    rp_fail "--timeout message: $(cat "$RP_TMP/t.err")"
# --timeout 0 only looks: no rex wait --for 0s, which rex refuses.
mkdir -p "$RP_TMP/logrex"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s"\nexec "%s" "$@"\n' "$RP_TMP/rex.log" "$(command -v rex)" >"$RP_TMP/logrex/rex"
chmod +x "$RP_TMP/logrex/rex"
PATH=$RP_TMP/logrex:$PATH rv review --comments -w --timeout 0 >/dev/null 2>&1
[ $? -eq 75 ] || rp_fail "--timeout 0 did not exit 75"
grep -q -- '--for 0s' "$RP_TMP/rex.log" && rp_fail "--timeout 0 ran rex wait --for 0s"
# review --comments without -w reads what is there so far.
[ "$(rv review --comments | sed -n 1p)" = "2 comments." ] || rp_fail "--review-comments while open"
rv review --comments -w >"$RP_TMP/r.out" &
pid=$!
sleep 1
kill -0 "$pid" 2>/dev/null || rp_fail "--review-comments -w didn't wait"
quit
wait "$pid" || rp_fail "--review-comments -w failed"
[ "$(sed -n 1p "$RP_TMP/r.out")" = "2 comments." ] || rp_fail "resumed output: $(cat "$RP_TMP/r.out")"

# Comments that can't be read: exit 1 with the tool's message.
: >"$F/broken"
err=$(rv review --comments 2>&1) && rp_fail "broken --review-comments succeeded"
case $err in *broken*) ;; *) rp_fail "broken CLI message: $err" ;; esac
rm -f "$F/broken" "$F/result.json"

# Nothing reviewed: exit 0 and say so.
rv review -w --no-focus >"$RP_TMP/n.out" &
pid=$!
rp_wait "[ \"\$(rp_count_label review)\" = 1 ]" 10 || rp_fail "nothing-reviewed run opened no pane"
quit
wait "$pid" || rp_fail "nothing reviewed exited non-zero"
grep -q "^Nothing reviewed: " "$RP_TMP/n.out" || rp_fail "nothing reviewed output: $(cat "$RP_TMP/n.out")"

# --turn: only what changed since the prompt the hook noted for this pane.
err=$(rv review --turn 2>&1) && rp_fail "--turn without a noted prompt succeeded"
case $err in *"no prompt was noted for this pane"*) ;; *) rp_fail "--turn message: $err" ;; esac
mkdir -p "$RP_TMP/hookbin" && ln -s "$RP_REPO/bin/beside" "$RP_TMP/hookbin/beside"
(cd "$REPO" && REX_BLOCK=$RP_BLOCK PATH=$RP_TMP/hookbin:$PATH "$RP_REPO/hooks/turn-start.sh")
err=$(rv review --turn 2>&1) && rp_fail "--turn without changes succeeded"
case $err in *"nothing changed since the last prompt"*) ;; *) rp_fail "--turn unchanged: $err" ;; esac
echo turn >"$REPO/turn.txt"
rm -f "$F/args"
rv review --turn --no-focus >/dev/null || rp_fail "--turn failed"
rp_wait "[ -s '$F/args' ]" 10 || rp_fail "the tool never ran (--turn)"
[ "$(sed -n 1p "$F/args")" = commits ] || rp_fail "--turn args: $(cat "$F/args")"
[ "$(git -C "$REPO" diff --name-only "$(sed -n 2p "$F/args")")" = turn.txt ] ||
    rp_fail "--turn range: $(cat "$F/args")"
quit
rm "$REPO/turn.txt"
rv review --turn --staged >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--turn with --staged"

# The recorded tuicr output decodes and maps as the unit tests expect.
cat >"$RP_TMP/fixture.lua" <<EOF
package.path = "$RP_REPO/lua/?.lua;$RP_REPO/lua/?/init.lua;" .. package.path
local I = require("rex-beside")._internal
local function read(name)
    local f = assert(io.open("$RP_REPO/tests/fixtures/tuicr/" .. name))
    local text = f:read("*a")
    f:close()
    return rex.json.decode(text)
end
local rows = read("list.json")
local record = { scope = "worktree", opened_at = "2026-11-29T17:00:00" }
local res = I.tuicr_result(I.tuicr_session(rows, record), read("comments.json"), record, false)
return res.status .. " " .. #res.comments .. " " .. res.reviewed_files .. "/" .. res.files
EOF
out=$(rex do "$RP_TMP/fixture.lua") || rp_fail "fixture script failed: $out"
[ "$out" = '"ok 5 1/3"' ] || rp_fail "fixture mapping: $out"

# ---- Two reviews of one repo in one session ---------------------------------
# A review open in another tab keeps its record: the first one is still
# tracked, and its comments are read by its block.
rm -f "$F/args" "$F/quit" "$F/result.json"
W2=$(rex window new -s "$RP_SESSION" --focus=false -c "$REPO" --json | jq -r '.block_ids[0]')
A=$(rd beside_review focus=0 | jq -r .block_id)
rp_wait "[ -s '$F/args' ]" 10 || rp_fail "first review never ran"
rm -f "$F/args"
B=$(REX_BLOCK=$W2 rex do "$H" --action beside_review cwd="$REPO" search_path="$PATH" focus=0 | jq -r .block_id)
rp_wait "[ -s '$F/args' ]" 10 || rp_fail "second review never ran"
[ "$A" != "$B" ] || rp_fail "both reviews got one pane"
REX_BLOCK=$RP_BLOCK rex do "$H" --action beside_status label=review | jq -r .report | grep -q "$A" || rp_fail "the first review is no longer tracked"
out=$(rd beside_review_comments block="$A" if_closed=1)
printf '%s' "$out" | jq -e --arg a "$A" '.open == true and .block_id == $a' >/dev/null ||
    rp_fail "first review by block: $out"
printf '%s' "$two" >"$F/result.json"
rex block close -s "$RP_SESSION" "$A" >/dev/null 2>&1
rp_wait "! rd beside_review_comments block='$A' if_closed=1 | grep -q '\"open\":true'" 10 ||
    rp_fail "the first review still looks open"
out=$(rd beside_review_comments block="$A" if_closed=1) || rp_fail "comments of the closed first review: $out"
printf '%s' "$out" | jq -e '.status == "ok"' >/dev/null || rp_fail "first review's comments: $out"
# By block, the review's own repository is read, wherever the caller is.
out=$(REX_BLOCK=$RP_BLOCK rex do "$H" --action beside_review_comments cwd="$PLAIN" search_path="$PATH" block="$A" 2>&1) ||
    rp_fail "comments by block from outside the repository: $out"
printf '%s' "$out" | jq -e '.status == "ok"' >/dev/null || rp_fail "comments by block from outside: $out"
out=$(REX_BLOCK=$W2 rex do "$H" --action beside_review_comments cwd="$REPO" search_path="$PATH" if_closed=1)
printf '%s' "$out" | jq -e --arg b "$B" '.open == true and .block_id == $b' >/dev/null || rp_fail "second review: $out"
rex block close -s "$RP_SESSION" "$B" >/dev/null 2>&1
rm -f "$F/result.json" "$F/args"

# ---- A tool that fails ------------------------------------------------------
# Its pane stays open with the error, and that is reported, never "nothing
# reviewed".
: >"$F/fail"
out=$(rv review -w --no-focus 2>&1)
rc=$?
[ "$rc" -eq 1 ] || rp_fail "a failing tool exited $rc: $out"
case $out in *"fake exited with an error; see the review pane"*) ;; *) rp_fail "failing tool message: $out" ;; esac
rm -f "$F/fail"
rv close review 2>/dev/null

# ---- leaf, the default ------------------------------------------------------
# A fake leaf: the reader's usage for --help; diff writes its arguments and
# waits for quit; comments --json prints L/comments.json. Comments written
# before the review opened, or on another diff, aren't the review's.
L=$RP_TMP/leaf
mkdir -p "$L/bin"
cat >"$L/bin/leaf" <<EOF
#!/bin/sh
case \${1:-} in
    --help) echo 'Usage: leaf [open] [file.pdf | file.md]' ;;
    diff) shift; printf '%s\n' "\$@" >"$L/args"; while [ ! -e "$L/quit" ]; do sleep 0.1; done; rm -f "$L/quit" ;;
    comments) cat "$L/comments.json" ;;
esac
EOF
chmod +x "$L/bin/leaf"
real=$(cd "$REPO" && pwd -P)
printf '[{"key":"diff:git:%s:working","id":3,"file":"a.txt","side":"new","start_line":1,"end_line":1,"state":"draft","body":"Earlier."}]\n' \
    "$real" >"$L/comments.json"
plain=$(rp_harness_with plain "{}")
rl() {
    a=$1; shift
    REX_BLOCK=$RP_BLOCK rex do "$plain" --action "$a" cwd="$REPO" search_path="$L/bin:$PATH" "$@"
}
out=$(rl beside_review scope=staged focus=0) || rp_fail "leaf review failed: $out"
printf '%s' "$out" | jq -e '.tool == "leaf"' >/dev/null || rp_fail "leaf isn't the default: $out"
rp_wait "[ -s '$L/args' ]" 10 || rp_fail "leaf diff never ran"
[ "$(cat "$L/args")" = --staged ] || rp_fail "leaf args: $(cat "$L/args")"
cat >"$L/comments.json" <<EOF
[{"key":"diff:git:$real:working","id":3,"file":"a.txt","side":"new","start_line":1,"end_line":1,"state":"draft","body":"Earlier."},
 {"key":"diff:git:$real:staged","id":4,"file":"a.txt","side":"new","start_line":2,"end_line":2,"state":"draft","body":"Why b?"},
 {"key":"diff:git:/elsewhere:staged","id":5,"file":"x","side":"new","start_line":1,"end_line":1,"state":"draft","body":"Not here."}]
EOF
: >"$L/quit"
rp_wait "[ \"\$(rp_count_label review)\" = 0 ]" 10 || rp_fail "leaf review pane didn't close"
out=$(rl beside_review_comments) || rp_fail "leaf comments failed: $out"
[ "$(printf '%s' "$out" | jq -r .text)" = "1 comment.

a.txt:2 (new)
Why b?" ] || rp_fail "leaf text: $(printf '%s' "$out" | jq -r .text)"

# ---- leaf review: a verdict and the whole review ---------------------------
# A leaf whose usage has leaf review opens there with a result file, which
# the fake fills from LR/outcome.json when it quits.
LR=$RP_TMP/leafreview
mkdir -p "$LR/bin"
cat >"$LR/bin/leaf" <<EOF
#!/bin/sh
case \${1:-} in
    --help) printf '%s\n' 'Usage: leaf [open] [file.pdf | file.md]' '       leaf review [--wait | --print] [diff options] [source]' ;;
    review) shift; printf '%s\n' "\$@" >"$LR/args"; [ "\$1" = --result ] || exit 9
        while [ ! -e "$LR/quit" ]; do sleep 0.1; done; rm -f "$LR/quit"
        [ ! -e "$LR/outcome.json" ] || cp "$LR/outcome.json" "\$2" ;;
    comments) echo '[]' ;;
esac
EOF
chmod +x "$LR/bin/leaf"
rr() {
    a=$1; shift
    REX_BLOCK=$RP_BLOCK rex do "$plain" --action "$a" cwd="$REPO" search_path="$LR/bin:$PATH" "$@"
}
lr_quit() {
    : >"$LR/quit"
    rp_wait "[ \"\$(rp_count_label review)\" = 0 ]" 10 || rp_fail "leaf review pane didn't close ($1)"
}
out=$(rr beside_review scope=branch base=main focus=0) || rp_fail "leaf review failed: $out"
rp_wait "[ -s '$LR/args' ]" 10 || rp_fail "leaf review never ran"
result=$(sed -n 2p "$LR/args")
case $result in */reviews/*/result.json) ;; *) rp_fail "result file: $result" ;; esac
[ "$(sed -n '3,$p' "$LR/args" | tr '\n' ' ')" = "--base main " ] ||
    rp_fail "leaf review args: $(cat "$LR/args")"
printf '%s' '{"outcome":"sent","verdict":"request_changes","text":"# Review: changes requested\n\n1. a.txt\n"}' >"$LR/outcome.json"
lr_quit verdict
out=$(rr beside_review_comments) || rp_fail "leaf review comments failed: $out"
[ "$(printf '%s' "$out" | jq -r .text)" = "Verdict: changes requested.

# Review: changes requested

1. a.txt" ] || rp_fail "leaf review text: $(printf '%s' "$out" | jq -r .text)"
printf '%s' "$out" | jq -e '.json | fromjson | .verdict == "changes_requested"' >/dev/null ||
    rp_fail "leaf review json: $out"
# Closed without a verdict or a comment: nothing reviewed. The earlier
# review's result file goes with its record.
rm -f "$LR/outcome.json" "$LR/args"
rr beside_review focus=0 >/dev/null || rp_fail "second leaf review failed"
rp_wait "[ -s '$LR/args' ]" 10 || rp_fail "second leaf review never ran"
[ ! -e "$result" ] || rp_fail "the earlier result file stayed"
lr_quit closed
out=$(rr beside_review_comments) || rp_fail "closed leaf review comments failed: $out"
printf '%s' "$out" | jq -e '.status == "nothing_reviewed"' >/dev/null || rp_fail "closed leaf review: $out"

# ---- jj: a Jujutsu repository without Git ----------------------------------
# A fake jj says PLAIN is its root; staged changes are refused there.
mkdir -p "$LR/jj"
# shellcheck disable=SC2016 # $1 is for the fake jj, not this shell
printf '#!/bin/sh\n[ "$1" = root ] && pwd -P\n' >"$LR/jj/jj"
chmod +x "$LR/jj/jj"
rj() {
    a=$1; shift
    REX_BLOCK=$RP_BLOCK rex do "$plain" --action "$a" cwd="$PLAIN" search_path="$LR/jj:$LR/bin:$PATH" "$@"
}
out=$(rj beside_review scope=staged focus=0 2>&1) && rp_fail "staged in jj worked: $out"
case $out in *"jj has no staging area"*) ;; *) rp_fail "staged in jj: $out" ;; esac
rm -f "$LR/args"
out=$(rj beside_review focus=0) || rp_fail "jj review failed: $out"
rp_wait "[ -s '$LR/args' ]" 10 || rp_fail "jj review never ran"
lr_quit jj
rj beside_review_comments >/dev/null || rp_fail "jj review comments failed"
# Without jj, PLAIN is in no repository.
out=$(REX_BLOCK=$RP_BLOCK rex do "$plain" --action beside_review cwd="$PLAIN" search_path="$LR/bin:/usr/bin:/bin" 2>&1) &&
    rp_fail "review outside a repository worked: $out"
case $out in *"is not in a git or jj repository"*) ;; *) rp_fail "outside a repository: $out" ;; esac

exit 0
