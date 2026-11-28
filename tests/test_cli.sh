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

# Arguments reach the program unchanged.
# shellcheck disable=SC2016 # literal $HOME on purpose
out=$(cli dump -- sh "$RP_REPO/tests/argv_dump.sh" "$dump" \
    'a b' '"q"' "it's" '$HOME' 'back\slash' "$nl" "$tab" 'žćč 🚀' '') || rp_fail "rex-beside failed: $out"
rp_wait "[ -s '$dump' ]" 10 || rp_fail "the command never ran"
expected=$(jq -n --args '$ARGS.positional' -- 'a b' '"q"' "it's" '$HOME' 'back\slash' "$nl" "$tab" 'žćč 🚀' '')
[ "$(jq -c . "$dump")" = "$(printf '%s' "$expected" | jq -c .)" ] ||
    rp_fail "argv changed: $(jq -c . "$dump")"

# It prints the new block ID on one line.
printf '%s\n' "$out" | grep -qx 'block:[0-9a-f-]*' || rp_fail "output is not a block ID: $out"

# -p, -r and -k reach the action.
cli -p below -r 30 -k below -- true >/dev/null || rp_fail "flags rejected"
[ "$(rp_count_label below)" = 1 ] || rp_fail "no pane from -p below"

# Options may also follow the label.
cli after -p below -k -- true >/dev/null || rp_fail "options after the label rejected"
[ "$(rp_count_label after)" = 1 ] || rp_fail "no pane from options after the label"

# Backslashes survive with gawk too, when it is installed.
if command -v gawk >/dev/null 2>&1; then
    mkdir -p "$RP_TMP/gawk" && ln -sf "$(command -v gawk)" "$RP_TMP/gawk/awk"
    gdump=$RP_TMP/gargv.json
    PATH="$RP_TMP/gawk:$PATH" cli gdump -- sh "$RP_REPO/tests/argv_dump.sh" "$gdump" 'a\nb' 'c\d' >/dev/null ||
        rp_fail "gawk run failed"
    rp_wait "[ -s '$gdump' ]" 10 || rp_fail "gawk command never ran"
    [ "$(jq -c . "$gdump")" = "$(jq -nc --args '$ARGS.positional' -- 'a\nb' 'c\d')" ] ||
        rp_fail "gawk changed argv: $(jq -c . "$gdump")"
fi

# -w waits, prints what the pane shows and exits with the command's status.
out=$(TMPDIR=$RP_TMP cli -w waited -- sh -c 'echo first; sleep 1; echo "last line"; exit 3')
status=$?
[ $status -eq 3 ] || rp_fail "-w exit status $status, want 3"
[ "$out" = "$(printf 'first\nlast line')" ] || rp_fail "-w output: $out"
[ "$(rp_count_label waited)" = 1 ] || rp_fail "-w did not keep the pane open"
[ -z "$(find "$RP_TMP" -maxdepth 1 -name 'beside.*')" ] || rp_fail "-w left its temp folder"

# Shell syntax and status 0.
out=$(cli -w waited -p below -- sh -c 'printf "%s\n" a b | wc -l | tr -d " "') || rp_fail "-w with status 0 failed"
[ "$out" = 2 ] || rp_fail "-w pipeline output: $out"

# A command that exits at once still reports its status.
cli -w quick -- sh -c 'exit 5' >/dev/null
status=$?
[ $status -eq 5 ] || rp_fail "-w quick exit status $status, want 5"

# Closing the pane while waiting ends the wait with an error.
errf=$RP_TMP/closed.err
cli -w closing -- sleep 60 >/dev/null 2>"$errf" &
waiter=$!
rp_wait "[ \"\$(rp_count_label closing)\" = 1 ]" 10 || rp_fail "no pane to close"
id=$(rp_blocks | jq -r --arg w "$RP_WINDOW" '.blocks[] | select(.window_id == $w and .label == "closing") | .block_id')
REX_BLOCK=$RP_BLOCK rex block close "$id" >/dev/null || rp_fail "cannot close $id"
wait $waiter
status=$?
[ $status -eq 1 ] || rp_fail "closed pane: exit $status, want 1"
grep -q "closed before the command finished" "$errf" || rp_fail "closed pane message: $(cat "$errf")"

# Outside Rex the command runs here; -w keeps its status.
[ "$(env -u REX_BLOCK "$RP_REPO/bin/beside" x -- echo hi)" = hi ] || rp_fail "outside Rex did not run the command"
env -u REX_BLOCK "$RP_REPO/bin/beside" -w x -- sh -c 'exit 4'
[ $? -eq 4 ] || rp_fail "outside Rex -w lost the status"

# Bad usage exits 2 with the usage text.
err=$("$RP_REPO/bin/beside" x echo 2>&1)
[ $? -eq 2 ] || rp_fail "bad usage did not exit 2"
printf '%s' "$err" | grep -q '^Usage: beside' || rp_fail "no usage text: $err"

# Module not loaded: one clear line, exit 1.
hint='beside: add require("rex-beside").setup{} to your Rex init.lua, or run rex config reload'
err=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=/nonexistent.lua "$RP_REPO/bin/beside" x -- true 2>&1)
[ $? -eq 1 ] || rp_fail "missing module did not exit 1"
[ "$err" = "$hint" ] || rp_fail "missing module message: $err"

# A module that lacks an argument this command sends: one clear line.
err=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_REPO/tests/stub_old.lua "$RP_REPO/bin/beside" x -- true 2>&1)
[ $? -eq 1 ] || rp_fail "old module did not exit 1"
printf '%s' "$err" | grep -q "module loaded in Rex is older than this command" || rp_fail "old module message: $err"

# A module of another version that still works: a warning, and the result.
stub_new=$RP_TMP/stub_new.lua
sed -e 's/keep = "string?" }/keep = "string?", cwd = "string?" }/' "$RP_REPO/tests/stub_old.lua" >"$stub_new"
out=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$stub_new "$RP_REPO/bin/beside" x -- true 2>"$RP_TMP/warn")
[ "$out" = block:old ] || rp_fail "mismatched module result: $out"
grep -q "warning: this command is .* but the module loaded in Rex is 0.0.1" "$RP_TMP/warn" ||
    rp_fail "no version warning: $(cat "$RP_TMP/warn")"

# --version matches the module and the manifests.
[ "$("$RP_REPO/bin/beside" --version)" = "rex-beside $(rp_version)" ] ||
    rp_fail "--version: $("$RP_REPO/bin/beside" --version)"

# --close LABEL closes one pane; a label it didn't open is an error.
cli one -- sleep 60 >/dev/null || rp_fail "open one for --close"
cli two -- sleep 60 >/dev/null || rp_fail "open two for --close"
cli --close one || rp_fail "--close one failed"
[ "$(rp_count_label one)" = 0 ] && [ "$(rp_count_label two)" = 1 ] || rp_fail "--close one hit the wrong pane"
err=$(cli --close one 2>&1) && rp_fail "--close of a closed pane succeeded"
printf '%s' "$err" | grep -q "no pane labelled one" || rp_fail "--close message: $err"
cli --close || rp_fail "--close all failed"
[ "$(rp_count_label two)" = 0 ] || rp_fail "--close left two"
cli --close -p below 2>/dev/null; [ $? -eq 2 ] || rp_fail "--close took pane options"

# --layout reports the setting, its source, auto's pick and the tab's
# layout; --arrange moves the tab's panes.
out=$(cli --layout) || rp_fail "--layout failed: $out"
printf '%s' "$out" | grep -q "^setting:    auto (the default)" || rp_fail "--layout setting: $out"
printf '%s' "$out" | grep -q "^auto picks: [a-z]* for this [0-9]*x[0-9]* pane" || rp_fail "--layout auto: $out"
printf '%s' "$out" | grep -q "^this tab:   no side panes yet" || rp_fail "--layout tab: $out"
REX_BESIDE_LAYOUT=row cli --layout | grep -q "^setting:    row (from REX_BESIDE_LAYOUT)" || rp_fail "--layout env"
cli -l column one -- sleep 60 >/dev/null || rp_fail "open for --arrange"
[ "$(cli --arrange row)" = "arranged 1 side panes as row" ] || rp_fail "--arrange row"
cli --layout | grep -q "^this tab:   row, 1 side panes" || rp_fail "--layout after arrange: $(cli --layout)"
cli --close
cli --arrange -p below 2>/dev/null; [ $? -eq 2 ] || rp_fail "--arrange took pane options"

# --doctor reports the module and the viewer, and fails outside Rex.
out=$(cli --doctor) || rp_fail "--doctor failed: $out"
printf '%s' "$out" | grep -q "^ok    module .* loaded in Rex" || rp_fail "--doctor module line: $out"
printf '%s' "$out" | grep -q "^ok    Markdown viewer: " || rp_fail "--doctor viewer line: $out"
out=$(REX_BESIDE_LAYOUT=mixed cli --doctor) || rp_fail "--doctor with REX_BESIDE_LAYOUT failed: $out"
printf '%s' "$out" | grep -q "^ok    layout: mixed, from REX_BESIDE_LAYOUT;" || rp_fail "--doctor layout from env: $out"
out=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_REPO/tests/fixtures/init_typo.lua "$RP_REPO/bin/beside" --doctor 2>&1)
printf '%s' "$out" | grep -q "^warn  setup{} options: .*unknown option markdown_veiwer" ||
    rp_fail "--doctor does not show setup warnings: $out"
out=$(env -u REX_BLOCK "$RP_REPO/bin/beside" --doctor) && rp_fail "--doctor outside Rex passed"
printf '%s' "$out" | grep -q "^FAIL  not in a Rex pane" || rp_fail "--doctor outside Rex: $out"

# --edit: needs a target, takes no pane options, opens the file in the
# editor beside us; --doctor says which editor it would use.
cli --edit 2>/dev/null; [ $? -eq 2 ] || rp_fail "--edit without a target"
cli --edit -k x 2>/dev/null; [ $? -eq 2 ] || rp_fail "--edit took -k"
printf 'exec sleep 60\n' >"$RP_TMP/fake-editor"
printf 'a\nb\n' >"$RP_TMP/a.txt"
(cd "$RP_TMP" && REX_BESIDE_EDITOR="sh $RP_TMP/fake-editor" cli --edit --no-focus a.txt:2 >/dev/null) || rp_fail "--edit a.txt:2"
[ "$(rp_count_label edit:a.txt)" = 1 ] || rp_fail "--edit opened no edit:a.txt pane"
out=$(cd "$RP_TMP" && REX_BESIDE_EDITOR="sh $RP_TMP/fake-editor" cli --edit a.txt:5 2>&1 >/dev/null) || rp_fail "--edit again"
printf '%s' "$out" | grep -q "line 5 wasn't applied" || rp_fail "--edit again didn't say so: $out"
cli --doctor | grep -q "^ok    editor: " || rp_fail "--doctor editor line: $(cli --doctor)"
exit 0
