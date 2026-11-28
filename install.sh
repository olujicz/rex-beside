#!/bin/sh
# Installs rex-beside from this checkout by symlinking its files. It never
# edits your Rex init.lua; it prints the line to add.
#
# Usage: install.sh [--prefix DIR] [--config-dir DIR] [--bin-only] [--skills] [--uninstall]
#   --prefix DIR      where the rex-beside command goes (default ~/.local/bin)
#   --config-dir DIR  where the rex-beside module goes (default: the folder of your init.lua)
#   --bin-only        link only the commands (for Amber's build step)
#   --skills          also link the agent skills for Claude Code and Codex
#                     (runs install-skills.sh; see its --help)
#   --uninstall       remove the links this checkout made
set -u

repo=$(cd "$(dirname "$0")" && pwd)
prefix=$HOME/.local/bin
config_file=${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}
config_dir=$(dirname "$config_file")
bin_only='' skills='' uninstall=''
tab=$(printf '\t')

usage() { sed -n '5,11s/^# \{0,1\}//p' "$0"; }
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

# SOURCE<TAB>TARGET pairs, one per line (paths may contain spaces).
links() {
    printf '%s\t%s\n' "$repo/bin/beside" "$prefix/beside"
    [ -n "$bin_only" ] || printf '%s\t%s\n' "$repo/lua/rex-beside" "$config_dir/rex-beside"
    return 0
}

ours() { [ -L "$1" ] && case $(readlink "$1") in "$repo"/*) true ;; *) false ;; esac; }

# Remove links older versions made: leaf-pane (merged into the command), the
# names from before the rename to rex-beside, and the single-file module.
for legacy in "$prefix/leaf-pane" "$prefix/rex-pane" "$config_dir/rex-pane.lua" "$config_dir/rex-beside.lua"; do
    if ours "$legacy"; then rm "$legacy" && echo "removed $legacy"; fi
done

if [ -n "$uninstall" ]; then
    bin_only=
    links | while IFS="$tab" read -r src dst; do
        if ours "$dst"; then rm "$dst" && echo "removed $dst"; fi
    done
    [ -z "$skills" ] || sh "$repo/install-skills.sh" --uninstall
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
if [ -n "$skills" ]; then
    sh "$repo/install-skills.sh" || exit 1
fi

links | while IFS="$tab" read -r src dst; do
    mkdir -p "$(dirname "$dst")"
    ln -sfn "$src" "$dst"
    echo "linked $dst"
done

if [ -z "$bin_only" ]; then
    echo "Add this line to $config_file: require(\"rex-beside\").setup{}"
fi
case ":$PATH:" in
    *":$prefix:"*) ;;
    *) echo "Note: $prefix is not on your PATH." ;;
esac
