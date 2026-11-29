#!/bin/sh
# The command palette flows (prompt, pane menu, Markdown and file pickers,
# closing, other agents, review scope), with scripted answers standing in
# for the person.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
# Its own repository, so the pickers list only the files made here.
mkdir -p "$RP_TMP"
git -C "$RP_TMP" init -q || rp_fail "cannot make a repository"
rp_session_start
printf '# note\n' >"$RP_TMP/note.md"
# The picker looks in the caller's folder, which Rex knows once its shell runs.
# shellcheck disable=SC2329 # called through rp_wait's eval
shell_cwd() {
    rex api call com.superlogical.terminal.process \
        "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$RP_BLOCK\",\"args\":{}}" | jq -r '.foreground.cwd // empty'
}
# shellcheck disable=SC2016 # rp_wait evaluates it later
rp_wait '[ -n "$(shell_cwd)" ]' 10 || rp_fail "the test pane's shell never started"
out=$(REX_BLOCK=$RP_BLOCK rex do "$RP_REPO/tests/palette.lua" session="$RP_SESSION" block="$RP_BLOCK" tmp="$RP_TMP" 2>&1)
[ "$out" = '"ok"' ] || rp_fail "palette flows: $out"
# Close Side Panes… closed the Markdown pane; the editor is left.
[ "$(rp_count_label markdown)" = 0 ] || rp_fail "the markdown pane survived Close Side Panes…"
[ "$(rp_count_label editor)" = 1 ] || rp_fail "no editor pane from the file picker"
exit 0
