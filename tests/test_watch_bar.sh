#!/bin/sh
# watch.sh's progress bar: --progress reads how far along the work is and
# tells Rex, --bar draws the compact view. Needs no Rex.
set -u
. "$(dirname "$0")/lib.sh"
trap 'rm -rf "$RP_TMP"' EXIT
mkdir -p "$RP_TMP"

# A status command that prints "step N of 4" (or what $2 says), N counting
# up on each call.
cat >"$RP_TMP/counter.sh" <<'SH'
#!/bin/sh
n=$(cat "$1" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >"$1"
echo "building"
printf "${2:-step %s of 4}\n" "$n"
SH

# watch NAME UNTIL PROGRESS BAR [FORMAT]: runs watch.sh on the counter
# into $RP_TMP/NAME.out, with escape sequences shown as ~.
watch() {
    w_name=$1
    NO_COLOR=1 sh "$RP_REPO/lua/rex-beside/watch.sh" "$w_name" 1 20 "$2" '' "$3" "$4" -- \
        sh "$RP_TMP/counter.sh" "$RP_TMP/$w_name.n" "${5:-}" </dev/null >"$RP_TMP/$w_name.raw" 2>&1
    w_rc=$?
    tr '\033' '~' <"$RP_TMP/$w_name.raw" >"$RP_TMP/$w_name.out"
    return $w_rc
}
has() { grep -qF -- "$2" "$RP_TMP/$1.out" || rp_fail "$1: no '$2' in $(cat "$RP_TMP/$1.out")"; }

# The full view with --progress: a bar under the header, and Rex is told
# the percentage with the pane's state.
watch p1 "grep -q '2 of'" 'grep step' '' || rp_fail "p1: exit status"
has p1 '50% · 2/4'
has p1 '█'
has p1 ':progress=50:'
has p1 'beside: converged after'

# Each format: N/M, N%, a bare number.
watch p2 "grep -q 'at 3/'" 'grep at' '' 'at %s/6' || rp_fail "p2: exit status"
has p2 '50% · 3/6'
watch p3 "grep -q '^40'" 'tail -n 1' '' '%s0 %%' || rp_fail "p3: exit status"
has p3 ' 40%'
watch p4 "grep -q '^30'" 'tail -n 1' '' '%s0' || rp_fail "p4: exit status"
has p4 ' 30%'
# A date before the count is not progress: the last N/M with N <= M is.
watch p6 "grep -q 'ed 2/'" 'grep migrated' '' '12/03 10:00 migrated %s/40 batches' || rp_fail "p6: exit status"
has p6 ' 5% · 2/40'

# No number: no bar and nothing for Rex.
watch p5 "grep -q building" 'echo none' '' || rp_fail "p5: exit status"
grep -q 'progress=' "$RP_TMP/p5.out" && rp_fail "p5: told Rex a progress"
grep -q '░' "$RP_TMP/p5.out" && rp_fail "p5: drew a bar"

# The compact view: the bar, the times and the last line; converged, the
# bar is full.
watch b1 "grep -q '3 of'" 'grep step' 1 || rp_fail "b1: exit status"
has b1 ' 100%'
has b1 '✔ round 3'
has b1 '› step 3 of 4'
has b1 'beside: converged after'
# The closing line comes last, after the output.
tail -n 1 "$RP_TMP/b1.out" | grep -q '^beside: converged after' || rp_fail "b1: closing line not last"
# It hides the cursor and shows it again.
has b1 '~[?25l'
has b1 '~[?25h'

# Without --progress the bar slides.
watch b2 "grep -q '2 of'" '' 1 || rp_fail "b2: exit status"
has b2 '█'
grep -q '% ·' "$RP_TMP/b2.out" && rp_fail "b2: showed a percentage"

# In a pane 3 rows high and 60 wide, as Rex may make it, and in one only
# 20 wide: no draw ends a
# line on the last row or runs past the edge, so nothing scrolls the bar
# away; the closing line takes the place of the output's last line.
if command -v script >/dev/null 2>&1; then
    cat >"$RP_TMP/long.sh" <<'SH'
#!/bin/sh
n=$(cat "$1" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" >"$1"
echo "copied $n of 3 parts, with a line far too long for a pane sixty columns wide: é·é·é·é·é·é·é·é·é·é·é·é·é·é·é·é·"
SH
    # pty NAME ROWS COLS LABEL: runs watch.sh on long.sh in a terminal that
    # size into $RP_TMP/NAME.raw, and checks no draw scrolls or runs past
    # the edge and nothing is cut halfway through a character.
    pty() {
        cmd="stty rows $2 cols $3; NO_COLOR=1 sh '$RP_REPO/lua/rex-beside/watch.sh' '$4' 1 20 \"grep -q '3 of'\" '' cat 1 -- sh '$RP_TMP/long.sh' '$RP_TMP/$1.n'"
        if script --version >/dev/null 2>&1; then
            # util-linux writes "Script started/done" lines into the
            # typescript even with -q, but not to its own output.
            script -qec "$cmd" /dev/null </dev/null >"$RP_TMP/$1.raw" 2>/dev/null # util-linux
        else
            script -q "$RP_TMP/$1.raw" sh -c "$cmd" </dev/null >/dev/null 2>&1 # BSD
        fi
        most=$(LC_ALL=C awk 'BEGIN { RS = "\033\\[H" } NR > 1 { n = gsub(/\n/, "&"); if (n > m) m = n } END { print m + 0 }' "$RP_TMP/$1.raw")
        [ "$most" -le $(($2 - 1)) ] || rp_fail "$1: a draw has $most newlines in a $2-row pane"
        # Every row a draw writes fits: each piece between escape
        # sequences, with its sequence's 2 bytes ("[H") and every character
        # beyond ASCII counted as 1.
        wide=''
        for c in █ ░ ▏ ▎ ▍ ▌ ▋ ▊ ▉ ⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏ ✔ · › é; do wide="$wide -e s/$c/x/g"; done
        # shellcheck disable=SC2086 # a list of sed options
        long=$(tr '\033' '\n' <"$RP_TMP/$1.raw" | LC_ALL=C sed $wide |
            LC_ALL=C awk -v w=$(($3 + 2)) '/^\]7501;/ { next } { sub(/\r$/, "") } length($0) > w { n++ } END { print n + 0 }')
        [ "$long" = 0 ] || rp_fail "$1: $long rows wider than the pane"
        iconv -f UTF-8 -t UTF-8 <"$RP_TMP/$1.raw" >/dev/null 2>&1 || rp_fail "$1: a character cut in half"
        grep -q 'beside: converged' "$RP_TMP/$1.raw" || rp_fail "$1: no closing line"
    }
    pty t1 3 60 t1
    # The narrowest pane, with a long label and a step count.
    pty t2 4 20 a-label-twenty-chars
fi

# A failed watch shows the whole output.
NO_COLOR=1 sh "$RP_REPO/lua/rex-beside/watch.sh" b3 1 20 '' 'grep -q building' '' 1 -- \
    sh "$RP_TMP/counter.sh" "$RP_TMP/b3.n" </dev/null >"$RP_TMP/b3.out" 2>&1
[ $? -eq 1 ] || rp_fail "b3: exit status"
has b3 '✖'
has b3 'building'
has b3 'beside: failed after'
exit 0
