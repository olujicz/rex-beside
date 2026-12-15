#!/bin/sh
# Tests for the bin/beside wrapper.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

cli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }
dump=$RP_TMP/argv.json
nl=$(printf 'two\nlines')
tab=$(printf 'tab\there')
ctl=$(printf 'esc\033[1m bell\a ff\f')

# Arguments reach the program unchanged.
# shellcheck disable=SC2016 # literal $HOME on purpose
out=$(cli run dump -- sh "$RP_REPO/tests/argv_dump.sh" "$dump" \
    'a b' '"q"' "it's" '$HOME' 'back\slash' "$nl" "$tab" "$ctl" 'žćč 🚀' '') || rp_fail "rex-beside failed: $out"
rp_wait "[ -s '$dump' ]" 10 || rp_fail "the command never ran"
expected=$(jq -n --args '$ARGS.positional' -- 'a b' '"q"' "it's" '$HOME' 'back\slash' "$nl" "$tab" "$ctl" 'žćč 🚀' '')
[ "$(jq -c . "$dump")" = "$(printf '%s' "$expected" | jq -c .)" ] ||
    rp_fail "argv changed: $(jq -c . "$dump")"

# It prints the new block ID on one line.
printf '%s\n' "$out" | grep -qx 'block:[0-9a-f-]*' || rp_fail "output is not a block ID: $out"

# -k reaches the action (the pane outlives its command), and options may
# also follow the label. Without -k the same pane closes.
cli run after -k -- true >/dev/null || rp_fail "options after the label rejected"
cli run unkept -- true >/dev/null || rp_fail "pane without -k"
rp_wait "[ \"\$(rp_count_label unkept)\" = 0 ]" 10 || rp_fail "a pane without -k stayed open"
[ "$(rp_count_label after)" = 1 ] || rp_fail "-k did not keep the pane open"

# Backslashes survive with gawk too, when it is installed.
if command -v gawk >/dev/null 2>&1; then
    mkdir -p "$RP_TMP/gawk" && ln -sf "$(command -v gawk)" "$RP_TMP/gawk/awk"
    gdump=$RP_TMP/gargv.json
    PATH="$RP_TMP/gawk:$PATH" cli run gdump -- sh "$RP_REPO/tests/argv_dump.sh" "$gdump" 'a\nb' 'c\d' >/dev/null ||
        rp_fail "gawk run failed"
    rp_wait "[ -s '$gdump' ]" 10 || rp_fail "gawk command never ran"
    [ "$(jq -c . "$gdump")" = "$(jq -nc --args '$ARGS.positional' -- 'a\nb' 'c\d')" ] ||
        rp_fail "gawk changed argv: $(jq -c . "$gdump")"
fi

# -p takes right or below and reaches the action.
cli run -p below placed -- sleep 60 >/dev/null || rp_fail "-p below failed"
place=$(jq -r --arg w "$RP_SESSION" '[.[] | select(.session_id == $w and .place == "below")] | length' "$XDG_STATE_HOME/rex-beside/panes.json")
[ "$place" = 1 ] || rp_fail "-p below did not reach the state: $(cat "$XDG_STATE_HOME/rex-beside/panes.json")"
cli close placed
cli run -p left x -- true 2>/dev/null
[ $? -eq 2 ] || rp_fail "-p left accepted"
cli run -p 2>/dev/null
[ $? -eq 2 ] || rp_fail "-p without a value accepted"
cli status -p right 2>/dev/null
[ $? -eq 2 ] || rp_fail "--status took -p"
# Only run and watch take -p hidden, and a progress bar can't be hidden.
for args in "show -p hidden x.md" "view -p hidden x.pdf" "edit -p hidden x.txt" "review -p hidden"; do
    # shellcheck disable=SC2086 # split on purpose
    err=$(cli $args 2>&1)
    [ $? -eq 2 ] || rp_fail "$args was accepted"
    case $err in *"only run, watch and move take -p hidden"*) ;; *) rp_fail "$args: $err" ;; esac
done
err=$(cli watch w -p hidden --bar -- true 2>&1)
[ $? -eq 2 ] || rp_fail "watch --bar -p hidden was accepted"
case $err in *"can't be hidden"*) ;; *) rp_fail "watch --bar -p hidden: $err" ;; esac
# move needs a label and -p; it takes no other options.
for args in "move" "move x" "move -p right" "move x -p left" "move x -p right --force" "move x -p right -k"; do
    # shellcheck disable=SC2086 # split on purpose
    cli $args >/dev/null 2>&1
    [ $? -eq 2 ] || rp_fail "$args was accepted"
done
err=$(cli move nope -p right 2>&1)
[ $? -eq 1 ] || rp_fail "move of a missing pane: exit status"
case $err in *"no pane labelled nope that rex-beside opened in this tab"*) ;; *) rp_fail "move nope: $err" ;; esac

# The command finds programs on the caller's PATH.
mkdir -p "$RP_TMP/pbin"
printf '#!/bin/sh\necho from-caller-path\n' >"$RP_TMP/pbin/beside-t-prog"
chmod +x "$RP_TMP/pbin/beside-t-prog"
out=$(PATH="$RP_TMP/pbin:$PATH" cli run -w pathtest -- beside-t-prog 2>/dev/null) || rp_fail "caller's PATH: exit status"
[ "$out" = from-caller-path ] || rp_fail "caller's PATH: $out"

# -w waits, prints what the pane shows and exits with the command's status.
out=$(TMPDIR=$RP_TMP cli run -w waited -- sh -c 'echo first; sleep 1; echo "last line"; exit 3')
status=$?
[ $status -eq 3 ] || rp_fail "-w exit status $status, want 3"
[ "$out" = "$(printf 'first\nlast line')" ] || rp_fail "-w output: $out"
[ "$(rp_count_label waited)" = 1 ] || rp_fail "-w did not keep the pane open"
[ -z "$(find "$RP_TMP" -maxdepth 1 -name 'beside.*')" ] || rp_fail "-w left its temp folder"

# Shell syntax and status 0.
out=$(cli run -w waited -- sh -c 'printf "%s\n" a b | wc -l | tr -d " "') || rp_fail "-w with status 0 failed"
[ "$out" = 2 ] || rp_fail "-w pipeline output: $out"

# A command that exits at once still reports its status.
cli run -w quick -- sh -c 'exit 5' >/dev/null
status=$?
[ $status -eq 5 ] || rp_fail "-w quick exit status $status, want 5"

# Closing the pane while waiting ends the wait with an error.
errf=$RP_TMP/closed.err
cli run -w closing -- sleep 60 >/dev/null 2>"$errf" &
waiter=$!
rp_wait "[ \"\$(rp_count_label closing)\" = 1 ]" 10 || rp_fail "no pane to close"
id=$(rp_blocks | jq -r --arg w "$RP_WINDOW" '.blocks[] | select(.window_id == $w and .label == "closing") | .block_id')
REX_BLOCK=$RP_BLOCK rex block close "$id" >/dev/null || rp_fail "cannot close $id"
wait $waiter
status=$?
[ $status -eq 1 ] || rp_fail "closed pane: exit $status, want 1"
grep -q "closed before the command finished" "$errf" || rp_fail "closed pane message: $(cat "$errf")"

# Outside Rex the command runs here; -w keeps its status.
[ "$(env -u REX_BLOCK "$RP_REPO/bin/beside" run x -- echo hi)" = hi ] || rp_fail "outside Rex did not run the command"
env -u REX_BLOCK "$RP_REPO/bin/beside" run -w x -- sh -c 'exit 4'
[ $? -eq 4 ] || rp_fail "outside Rex -w lost the status"

# The action itself needs a label, not just argv.
err=$(rp_do beside_run argv='["ls","-l"]' 2>&1) && rp_fail "beside_run without a label ran"
printf '%s' "$err" | grep -q "label is required" || rp_fail "no-label message: $err"

# An empty label is bad usage, not "every pane".
cli close "" 2>/dev/null
[ $? -eq 2 ] || rp_fail "--close with an empty label"

# Bad usage exits 2 with the usage text.
err=$("$RP_REPO/bin/beside" run x echo 2>&1)
[ $? -eq 2 ] || rp_fail "bad usage did not exit 2"
printf '%s' "$err" | grep -q '^Usage: beside' || rp_fail "no usage text: $err"

# 0.1.0's flag forms are gone: one line that names the commands, exit 2.
for args in "x -- true" "--review" "notes.md" "-w x -- true"; do
    # shellcheck disable=SC2086 # the words are the arguments
    err=$(cli $args 2>&1)
    [ $? -eq 2 ] || rp_fail "beside $args: not exit 2"
    printf '%s' "$err" | grep -q "^beside: no command .*beside run LABEL -- CMD" || rp_fail "beside $args: $err"
done
[ "$(rp_count_label x)" = 0 ] || rp_fail "a flag form opened a pane"

# run takes a command: without -- it is bad usage, never a show.
for args in "run $RP_REPO/Makefile" "run $RP_TMP/run-notes.md" "run x -k"; do
    # shellcheck disable=SC2086 # the words are the arguments
    cli $args >/dev/null 2>&1 </dev/null
    [ $? -eq 2 ] || rp_fail "beside $args: not exit 2"
done
[ ! -e "$RP_TMP/run-notes.md" ] || rp_fail "beside run FILE.md created the file"
[ "$(rp_count_label markdown)" = 0 ] || rp_fail "beside run FILE opened the Markdown pane"

# Module not loaded: one clear line, exit 1.
hint='beside: add require("rex-beside").setup{} to your Rex init.lua, or run rex config reload'
err=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=/nonexistent.lua "$RP_REPO/bin/beside" run x -- true 2>&1)
[ $? -eq 1 ] || rp_fail "missing module did not exit 1"
[ "$err" = "$hint" ] || rp_fail "missing module message: $err"

# A module of another version: one clear line.
err=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_REPO/tests/stub_old.lua "$RP_REPO/bin/beside" run x -- true 2>&1)
[ $? -eq 1 ] || rp_fail "old module did not exit 1"
printf '%s' "$err" | grep -q "module loaded in Rex is 0.0.1, but this command is $(rp_version)" || rp_fail "old module message: $err"

# An older module that rejects what this command sends: the reload hint,
# not only its error.
err=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_REPO/tests/stub_reject.lua "$RP_REPO/bin/beside" run x -p hidden -- true 2>&1)
[ $? -eq 1 ] || rp_fail "rejecting module did not exit 1"
printf '%s' "$err" | grep -q "module loaded in Rex is 0.2.0, but .*rex config reload" || rp_fail "rejecting module message: $err"

# Another version that speaks the same protocol (a patch release before
# rex config reload) still works.
printf '# x\n' >"$RP_TMP/patch.md"
out=$(STUB_OUT=$RP_TMP/patch.json STUB_VERSION=9.9.9 REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_REPO/tests/stub_show.lua \
    "$RP_REPO/bin/beside" show "$RP_TMP/patch.md" 2>&1) || rp_fail "same protocol, other version: $out"
[ "$out" = block:stub ] || rp_fail "same protocol output: $out"

# --version matches the module and the manifests.
[ "$("$RP_REPO/bin/beside" --version)" = "rex-beside $(rp_version)" ] ||
    rp_fail "--version: $("$RP_REPO/bin/beside" --version)"

# --close LABEL closes one pane; a label it didn't open is an error.
cli run one -- sleep 60 >/dev/null || rp_fail "open one for --close"
cli run two -- sleep 60 >/dev/null || rp_fail "open two for --close"
cli close one || rp_fail "--close one failed"
[ "$(rp_count_label one)" = 0 ] && [ "$(rp_count_label two)" = 1 ] || rp_fail "--close one hit the wrong pane"
err=$(cli close one 2>&1) && rp_fail "--close of a closed pane succeeded"
printf '%s' "$err" | grep -q "no pane labelled one" || rp_fail "--close message: $err"
# A bare close refuses; --finished leaves running panes, --all doesn't.
err=$(cli close 2>&1)
[ $? -eq 2 ] || rp_fail "a bare close: not exit 2"
printf '%s' "$err" | grep -q "name a pane to close, or use --finished or --all" || rp_fail "bare close: $err"
[ "$(rp_count_label two)" = 1 ] || rp_fail "a bare close closed two"
cli run done -k -- true >/dev/null || rp_fail "open done for --finished"
rp_wait "[ \"\$(cli status done | awk '{ print \$2 }')\" != running ]" 10 || rp_fail "done never finished"
cli close --finished || rp_fail "close --finished failed"
[ "$(rp_count_label done)" = 0 ] || rp_fail "close --finished left done"
[ "$(rp_count_label two)" = 1 ] || rp_fail "close --finished closed a running pane"
for args in "close --force" "close --finished two" "close --all two" "close --finished --all" \
    "close --finished --force" "close --all --force" "close -k" "run x --finished -- true" "status --all"; do
    # shellcheck disable=SC2086 # the words are the arguments
    cli $args >/dev/null 2>&1
    [ $? -eq 2 ] || rp_fail "beside $args was accepted"
done
cli close --all || rp_fail "close --all failed"
[ "$(rp_count_label two)" = 0 ] || rp_fail "close --all left two"

# --doctor reports the module and the viewer, and fails outside Rex.
out=$(cli doctor) || rp_fail "--doctor failed: $out"
printf '%s' "$out" | grep -q "^ok    module .* loaded in Rex" || rp_fail "--doctor module line: $out"
printf '%s' "$out" | grep -q "^ok    Markdown viewer: " || rp_fail "--doctor viewer line: $out"
# The review tool: found on PATH, else a warning (reviews are optional).
# A leaf that only shows Markdown is passed over for tuicr.
mkdir -p "$RP_TMP/rbin" && printf '#!/bin/sh\n' >"$RP_TMP/rbin/tuicr" && chmod +x "$RP_TMP/rbin/tuicr"
printf '#!/bin/sh\necho "Usage:  leaf [OPTIONS] [file.md]"\n' >"$RP_TMP/rbin/leaf" && chmod +x "$RP_TMP/rbin/leaf"
out=$(PATH="$RP_TMP/rbin:$PATH" cli doctor)
printf '%s' "$out" | grep -q "^ok    review tool: tuicr ($RP_TMP/rbin/tuicr)" || rp_fail "--doctor review line: $out"
out=$(PATH=/usr/bin:/bin:$(dirname "$(command -v rex)") cli doctor)
printf '%s' "$out" | grep -q "^WARN  review tool: no review tool found" || rp_fail "--doctor without a review tool: $out"
out=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_REPO/tests/fixtures/init_typo.lua "$RP_REPO/bin/beside" doctor 2>&1)
warn=$(printf '%s' "$out" | grep "^WARN  setup{} options: ")
printf '%s' "$warn" | grep -q "unknown option markdown_veiwer" || rp_fail "--doctor lacks the typo warning: $out"
printf '%s' "$warn" | grep -q "ratio must be" || rp_fail "--doctor lacks the ratio warning: $out"
out=$(env -u REX_BLOCK "$RP_REPO/bin/beside" doctor) && rp_fail "--doctor outside Rex passed"
printf '%s' "$out" | grep -q "^FAIL  not in a Rex pane" || rp_fail "--doctor outside Rex: $out"

# doctor warns of an unreadable state file, in its line format.
mkdir -p "$XDG_STATE_HOME/rex-beside" && printf '{not json' >"$XDG_STATE_HOME/rex-beside/panes.json"
out=$(cli doctor)
printf '%s\n' "$out" | grep -q "^WARN  state file .* is unreadable" || rp_fail "doctor state line: $out"
bad=$(printf '%s\n' "$out" | grep -vE '^(ok   |FAIL |WARN |--   ) ')
[ -z "$bad" ] || rp_fail "doctor lines in no known format: $bad"
rm "$XDG_STATE_HOME/rex-beside/panes.json"

# doctor --features lists what agents use on their own; setup's agent turns
# some off, doctor shows each, and the session-start hook passes the list on.
out=$(cli doctor --features) || rp_fail "doctor --features failed: $out"
[ "$(printf '%s\n' "$out" | grep -c ' on ')" = 10 ] || rp_fail "doctor --features by default: $out"
[ "$(cli doctor | grep -c '^ok    feature [a-z_]* *on ')" = 10 ] || rp_fail "doctor features lines: $(cli doctor)"
off=$(rp_harness_with features "{ agent = { slow_work = false, prompts = false, agents = false } }")
fcli() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$off "$RP_REPO/bin/beside" "$@"; }
out=$(fcli doctor --features) || rp_fail "doctor --features with some off failed: $out"
printf '%s\n' "$out" | grep -q '^slow_work  off  ' || rp_fail "doctor --features slow_work: $out"
printf '%s\n' "$out" | grep -q '^hidden     on   ' || rp_fail "doctor --features hidden: $out"
printf '%s\n' "$out" | grep -q '^prompts    off  ' || rp_fail "doctor --features prompts: $out"
printf '%s\n' "$out" | grep -q '^changes    on   ' || rp_fail "doctor --features changes: $out"
fcli doctor | grep -q "^ok    feature slow_work  off  " || rp_fail "doctor slow_work off: $(fcli doctor)"
[ "$(fcli --features)" = "$(fcli doctor --features)" ] || rp_fail "0.1.0's --features differs"
for args in "doctor --features x" "doctor --fix --features" "doctor --features --fix"; do
    # shellcheck disable=SC2086 # the words are the arguments
    fcli $args >/dev/null 2>&1
    [ $? -eq 2 ] || rp_fail "beside $args was accepted"
done
env -u REX_BLOCK "$RP_REPO/bin/beside" doctor --features 2>/dev/null && rp_fail "doctor --features outside Rex passed"
err=$(cli features 2>&1)
[ $? -eq 2 ] || rp_fail "beside features: not exit 2"
printf '%s' "$err" | grep -q "beside features became beside doctor --features" || rp_fail "beside features: $err"
out=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$off PATH="$RP_REPO/bin:$PATH" "$RP_REPO/hooks/session-start.sh")
printf '%s\n' "$out" | grep -q '^slow_work  off  ' || rp_fail "hook lacks the features: $out"
printf '%s\n' "$out" | grep -q '^prompts    off  ' || rp_fail "hook lacks prompts: $out"

# --edit: needs a target, takes no pane options, opens the file in
# $VISUAL beside us; a second --edit refuses while that editor is open.
# --doctor says which editor it would use.
cli edit 2>/dev/null
[ $? -eq 2 ] || rp_fail "--edit without a target"
cli edit -k x 2>/dev/null
[ $? -eq 2 ] || rp_fail "--edit took -k"
printf 'exec sleep 60\n' >"$RP_TMP/fake-editor"
printf 'a\nb\n' >"$RP_TMP/a.txt"
out=$(cd "$RP_TMP" && VISUAL="sh $RP_TMP/fake-editor" cli edit --no-focus a.txt:2) || rp_fail "--edit a.txt:2"
printf '%s\n' "$out" | grep -qx 'block:[0-9a-f-]*' || rp_fail "--edit output is not a block ID: $out"
[ "$(rp_count_label editor)" = 1 ] || rp_fail "--edit opened no editor pane"
err=$(cd "$RP_TMP" && VISUAL="sh $RP_TMP/fake-editor" cli edit a.txt:5 2>&1) && rp_fail "--edit replaced an open editor"
printf '%s' "$err" | grep -q "the editor pane is open" || rp_fail "--edit again: $err"
VISUAL="vi" cli doctor | grep -q "^ok    editor: .*vi (one editor pane)" || rp_fail "--doctor editor line: $(cli doctor)"

# -p as edit's last argument has no value: a usage error, not the first
# target taken as the place.
(cd "$RP_TMP" && VISUAL="sh $RP_TMP/fake-editor" cli edit right b.txt -p >/dev/null 2>&1)
[ $? -eq 2 ] || rp_fail "edit right b.txt -p was accepted"

# Variables only some commands set aren't read from the environment.
out=$(
    export th_mode=close
    cli status 2>&1
) || rp_fail "th_mode from the environment: $out"

# A file in a folder beside can't enter: an error, not a file at /.
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$RP_TMP/locked" && chmod 600 "$RP_TMP/locked"
    err=$(cli show "$RP_TMP/locked/n.md" 2>&1) && rp_fail "show in a folder it can't enter succeeded"
    case $err in *"cannot enter $RP_TMP/locked"*) ;; *) rp_fail "locked folder: $err" ;; esac
    chmod 700 "$RP_TMP/locked"
fi

# review and its comments: bad combinations are usage errors, and so are
# the internal flags after another command.
for args in "review --commits" "review --commits X --staged" "review --comments --no-focus" \
    "review -k" "review LABEL" "review --timeout 5" "review --comments --commits X" \
    "review --comments --staged" "review --comments -p right" "review --comments x" \
    "review --review-comments" "comments --all" "review --branch --staged" "review --base" \
    "review --staged --base main" "review --base a --base b" "review --comments --branch" \
    "review -- echo" "show --review" "run x --watch -- true" "status --close"; do
    # shellcheck disable=SC2086 # the words are the arguments
    cli $args >/dev/null 2>&1
    [ $? -eq 2 ] || rp_fail "beside $args was accepted"
done

# --agents takes nothing, and lists other agents, numbered, or says there are none.
cli agents x 2>/dev/null
[ $? -eq 2 ] || rp_fail "--agents took a label"
cli agents -k 2>/dev/null
[ $? -eq 2 ] || rp_fail "--agents took -k"
out=$(cli agents) || rp_fail "--agents failed: $out"
printf '%s\n' "$out" | grep -qvE '^(no other agents|[0-9]+ +(claude|codex|opencode|pi|gemini|aider|agy) )' &&
    rp_fail "--agents output: $out"
# Commands, each with its own help.
out=$(cli run sub -w -- echo from-run) || rp_fail "beside run: $out"
printf '%s\n' "$out" | grep -qx from-run || rp_fail "beside run output: $out"
cli status sub | grep -q '^sub ' || rp_fail "beside status sub: $(cli status sub)"
out=$(cli wait sub) || rp_fail "beside wait: $out"
printf '%s\n' "$out" | grep -qx from-run || rp_fail "beside wait output: $out"
cli close sub >/dev/null || rp_fail "beside close sub"
[ "$(rp_count_label sub)" = 0 ] || rp_fail "beside close left the pane"
out=$(cli watch subw -w --every 1 --timeout 10 -- true) || rp_fail "beside watch: $out"
printf '%s\n' "$out" | grep -q 'converged' || rp_fail "beside watch output: $out"
cli help | grep -q '^Usage: beside COMMAND' || rp_fail "beside help"
for c in run watch wait show edit review status close cowork suggest next agents keys doctor version help; do
    cli help "$c" | grep -q "^Usage: beside $c" || rp_fail "beside help $c"
    cli "$c" --help | grep -q "^Usage: beside $c" || rp_fail "beside $c --help"
done
cli help nope 2>/dev/null
[ $? -eq 2 ] || rp_fail "beside help of an unknown command"
cli version | grep -qx "rex-beside $(rp_version)" || rp_fail "beside version"
cli agents >/dev/null || rp_fail "beside agents"
cli review -k 2>/dev/null
[ $? -eq 2 ] || rp_fail "beside review took -k"

# Commands 0.2.0 folded into others: exit 2, naming the new form.
err=$(cli comments 2>&1)
[ $? -eq 2 ] || rp_fail "beside comments: not exit 2"
printf '%s' "$err" | grep -q "beside comments became beside review --comments" || rp_fail "beside comments: $err"

# A command name is never a label; beside run gives a pane that label.
cli status -k -- true >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "beside status -- CMD was accepted"
cli watch -w -- true >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "beside watch -- CMD was accepted"
[ "$(rp_count_label status)" = 0 ] || rp_fail "a pane labelled status"
[ "$(rp_count_label watch)" = 0 ] || rp_fail "a pane labelled watch"
cli run status -k -- true >/dev/null || rp_fail "beside run status -- CMD"
[ "$(rp_count_label status)" = 1 ] || rp_fail "no pane labelled status"

# show creates only Markdown files: another missing name is a typo.
(cd "$RP_TMP" && cli typo 2>/dev/null)
[ $? -eq 2 ] || rp_fail "a bare unknown word was accepted"
(cd "$RP_TMP" && cli show typo 2>/dev/null)
[ $? -eq 2 ] || rp_fail "show of a missing non-Markdown file"
[ ! -e "$RP_TMP/typo" ] || rp_fail "a bare unknown word created a file"
exit 0
