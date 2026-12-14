#!/bin/sh
# Editing beside you: one shared Neovim per tab, reached over its socket, so
# later files open in the same editor and unsaved changes stay.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start
command -v nvim >/dev/null 2>&1 || {
    echo "test_editor: SKIP (no nvim)"; exit 0
}

nvim_editor="nvim -u NONE -i NONE -n"
edit() { rp_do beside_edit visual="$nvim_editor" cwd="$RP_TMP" search_path="$PATH" "$@"; }
targets() { jq -cn '$ARGS.positional' --args "$@"; }
socket() { jq -r '[.[] | select(.editor == "nvim")][-1].socket' "$XDG_STATE_HOME/rex-beside/panes.json"; }
# No terminal on any of nvim's streams: on a terminal (a suite run in a pane)
# it queries the terminal and prints its answer there, not to the pipe.
ask() { nvim --server "$(socket)" --remote-expr "$1" </dev/null 2>&1; }
here() { ask 'expand("%:t") . ":" . line(".")'; }
focused() { rp_view | jq -r --arg w "$RP_WINDOW" '.windows[] | select(.window_id == $w) | .focused_block_id'; }
editor_id() { rp_blocks | jq -r --arg w "$RP_WINDOW" '.blocks[] | select(.window_id == $w and .label == "editor") | .block_id'; }

printf '1\n2\n3\n4\n' >"$RP_TMP/a.txt"
printf 'one\ntwo\nthree\n' >"$RP_TMP/my notes #1.md"

# Opens at the line, in one pane labelled editor, which takes focus.
edit targets="$(targets a.txt:3)" >/dev/null || rp_fail "open a.txt:3"
rp_wait "[ \"\$(here)\" = a.txt:3 ]" 5 || rp_fail "not at a.txt:3: $(here 2>&1)"
[ "$(rp_count_label editor)" = 1 ] || rp_fail "editor panes: $(rp_count_label editor)"
[ "$(focused)" = "$(editor_id)" ] || rp_fail "editor not focused"

# A second file opens in the same editor; the unsaved buffer stays modified.
ask 'execute("normal! ix")' >/dev/null
edit targets="$(targets "my notes #1.md:2")" >/dev/null || rp_fail "open second file"
[ "$(here)" = "my notes #1.md:2" ] || rp_fail "not at my notes #1.md:2: $(here)"
[ "$(rp_count_label editor)" = 1 ] || rp_fail "second editor pane opened"
[ "$(ask 'getbufvar(bufnr("a.txt"), "&modified")')" = 1 ] || rp_fail "unsaved change lost"

# Column too, and several files: the first ends up current.
edit targets="$(targets "my notes #1.md:3" a.txt:2:1)" >/dev/null || rp_fail "open two"
[ "$(here)" = "my notes #1.md:3" ] || rp_fail "first target not current: $(here)"

# focus=0 keeps focus with the caller.
REX_BLOCK=$RP_BLOCK rex api call session.focus_block "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$RP_BLOCK\"}" >/dev/null
edit targets="$(targets a.txt)" focus=0 >/dev/null || rp_fail "open with focus=0"
[ "$(focused)" = "$RP_BLOCK" ] || rp_fail "focus=0 moved focus"
[ "$(here)" = a.txt:2 ] || rp_fail "focus=0 didn't open the file: $(here)"

# The editor pane closed (socket file left behind): a fresh one starts.
old=$(socket)
ask 'execute("set nomodified")' >/dev/null
REX_BLOCK=$RP_BLOCK rex block close "$(editor_id)" >/dev/null 2>&1
rp_wait "[ \"\$(rp_count_label editor)\" = 0 ]" 5 || rp_fail "editor didn't close"
touch "$old"
edit targets="$(targets a.txt:4)" >/dev/null || rp_fail "reopen after close"
[ "$(rp_count_label editor)" = 1 ] || rp_fail "no new editor pane"
rp_wait "[ \"\$(here)\" = a.txt:4 ]" 5 || rp_fail "new editor not at a.txt:4: $(here 2>&1)"
[ ! -e "$old" ] || rp_fail "the closed editor's socket file was left behind"

# Closing: a bare close leaves editors alone; closing the editor refuses
# while Neovim has unsaved changes.
REX_BLOCK=$RP_BLOCK rex api call session.focus_block "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$RP_BLOCK\"}" >/dev/null
rp_do beside_run label=cmd argv='["sleep","60"]' >/dev/null || rp_fail "open cmd"
rp_do beside_close force=1 >/dev/null || rp_fail "bare close"
[ "$(rp_count_label cmd)" = 0 ] || rp_fail "bare close left the command pane"
[ "$(rp_count_label editor)" = 1 ] || rp_fail "bare close closed the editor"
ask 'execute("normal! ix")' >/dev/null
err=$(rp_do beside_close label=editor 2>&1) && rp_fail "closed an editor with unsaved changes"
printf '%s' "$err" | grep -q "unsaved changes in: a.txt" || rp_fail "close error: $err"
[ "$(rp_count_label editor)" = 1 ] || rp_fail "refused close still closed it"

# A Neovim that doesn't answer (busy, or its socket file deleted) is never
# replaced or closed blind: its unsaved changes stay.
sock=$(socket)
mv "$sock" "$sock.away"
before=$(editor_id)
err=$(edit targets="$(targets a.txt:1)" 2>&1) && rp_fail "--edit replaced an editor that doesn't answer"
printf '%s' "$err" | grep -q "isn't answering" || rp_fail "unanswering --edit error: $err"
err=$(rp_do beside_close label=editor 2>&1) && rp_fail "closed an editor that doesn't answer"
printf '%s' "$err" | grep -q "isn't answering" || rp_fail "unanswering close error: $err"
err=$(rp_do beside_run label=editor argv='["sleep","60"]' 2>&1) && rp_fail "a command replaced the editor"
[ "$(editor_id)" = "$before" ] || rp_fail "the editor pane was replaced"
mv "$sock.away" "$sock"
[ "$(ask 'getbufvar(bufnr("a.txt"), "&modified")')" = 1 ] || rp_fail "unsaved change lost"

# Status shows the editor as editing, with its current file.
rp_do beside_status | jq -r .report | grep -q "^editor	editing	a.txt	" ||
    rp_fail "status: $(rp_do beside_status)"

ask 'execute("w")' >/dev/null
rp_do beside_close label=editor >/dev/null || rp_fail "close a saved editor"
rp_wait "[ \"\$(rp_count_label editor)\" = 0 ]" 5 || rp_fail "saved editor didn't close"

# Neovim starts in the caller's folder, so status names files from there.
mkdir -p "$RP_TMP/sub"
printf 'b\n' >"$RP_TMP/sub/b.txt"
rp_do beside_edit visual="$nvim_editor" cwd="$RP_TMP/sub" search_path="$PATH" \
    targets="$(targets ./b.txt)" focus=0 >/dev/null || rp_fail "open from sub"
rp_wait "[ \"\$(here)\" = b.txt:1 ]" 5 || rp_fail "not at b.txt: $(here 2>&1)"
[ "$(ask 'getcwd()')" = "$RP_TMP/sub" ] || rp_fail "Neovim's folder: $(ask 'getcwd()')"
rp_do beside_status | jq -r .report | grep -q "^editor	editing	b.txt	" ||
    rp_fail "status from sub: $(rp_do beside_status)"
rp_do beside_close label=editor >/dev/null || rp_fail "close the sub editor"
rp_wait "[ \"\$(rp_count_label editor)\" = 0 ]" 5 || rp_fail "sub editor didn't close"

# Any other editor: one pane labelled editor, started once with every
# file; another --edit refuses while it is open.
cat >"$RP_TMP/fake-editor" <<'SH'
#!/bin/sh
# Records each start's arguments, then stays open like an editor.
printf '%s\n' "$*" >>"$(dirname "$0")/starts"
exec sleep 60
SH
plain() { rp_do beside_edit visual="sh $RP_TMP/fake-editor" cwd="$RP_TMP" search_path="$PATH" "$@"; }
printf 'x\n' >"$RP_TMP/x.txt"
plain targets="$(targets x.txt:5 a.txt)" >/dev/null || rp_fail "plain open"
rp_wait "[ -s \"$RP_TMP/starts\" ]" 5 || rp_fail "fake editor never started"
[ "$(cat "$RP_TMP/starts")" = "+5 $RP_TMP/x.txt $RP_TMP/a.txt" ] || rp_fail "plain argv: $(cat "$RP_TMP/starts")"
[ "$(rp_count_label editor)" = 1 ] || rp_fail "no editor pane"
err=$(plain targets="$(targets x.txt:9)" 2>&1) && rp_fail "plain reopen replaced the editor"
printf '%s' "$err" | grep -q "the editor pane is open" || rp_fail "plain reopen: $err"
# Neovim refuses too, as it can't reach the other editor either.
err=$(edit targets="$(targets x.txt)" 2>&1) && rp_fail "nvim opened beside a plain editor"
printf '%s' "$err" | grep -q "the editor pane is open" || rp_fail "nvim beside plain: $err"
[ "$(wc -l <"$RP_TMP/starts" | tr -d ' ')" = 1 ] || rp_fail "editor restarted: $(cat "$RP_TMP/starts")"
rp_do beside_status | jq -r .report | grep -q "^editor	editing	x.txt	" ||
    rp_fail "plain status: $(rp_do beside_status)"
rp_do beside_close force=1 >/dev/null
[ "$(rp_count_label editor)" = 1 ] || rp_fail "bare close closed the editor"
# It can't be checked for unsaved changes, so closing it by label refuses.
err=$(rp_do beside_close label=editor 2>&1) && rp_fail "closed a plain editor"
printf '%s' "$err" | grep -q "can't check for unsaved changes" || rp_fail "plain close error: $err"
[ "$(rp_count_label editor)" = 1 ] || rp_fail "refused close still closed the plain editor"
exit 0
