#!/bin/sh
# Editing beside you: one shared Neovim per tab, reached over its socket, so
# later files open in the same editor and unsaved changes stay.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start
command -v nvim >/dev/null 2>&1 || { echo "test_editor: SKIP (no nvim)"; exit 0; }

nvim_editor="nvim -u NONE -i NONE -n"
edit() { rp_do beside_edit beside_editor="$nvim_editor" cwd="$RP_TMP" search_path="$PATH" "$@"; }
targets() { jq -cn '$ARGS.positional' --args "$@"; }
socket() { jq -r '[.[] | select(.editor == "nvim")][-1].socket' "$XDG_STATE_HOME/rex-beside/panes.json"; }
ask() { nvim --server "$(socket)" --remote-expr "$1"; }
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
exit 0
