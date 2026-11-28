#!/bin/sh
# Installs rex-beside's agent skills without a plugin marketplace.
#
# Usage: install-skills.sh [--agent claude|codex|all] [--dir DIR] [--copy] [--ref REF] [--uninstall]
#   --agent NAME   claude (~/.claude/skills), codex (~/.agents/skills) or all.
#                  Default: every agent whose folder exists (~/.claude, ~/.codex
#                  or ~/.agents). Naming an agent creates its skills folder.
#   --dir DIR      install into DIR instead, e.g. a project's .agents/skills
#   --copy         copy the skills instead of linking them to this checkout
#   --ref REF      branch or tag to download when not run from a checkout
#                  (default main)
#   --uninstall    remove skills this script installed
#
# From a checkout it links the skills, so `git pull` updates them. Without
# one (curl ... | sh) it downloads the repository and copies them. Set
# REX_BESIDE_TARBALL to a .tar.gz URL or file to download from a mirror.
set -u

repo_url=https://github.com/olujicz/rex-beside
marker=.installed-by-rex-beside
agents='' dirs='' copy='' ref=main uninstall=''
nl='
'

usage() { sed -n '4,17s/^# \{0,1\}//p' "$0" 2>/dev/null || echo "see $repo_url"; }
die() { echo "install-skills.sh: $*" >&2; exit 1; }
while [ $# -gt 0 ]; do
    case $1 in
        --agent)
            [ $# -ge 2 ] || { usage >&2; exit 2; }
            case $2 in claude | codex) agents="$agents $2" ;; all) agents=" claude codex" ;;
                *) usage >&2; exit 2 ;; esac
            shift 2 ;;
        --dir) [ $# -ge 2 ] || { usage >&2; exit 2; }; dirs="$dirs$2$nl"; shift 2 ;;
        --copy) copy=1; shift ;;
        --ref) [ $# -ge 2 ] || { usage >&2; exit 2; }; ref=$2; shift 2 ;;
        --uninstall) uninstall=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

claude_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills
codex_dir=$HOME/.agents/skills
legacy_codex_dir=${CODEX_HOME:-$HOME/.codex}/skills

agent_dir() { case $1 in claude) echo "$claude_dir" ;; codex) echo "$codex_dir" ;; esac; }

# Target skill folders, one per line.
if [ -z "$agents" ] && [ -z "$dirs" ]; then
    if [ -n "$uninstall" ]; then
        agents=" claude codex"
    else
        [ -d "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" ] && agents="$agents claude"
        { [ -d "${CODEX_HOME:-$HOME/.codex}" ] || [ -d "$HOME/.agents" ]; } && agents="$agents codex"
        [ -n "$agents" ] || die "found neither ~/.claude nor ~/.codex; pass --agent claude, --agent codex or --dir DIR"
    fi
fi
for a in $agents; do dirs="$dirs$(agent_dir "$a")$nl"; done
# Older versions linked Codex skills into ~/.codex/skills; clean those up too.
[ -n "$uninstall" ] && case $agents in *codex*) dirs="$dirs$legacy_codex_dir$nl" ;; esac

# A skill copy or link is ours if it carries our marker or links to a
# rex-beside checkout's skills folder.
ours() {
    if [ -L "$1" ]; then
        case $(readlink "$1") in */skills/"$(basename "$1")") [ -f "$1/SKILL.md" ] || [ ! -e "$1" ] ;; *) false ;; esac
    else
        [ -f "$1/$marker" ] || [ -f "$1/.installed-by-rex-pane" ]
    fi
}

each_target() { # calls "$1 SKILL_NAME DIR" for every skill and target folder
    printf '%s' "$dirs" | while IFS= read -r d; do
        [ -n "$d" ] || continue
        for name in $skill_names; do "$1" "$name" "$d" || return 1; done
    done
}

if [ -n "$uninstall" ]; then
    # Uninstall needs no source: it removes anything of ours with a known name.
    # rex-side-panes is the skill's name from before the rename.
    skill_names="rex-beside rex-side-panes"
    # shellcheck disable=SC2329 # called through each_target
    remove() {
        t=$2/$1
        ours "$t" && rm -rf "$t" && echo "removed $t"
        return 0
    }
    each_target remove
    exit 0
fi

# Find the skills: next to this script, or downloaded.
here=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
if [ -n "$here" ] && [ -d "$here/skills" ] && [ -f "$here/install-skills.sh" ]; then
    src=$here/skills
else
    copy=1
    tmp=$(mktemp -d) || die "cannot create a temporary folder"
    trap 'rm -rf "$tmp"' EXIT
    tarball=${REX_BESIDE_TARBALL:-$repo_url/archive/$ref.tar.gz}
    case $tarball in
        http://* | https://*)
            if command -v curl >/dev/null 2>&1; then curl -fsSL "$tarball" -o "$tmp/src.tar.gz"
            elif command -v wget >/dev/null 2>&1; then wget -qO "$tmp/src.tar.gz" "$tarball"
            else die "need curl or wget to download $tarball"; fi || die "cannot download $tarball"
            ;;
        *) cp "$tarball" "$tmp/src.tar.gz" || die "cannot read $tarball" ;;
    esac
    if ! mkdir "$tmp/src" || ! tar -xzf "$tmp/src.tar.gz" -C "$tmp/src"; then
        die "cannot unpack $tarball"
    fi
    src=$(find "$tmp/src" -maxdepth 2 -type d -name skills | head -n 1)
    [ -n "$src" ] || die "no skills folder in $tarball"
fi

skill_names=
for s in "$src"/*/SKILL.md; do
    [ -f "$s" ] && skill_names="$skill_names $(basename "$(dirname "$s")")"
done
[ -n "$skill_names" ] || die "no skills found in $src"

# Refuse before changing anything.
check() {
    t=$2/$1
    if { [ -e "$t" ] || [ -L "$t" ]; } && ! ours "$t"; then
        echo "install-skills.sh: $t already exists and was not installed by rex-beside; move it away first" >&2
        return 1
    fi
}
each_target check || exit 1

install_one() {
    t=$2/$1
    mkdir -p "$2" || return 1
    rm -rf "$t"
    if [ -n "$copy" ]; then
        cp -R "$src/$1" "$t" && : >"$t/$marker" && echo "copied $t"
    else
        ln -s "$src/$1" "$t" && echo "linked $t"
    fi
}
each_target install_one || exit 1
# Remove the skill under its name from before the rename, if we put it there.
printf '%s' "$dirs" | while IFS= read -r d; do
    t=$d/rex-side-panes
    [ -n "$d" ] && ours "$t" && rm -rf "$t" && echo "removed $t"
done
echo "Start a new agent session to pick up the skills."
