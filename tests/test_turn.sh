#!/bin/sh
# The turn-start hook and snapshot.sh: what the repository's files look like
# when the user sends a prompt. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP/bin" "$RP_TMP/home" "$RP_TMP/tmp"
ln -s "$RP_REPO/bin/beside" "$RP_TMP/bin/beside"
PATH=$RP_TMP/bin:$PATH HOME=$RP_TMP/home
export PATH HOME
# Its own, to see that nothing is left there.
plain=$(mktemp -d "${TMPDIR:-/tmp}/beside-plain.XXXXXX") || rp_fail "mktemp"
TMPDIR=$RP_TMP/tmp
export TMPDIR
unset GIT_DIR GIT_INDEX_FILE
repo=$RP_TMP/repo
hook() { (cd "$1" && REX_BLOCK=block:a-1 "$RP_REPO/hooks/turn-start.sh"); }
note=$repo/.git/rex-beside/turn-block_a-1

# In a repository with no commit yet.
git init -q "$repo" || rp_fail "repo setup"
cd "$repo" || rp_fail "repo setup"
git config user.name t && git config user.email t@t
printf 'a\n' >a.txt && printf 'skip.log\n' >.gitignore && echo x >skip.log
out=$(hook "$repo" 2>&1) || rp_fail "hook failed"
[ -z "$out" ] || rp_fail "hook printed $out"
[ "$(git ls-tree -r --name-only "$(cat "$note")" | tr '\n' ' ')" = ".gitignore a.txt " ] ||
    rp_fail "first snapshot: $(git ls-tree -r --name-only "$(cat "$note")")"
[ -z "$(git ls-files)" ] || rp_fail "the hook staged files"
git rev-parse -q --verify HEAD >/dev/null && rp_fail "the hook made a commit on the branch"

# Staged, unstaged, new and removed files all count, from a subfolder too,
# and the index stays as it is.
mkdir sub && echo b >b.txt && echo s >sub/s.txt
{ git add -A && git commit -qm one; } || rp_fail "commit"
echo staged >>a.txt && git add a.txt && echo more >>a.txt
echo new >"with space.txt" && rm b.txt
before=$(git status --porcelain)
hook "$repo/sub" || rp_fail "hook failed in a subfolder"
[ "$(git status --porcelain)" = "$before" ] || rp_fail "the hook changed git status"
snap=$(cat "$note")
[ "$(git show "$snap:a.txt" | tr '\n' ' ')" = "a staged more " ] || rp_fail "snapshot of a.txt"
git cat-file -e "$snap:with space.txt" || rp_fail "no new file in the snapshot"
git cat-file -e "$snap:b.txt" 2>/dev/null && rp_fail "a removed file in the snapshot"

# What lies between two snapshots is the turn, committed or not.
echo turn >t.txt && git add -A && git commit -qm two && echo tail >>a.txt
now=$(sh "$RP_REPO/lua/rex-beside/snapshot.sh" "$repo" "$snap") || rp_fail "snapshot.sh failed"
[ "$(git diff --name-only "$snap..$now" | tr '\n' ' ')" = "a.txt t.txt " ] ||
    rp_fail "the turn: $(git diff --name-only "$snap..$now")"
[ "$(git rev-list --count "$snap..$now")" = 1 ] || rp_fail "the turn isn't one commit"

# A repository that hides untracked files keeps them out.
git config status.showUntrackedFiles no && echo big >untracked.txt
snap=$(sh "$RP_REPO/lua/rex-beside/snapshot.sh" "$repo") || rp_fail "snapshot.sh failed"
git cat-file -e "$snap:untracked.txt" 2>/dev/null && rp_fail "a hidden untracked file in the snapshot"

# Untracked files over 10 MB stay out, whatever their name; one the first
# snapshot holds stays in when it grows over that, so it doesn't look deleted.
git config --unset status.showUntrackedFiles
echo small >grows.bin && mkdir 'a b'
dd if=/dev/zero of='a b/-big [1].bin' bs=1048576 count=11 2>/dev/null
cp 'a b/-big [1].bin' ./-big.bin
snap=$(sh "$RP_REPO/lua/rex-beside/snapshot.sh" "$repo") || rp_fail "snapshot.sh failed"
names=$(git ls-tree -r --name-only "$snap" | tr '\n' ' ')
case $names in *big*) rp_fail "a big untracked file in the snapshot: $names" ;; esac
case $names in *grows.bin*untracked.txt*) ;; *) rp_fail "small files missing beside big ones: $names" ;; esac
cp ./-big.bin grows.bin
now=$(sh "$RP_REPO/lua/rex-beside/snapshot.sh" "$repo" "$snap") || rp_fail "snapshot.sh failed"
[ "$(git diff --name-status "$snap..$now")" = "M	grows.bin" ] ||
    rp_fail "a file that grew: $(git diff --name-status "$snap..$now")"
rm -f grows.bin ./-big.bin 'a b/-big [1].bin'

# Outside Rex, or outside a repository, it does nothing.
rm -f "$note"
REX_BLOCK='' "$RP_REPO/hooks/turn-start.sh" || rp_fail "hook failed outside Rex"
[ -e "$note" ] && rp_fail "the hook ran outside Rex"
out=$(hook "$plain" 2>&1)
status=$?
rmdir "$plain" || rp_fail "the hook wrote outside a repository"
[ "$status$out" = 0 ] || rp_fail "hook outside a repository: $status $out"
rmdir "$TMPDIR" || rp_fail "a temp folder was left"
exit 0
