#!/bin/sh
# UserPromptSubmit hook for Claude Code and Codex: notes what the
# repository's files look like as a turn starts, so beside review --turn can
# show only what that turn changed. In a Rex pane with beside installed it
# writes the snapshot's commit to rex-beside/turn-BLOCK in the repository's
# git folder; anywhere else it does nothing. It prints nothing: what this
# hook prints would go to the agent.
[ -n "${REX_BLOCK:-}" ] && command -v beside >/dev/null 2>&1 && command -v git >/dev/null 2>&1 || exit 0
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 0
{
    commit=$(sh "$here/../lua/rex-beside/snapshot.sh" "$PWD") || exit 0
    dir=$(git rev-parse --absolute-git-dir)/rex-beside
    mkdir -p "$dir" || exit 0
    # Those of panes long gone.
    find "$dir" -name 'turn-*' -mtime +14 -exec rm -f {} +
    file=$dir/turn-$(printf '%s' "$REX_BLOCK" | tr -c 'A-Za-z0-9-' '_')
    printf '%s\n' "$commit" >"$file.$$" && mv -f "$file.$$" "$file"
} >/dev/null 2>&1
exit 0
