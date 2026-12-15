#!/bin/sh
# Prints a commit that holds a repository's files as they are now, tracked
# and untracked (not ignored), without touching its index, branches or
# files. Nothing refers to the commit, so git removes it after two weeks.
# The turn-start hook takes one when the user sends a prompt; beside review
# --turn takes another and reviews what lies between them.
#
# Usage: snapshot.sh FOLDER [PARENT]
#   PARENT becomes the commit's parent.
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
# A file it can't read is left as the index has it.
git add "$what" --ignore-errors . >/dev/null 2>&1
tree=$(git write-tree) || exit 1
GIT_AUTHOR_NAME=beside GIT_AUTHOR_EMAIL=beside@localhost
GIT_COMMITTER_NAME=beside GIT_COMMITTER_EMAIL=beside@localhost
export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
git commit-tree "$tree" ${2:+-p "$2"} -m "Working tree"
