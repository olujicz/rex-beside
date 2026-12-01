#!/bin/sh
# Installs rex-beside from this checkout by symlinking its files. It never
# edits your Rex init.lua (only --uninstall takes out the block beside keys
# --install added); it prints the line to add. With --skills it adds
# the session-start hook to Claude Code's settings.json and Codex's
# hooks.json (needs jq).
#
# Usage: install.sh [--prefix DIR] [--config-dir DIR] [--bin-only] [--skills] [--uninstall]
#   --prefix DIR      where the beside command goes (default ~/.local/bin)
#   --config-dir DIR  where the rex-beside module goes (default: the folder of your init.lua)
#   --bin-only        link only the command (for Amber's build step)
#   --skills          also link the agent skill into ~/.claude/skills and
#                     ~/.agents/skills (Codex), for the agents you have, and
#                     add the session-start hook to ~/.claude/settings.json
#                     and ~/.codex/hooks.json
#   --uninstall       remove the links this checkout made, the skill's and
#                     the hook's too
set -u

repo=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
prefix=$HOME/.local/bin
config_file=${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}
config_dir=$(dirname "$config_file")
bin_only='' skills='' uninstall=''
tab=$(printf '\t')

usage() { sed -n '7,17s/^# \{0,1\}//p' "$0"; }
while [ $# -gt 0 ]; do
    case $1 in
        --prefix) [ $# -ge 2 ] || { usage >&2; exit 2; }; prefix=$2; shift 2 ;;
        --config-dir) [ $# -ge 2 ] || { usage >&2; exit 2; }; config_dir=$2; config_file=$2/init.lua; shift 2 ;;
        --bin-only) bin_only=1; shift ;;
        --skills) skills=1; shift ;;
        --uninstall) uninstall=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

# The skill folders of the agents installed here, one per line.
skill_dirs() {
    claude=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
    [ -d "$claude" ] && echo "$claude/skills"
    { [ -d "${CODEX_HOME:-$HOME/.codex}" ] || [ -d "$HOME/.agents" ]; } && echo "$HOME/.agents/skills"
    return 0
}

# SOURCE<TAB>TARGET pairs, one per line (paths may contain spaces).
links() {
    printf '%s\t%s\n' "$repo/bin/beside" "$prefix/beside"
    [ -n "$bin_only" ] || printf '%s\t%s\n' "$repo/lua/rex-beside" "$config_dir/rex-beside"
    if [ -n "$skills" ]; then
        skill_dirs | while IFS= read -r d; do
            printf '%s\t%s\n' "$repo/skills/rex-beside" "$d/rex-beside"
        done
    fi
    return 0
}

# The session-start hook (hooks/session-start.sh), for Claude Code in its
# settings.json and for Codex in its hooks.json; both take the same format.
# A linked skill doesn't get the plugins' hooks/hooks.json, so --skills adds
# the hook itself. jq rewrites a file in place (through a link, keeping its
# mode), and only when it holds a JSON object.
claude_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
codex_dir=${CODEX_HOME:-$HOME/.codex}
hook=$repo/hooks/session-start.sh
# A hook entry is ours when its command is this checkout's hook, quoted or not.
# shellcheck disable=SC2016 # $hook is jq's --arg, not the shell's
hook_jq='def ours: ((.command? // "") | tostring | ltrimstr("\"") | rtrimstr("\"")) == $hook;'

hook_count() { # hook_count FILE
    jq --arg hook "$hook" "$hook_jq"' [.hooks.SessionStart[]?.hooks[]? | select(ours)] | length' "$1"
}

# settings_edit FILE FILTER: applies the jq FILTER to FILE.
settings_edit() {
    se_tmp=$(mktemp "$1.XXXXXX") || return 1
    if jq --arg hook "$hook" "$hook_jq $2" "$1" >"$se_tmp"; then
        cat "$se_tmp" >"$1"
        se_status=$?
    else
        se_status=1
    fi
    rm -f "$se_tmp"
    return $se_status
}

settings_ok() { jq -e 'type == "object"' "$1" >/dev/null 2>&1; }

add_hook() { # add_hook FILE
    if ! command -v jq >/dev/null 2>&1; then
        echo "Note: jq not found, so the session-start hook wasn't added to $1; see the README."
        return 0
    fi
    if [ ! -e "$1" ] && ! printf '{}\n' >"$1"; then
        echo "install.sh: couldn't create $1" >&2
        return 1
    fi
    if ! settings_ok "$1"; then
        echo "install.sh: $1 isn't valid JSON, so the session-start hook wasn't added; add it by hand (see the README)" >&2
        return 1
    fi
    [ "$(hook_count "$1")" = 0 ] || return 0
    # shellcheck disable=SC2016 # $hook is jq's --arg, not the shell's
    if ! settings_edit "$1" '.hooks.SessionStart = ((.hooks.SessionStart // []) + [{hooks: [{type: "command", command: ("\"" + $hook + "\""), timeout: 10}]}])'; then
        echo "install.sh: couldn't add the session-start hook to $1" >&2
        return 1
    fi
    echo "added the session-start hook to $1"
}

remove_hook() { # remove_hook FILE
    command -v jq >/dev/null 2>&1 || return 0
    [ -f "$1" ] && settings_ok "$1" || return 0
    [ "$(hook_count "$1")" != 0 ] || return 0
    settings_edit "$1" '.hooks.SessionStart |= (map(.hooks |= map(select(ours | not))) | map(select((.hooks | length) > 0)))
        | if .hooks.SessionStart == [] then del(.hooks.SessionStart) else . end' &&
        echo "removed the session-start hook from $1"
}

# Notes on the leaf reader, which beside view and review use. Only notes:
# leaf's own steps change Homebrew and init.lua, so they stay the user's.
# The reader's usage says "leaf [open]", as in viewer.lua.
leaf_reader_brew=deepanshumishraa/tap/leaf
leaf_notes() {
    if ! leaf=$(command -v leaf); then
        echo "Note: for beside view and review in leaf, install the leaf reader: brew install $leaf_reader_brew"
        return 0
    fi
    case $("$leaf" --help 2>&1) in
        *"leaf [open]"*) ;;
        *)
            echo "Note: $leaf is leaf-markdown-viewer, which shows only Markdown. For beside view and review in leaf, swap it for the reader: brew uninstall leaf-markdown-viewer && brew install $leaf_reader_brew (see docs/leaf.md)"
            return 0
            ;;
    esac
    grep -qF '>>> leaf >>>' "$config_file" 2>/dev/null ||
        echo "Note: run leaf rex install to add leaf's own actions (Open Document, Review Diff, Pull Requests) to Rex's palette."
    return 0
}

ours() { [ -L "$1" ] && case $(readlink "$1") in "$repo"/*) true ;; *) false ;; esac; }

if [ -n "$uninstall" ]; then
    bin_only='' skills=1
    links | while IFS="$tab" read -r src dst; do
        if ours "$dst"; then rm "$dst" && echo "removed $dst"; fi
    done
    remove_hook "$claude_dir/settings.json"
    remove_hook "$codex_dir/hooks.json"
    # Without the module, Rex can't load a config that still requires it.
    if grep -qF -- '-- >>> rex-beside keys >>>' "$config_file" 2>/dev/null; then
        REX_CONFIG=$config_file sh "$repo/bin/beside" keys --uninstall ||
            echo "Note: remove the rex-beside keys block from $config_file by hand."
    fi
    if grep -qF 'require("rex-beside")' "$config_file" 2>/dev/null; then
        echo "Remove require(\"rex-beside\").setup{} from $config_file, or Rex can't load it."
    fi
    exit 0
fi

# Refuse before changing anything.
blocked=$(links | while IFS="$tab" read -r src dst; do
    if { [ -e "$dst" ] || [ -L "$dst" ]; } && ! ours "$dst"; then
        echo "install.sh: $dst already exists and is not a link to this checkout; move it away first"
    fi
done)
if [ -n "$blocked" ]; then
    printf '%s\n' "$blocked" >&2
    exit 1
fi

# A here-document, not a pipe, so a failed link sets the exit status.
status=0
while IFS="$tab" read -r src dst; do
    if mkdir -p "$(dirname "$dst")" && ln -sfn "$src" "$dst"; then
        echo "linked $dst"
    else
        echo "install.sh: couldn't link $dst" >&2
        status=1
    fi
done <<EOF
$(links)
EOF

if [ -n "$skills" ] && [ -d "$claude_dir" ]; then
    add_hook "$claude_dir/settings.json" || status=1
fi
if [ -n "$skills" ] && [ -d "$codex_dir" ]; then
    add_hook "$codex_dir/hooks.json" || status=1
fi
if [ -n "$skills" ] && [ -z "$(skill_dirs)" ]; then
    echo "Note: found neither ~/.claude nor ~/.codex, so the agent skill wasn't linked."
fi
if [ -z "$bin_only" ]; then
    echo "Add this line to $config_file: require(\"rex-beside\").setup{}"
    leaf_notes
fi
case ":$PATH:" in
    *":$prefix:"*) ;;
    *) echo "Note: $prefix is not on your PATH." ;;
esac
exit $status
