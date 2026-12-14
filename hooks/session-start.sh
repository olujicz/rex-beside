#!/bin/sh
# SessionStart hook for Claude Code and Codex (hooks/hooks.json, or added
# to their settings by install.sh --skills). In a Rex pane with
# beside installed, tells the agent at the start of each session to show
# what the user should look at beside them, so the user doesn't have to ask
# for it, and which features setup's agent option turned off. Prints
# nothing anywhere else.
[ -n "${REX_BLOCK:-}" ] || exit 0
command -v beside >/dev/null 2>&1 || exit 0
cat <<'EOF'
rex-beside is installed and you're in a Rex pane. Use beside on your own, without waiting to be asked: show what the user should look at beside them instead of pasting it into chat (a diff or your changes, a plan or report you write, a file), put output to watch and slow work in a pane, run commands that ask the user something (a [y/N], sudo, a password, a login) in a pane they answer, check for other agents before you edit a repository, when the user deploys or changes production, offer a shared shell you work in together (beside cowork), and when they ask another agent to take over, hand off your conversation (beside handoff). Load the rex-beside skill for how. Skip a feature listed as off below unless the user asks for a pane.
EOF
# Without Rex's module (not set up yet), the note alone; the skill's
# "Before you start" covers the rest.
features=$(beside doctor --features 2>/dev/null) && [ -n "$features" ] || exit 0
printf '\nFeatures (off: use it only when the user asks for a pane):\n%s\n' "$features"
