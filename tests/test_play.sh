#!/bin/sh
# Tests for beside play: music in leaf, in the music pane. Fake leafs on
# PATH stand in for leaf: one that plays, writing its arguments to
# play.out, and one too old to play.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

lp() { REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" "$@"; }
fake_leaf() { # fake_leaf DIR USAGE
    mkdir -p "$1"
    cat >"$1/leaf" <<EOF
#!/bin/sh
if [ "\${1:-}" = --help ]; then printf '%s\n' '$2'; exit 0; fi
printf '%s\n' "\$@" >"$RP_TMP/play.out.tmp" && mv "$RP_TMP/play.out.tmp" "$RP_TMP/play.out"
sleep 30
EOF
    chmod +x "$1/leaf"
}
fake_leaf "$RP_TMP/new" 'Usage: leaf [open] [file.pdf | audio | url]
       leaf play <file | link | words>   play an audio file'
fake_leaf "$RP_TMP/old" 'Usage: leaf [open] [file.pdf | file.epub | file.md]'
mkdir -p "$RP_TMP/sub"
cd "$RP_TMP/sub" || rp_fail "cd"
: >"$RP_TMP/sub/my song.mp3"

# play TEST ARGS...: beside play with the playing leaf; then what it got.
play() {
    rm -f "$RP_TMP/play.out"
    PATH="$RP_TMP/new:$PATH" lp play "$@" >/dev/null || rp_fail "beside play $* failed"
    rp_wait "[ -s '$RP_TMP/play.out' ]" 10 || rp_fail "leaf never ran for $*"
}

# A relative file with a space: played by its absolute path.
play "my song.mp3"
[ "$(cat "$RP_TMP/play.out")" = "$(printf 'play\n%s' "$RP_TMP/sub/my song.mp3")" ] ||
    rp_fail "leaf got for a file: $(cat "$RP_TMP/play.out")"
lp status music | grep -q "Playing .*/sub/my song.mp3" || rp_fail "status: $(lp status music)"

# Words make one search, after -- too; a link is passed as it is. Each
# replaces the music pane.
play daft punk around
[ "$(cat "$RP_TMP/play.out")" = "$(printf 'play\ndaft punk around')" ] ||
    rp_fail "leaf got for words: $(cat "$RP_TMP/play.out")"
play -p below -- -ish song
[ "$(cat "$RP_TMP/play.out")" = "$(printf 'play\n-ish song')" ] ||
    rp_fail "leaf got for words after --: $(cat "$RP_TMP/play.out")"
play https://www.youtube.com/watch?v=abc
[ "$(cat "$RP_TMP/play.out")" = "$(printf 'play\nhttps://www.youtube.com/watch?v=abc')" ] ||
    rp_fail "leaf got for a link: $(cat "$RP_TMP/play.out")"
[ "$(rp_count_label music)" = 1 ] || rp_fail "expected one music pane, got $(rp_count_label music)"

# A path that doesn't exist is an error, not a search; play needs
# something to play and takes no -k, -w or --force.
err=$(lp play ./nope.mp3 2>&1) && rp_fail "a missing file succeeded"
[ "$err" = "beside: no such file: ./nope.mp3" ] || rp_fail "missing file message: $err"
lp play >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "play without a target was accepted"
lp play -k song >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "-k with play was accepted"
lp play -w song >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "-w with play was accepted"
lp play --force song >/dev/null 2>&1; [ $? -eq 2 ] || rp_fail "--force with play was accepted"

# A leaf that can't play says to upgrade.
err=$(PATH="$RP_TMP/old:$PATH" lp play song 2>&1) && rp_fail "an old leaf played"
printf '%s' "$err" | grep -q "needs a newer leaf" || rp_fail "old leaf message: $err"
lp close music >/dev/null 2>&1
exit 0
