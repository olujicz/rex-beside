#!/bin/sh
# SessionStart hook for Claude Code, Codex and Antigravity (hooks/hooks.json,
# root hooks.json, or added to their settings by install.sh --skills). In a
# Rex pane with beside installed, tells the agent at the start of each session
# to show what the user should look at beside them, so the user doesn't have
# to ask for it, and which features setup's agent option turned off. Prints
# nothing (or {} with --agy) anywhere else.
agy=''
if [ "${1:-}" = "--agy" ]; then
    agy=1
fi
if [ -z "${REX_BLOCK:-}" ] || ! command -v beside >/dev/null 2>&1; then
    [ -z "$agy" ] || printf '{}\n'
    exit 0
fi
msg="rex-beside is installed and you're in a Rex pane. Use beside on your own, without waiting to be asked: show what the user should look at beside them instead of pasting it into chat (a diff or your changes, a plan or report you write, a file), put output to watch and slow work in a pane, run commands that ask the user something (a [y/N], sudo, a password, a login) in a pane they answer, check for other agents before you edit a repository, when the user deploys or changes production, offer a shared shell you work in together (beside cowork), and when they ask another agent to take over, hand off your conversation (beside handoff). Load the rex-beside skill for how. Skip a feature listed as off below unless the user asks for a pane."
# Without Rex's module (not set up yet), the note alone; the skill's
# "Before you start" covers the rest.
if features=$(beside doctor --features 2>/dev/null) && [ -n "$features" ]; then
    msg="$msg

Features (off: use it only when the user asks for a pane):
$features"
fi
if [ -n "$agy" ]; then
    # Antigravity parses SessionStart stdout strictly as protojson.
    # Escape character by character so BSD awk, GNU awk and mawk agree.
    escaped=$(printf '%s' "$msg" | awk '
        BEGIN { first = 1 }
        {
            if (!first) printf "\\n"
            first = 0
            n = length($0)
            for (i = 1; i <= n; i++) {
                c = substr($0, i, 1)
                if (c == "\\") printf "\\\\"
                else if (c == "\"") printf "\\\""
                else if (c == "\t") printf "\\t"
                else if (c == "\r") printf "\\r"
                else printf "%s", c
            }
        }
    ')
    printf '{"injectSteps":[{"systemMessage":{"systemMessage":"%s"}}]}\n' "$escaped"
else
    printf '%s\n' "$msg"
fi
