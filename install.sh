#!/bin/sh
# Installs rex-beside from this checkout by symlinking its files. It never
# edits your Rex init.lua; it prints the line to add.
#
# Usage: install.sh [--prefix DIR] [--config-dir DIR] [--bin-only] [--skills] [--uninstall]
#   --prefix DIR      where the beside command goes (default ~/.local/bin)
#   --config-dir DIR  where the rex-beside module goes (default: the folder of your init.lua)
#   --bin-only        link only the command (for Amber's build step)
#   --skills          also link the agent skill into ~/.claude/skills and
#                     ~/.agents/skills (Codex), for the agents you have
#   --uninstall       remove the links this checkout made, the skill's too
set -u

repo=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
prefix=$HOME/.local/bin
config_file=${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}
config_dir=$(dirname "$config_file")
bin_only='' skills='' uninstall=''
tab=$(printf '\t')

usage() { sed -n '5,12s/^# \{0,1\}//p' "$0"; }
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
    { [ -d "$HOME/.codex" ] || [ -d "$HOME/.agents" ]; } && echo "$HOME/.agents/skills"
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

ours() { [ -L "$1" ] && case $(readlink "$1") in "$repo"/*) true ;; *) false ;; esac; }

if [ -n "$uninstall" ]; then
    bin_only='' skills=1
    links | while IFS="$tab" read -r src dst; do
        if ours "$dst"; then rm "$dst" && echo "removed $dst"; fi
    done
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

if [ -n "$skills" ] && [ -z "$(skill_dirs)" ]; then
    echo "Note: found neither ~/.claude nor ~/.codex, so the agent skill wasn't linked."
fi
if [ -z "$bin_only" ]; then
    echo "Add this line to $config_file: require(\"rex-beside\").setup{}"
fi
case ":$PATH:" in
    *":$prefix:"*) ;;
    *) echo "Note: $prefix is not on your PATH." ;;
esac
exit $status
