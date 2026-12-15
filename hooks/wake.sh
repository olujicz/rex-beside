#!/bin/sh
# Stop and StopFailure hook for Claude Code, run in the background
# (asyncRewake): waits until a pane this session opened ends, then exits 2,
# which starts a new turn with what this prints on stderr. It exits 0, and
# nothing happens, outside Rex, while setup's wake feature is off, and when
# no pane is left that could bring news.
[ -n "${REX_BLOCK:-}" ] && command -v beside >/dev/null 2>&1 || exit 0
# It also ends with the program that ran it.
news=$(BESIDE_PARENT=$PPID beside news -w 2>/dev/null) || exit 0
[ -n "$news" ] || exit 0
printf 'Panes you opened with beside have ended:\n%s\n' "$news" >&2
exit 2
