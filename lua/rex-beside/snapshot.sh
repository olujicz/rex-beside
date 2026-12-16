#!/bin/sh
# Prints a commit that holds a repository's files as they are now, tracked
# and untracked (not ignored), without touching its index, branches or
# files. Nothing refers to the commit, so git removes it after two weeks.
# The turn-start hook takes one when the user sends a prompt; beside review
# --turn takes another and reviews what lies between them.
# Untracked files over 10 MB are left out: git would store a copy of each
# version, at every prompt.
#
# Usage: snapshot.sh FOLDER [PARENT]
#   PARENT becomes the commit's parent. A file it holds stays in, even when
#   it grew over the limit since: left out, it would look deleted.
set -u
root=$(git -C "$1" rev-parse --show-toplevel) && cd "$root" || exit 1
index=$(git rev-parse --git-path index) || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/beside-turn.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
# A copy of the index: git then reads only the files that changed.
[ ! -f "$index" ] || cp "$index" "$tmp/index" || exit 1
GIT_INDEX_FILE=$tmp/index
export GIT_INDEX_FILE
# Only tracked files where untracked ones are no part of the work: a home
# folder kept in git, or a repository set not to show them.
what=-A
home=$(CDPATH='' cd -- "${HOME:-/}" 2>/dev/null && pwd -P)
if [ "$(pwd -P)" = "$home" ] || [ "$(git config status.showUntrackedFiles)" = no ]; then what=-u; fi
# What to add, each ended by a NUL: everything, then the big files to leave
# out. xargs -0 isn't POSIX, but macOS, GNU and BusyBox have it.
printf '.\0' >"$tmp/paths"
if [ "$what" = -A ]; then
    # find takes 512-byte blocks. The ./ keeps a name from being an option.
    # shellcheck disable=SC2016 # the inner shells expand these
    git ls-files -o --exclude-standard -z | xargs -0 sh -c '
        parent=$1
        shift
        [ $# -gt 0 ] || exit 0
        for f; do
            set -- "$@" "./$f"
            shift
        done
        find "$@" -prune -type f -size +20480 -exec sh -c '\''
            parent=$1
            shift
            for f; do
                f=${f#./}
                [ -n "$parent" ] && git cat-file -e "$parent:$f" 2>/dev/null ||
                    printf ":(exclude,literal)%s\0" "$f"
            done'\'' sh "$parent" {} +' sh "${2:-}" >>"$tmp/paths" 2>/dev/null
fi
# A file it can't read is left as the index has it.
git add "$what" --ignore-errors --pathspec-from-file="$tmp/paths" --pathspec-file-nul >/dev/null 2>&1
tree=$(git write-tree) || exit 1
GIT_AUTHOR_NAME=beside GIT_AUTHOR_EMAIL=beside@localhost
GIT_COMMITTER_NAME=beside GIT_COMMITTER_EMAIL=beside@localhost
export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
git commit-tree "$tree" ${2:+-p "$2"} -m "Working tree"
