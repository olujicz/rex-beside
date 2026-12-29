#!/bin/sh
# Tests for beside view: any file or web page in the viewer pane. A viewer
# that dumps its arguments stands in for leaf, and fake leafs on a search
# path stand in for the two programs called leaf.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

# lp HARNESS ARGS...: beside, with rex-beside loaded by HARNESS.
lp() {
    h=$1; shift
    REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$h "$RP_REPO/bin/beside" "$@"
}
# dumper NAME: a harness whose file viewer writes its arguments to $RP_TMP/NAME.json.
dumper() { rp_harness_with "$1" "{ file_viewer = { 'sh', '$RP_REPO/tests/argv_dump.sh', '$RP_TMP/$1.json' } }"; }
mkdir -p "$RP_TMP/sub"
cd "$RP_TMP/sub" || rp_fail "cd"
: >"$RP_TMP/sub/my paper.pdf"

# A relative path with a space: passed absolute, in the viewer pane.
lp "$(dumper v1)" view "my paper.pdf" >/dev/null || rp_fail "beside view FILE failed"
rp_wait "[ -s '$RP_TMP/v1.json' ]" 10 || rp_fail "viewer never ran"
[ "$(jq -r '.[0]' "$RP_TMP/v1.json")" = "$RP_TMP/sub/my paper.pdf" ] ||
    rp_fail "viewer got $(jq -c . "$RP_TMP/v1.json")"

# A web address is passed as it is.
lp "$(dumper v2)" view https://example.org/post >/dev/null || rp_fail "beside view URL failed"
rp_wait "[ -s '$RP_TMP/v2.json' ]" 10 || rp_fail "viewer never ran for the URL"
[ "$(jq -c . "$RP_TMP/v2.json")" = '["https://example.org/post"]' ] ||
    rp_fail "viewer got $(jq -c . "$RP_TMP/v2.json")"

# Rex checks the action's arguments by name. An argument called type must not
# make it read the list of arguments as a JSON Schema, which breaks key bindings.
err=$(REX_BLOCK=$RP_BLOCK rex do "$RP_HARNESS" --action beside_view nope=1 2>&1) &&
    rp_fail "beside_view took an unknown argument"
printf '%s' "$err" | grep -q 'no argument named "nope"' || rp_fail "beside_view's arguments aren't checked: $err"

# A missing file is an error, not a new file; view needs a target and
# takes no -k or -w.
err=$(lp "$RP_HARNESS" view nope.pdf 2>&1) && rp_fail "missing file succeeded"
[ "$err" = "beside: no such file: nope.pdf" ] || rp_fail "missing file message: $err"
[ -e nope.pdf ] && rp_fail "missing file was created"
lp "$RP_HARNESS" view >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "view without a target was accepted"
lp "$RP_HARNESS" view -k a.pdf >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "-k with view was accepted"
lp "$RP_HARNESS" view -w a.pdf >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "-w with view was accepted"

# A second file replaces the viewer pane.
long=$(rp_harness_with long "{ file_viewer = { 'sh', '-c', 'sleep 30', 'viewer' } }")
lp "$long" view "my paper.pdf" >/dev/null || rp_fail "first long viewer failed"
lp "$long" view -p below https://example.org >/dev/null || rp_fail "second long viewer failed"
[ "$(rp_count_label viewer)" = 1 ] || rp_fail "expected one viewer pane, got $(rp_count_label viewer)"

# Two fake leafs: the old Markdown viewer and the reader. Each prints its
# usage for --help and otherwise writes its arguments to leaf.out.
fake_leaf() { # fake_leaf DIR USAGE
    mkdir -p "$1"
    cat >"$1/leaf" <<EOF
#!/bin/sh
if [ "\${1:-}" = --help ]; then echo '$2'; exit 0; fi
printf '%s\n' "\$@" >"$RP_TMP/leaf.out.tmp" && mv "$RP_TMP/leaf.out.tmp" "$RP_TMP/leaf.out"
EOF
    chmod +x "$1/leaf"
}
fake_leaf "$RP_TMP/old" 'Usage:  leaf [OPTIONS] [file.md|directory|keyword]'
fake_leaf "$RP_TMP/reader" 'Usage: leaf [open] [file.pdf | file.epub | file.md]'
plain=$(rp_harness_with plain "{}")
# act SEARCH_PATH TARGET: the beside_view action, finding leaf on SEARCH_PATH.
act() {
    REX_BLOCK=$RP_BLOCK rex do "$plain" --action beside_view target="$2" search_path="$1:/usr/bin:/bin"
}

# The reader opens any file with leaf open, and is the Markdown viewer too.
rm -f "$RP_TMP/leaf.out"
act "$RP_TMP/reader" "$RP_TMP/sub/my paper.pdf" >/dev/null || rp_fail "view with the reader failed"
rp_wait "[ -s '$RP_TMP/leaf.out' ]" 10 || rp_fail "the reader never ran"
[ "$(cat "$RP_TMP/leaf.out")" = "$(printf 'open\n%s' "$RP_TMP/sub/my paper.pdf")" ] ||
    rp_fail "the reader got: $(cat "$RP_TMP/leaf.out")"
rm -f "$RP_TMP/leaf.out"
REX_BLOCK=$RP_BLOCK rex do "$plain" --action beside_markdown path="$RP_TMP/sub/a.md" \
    search_path="$RP_TMP/reader:/usr/bin:/bin" >/dev/null || rp_fail "show with the reader failed"
rp_wait "[ -s '$RP_TMP/leaf.out' ]" 10 || rp_fail "the reader never ran for Markdown"
[ "$(cat "$RP_TMP/leaf.out")" = "$(printf 'open\n%s' "$RP_TMP/sub/a.md")" ] ||
    rp_fail "the reader got for Markdown: $(cat "$RP_TMP/leaf.out")"

# A whiteboard opens in leaf board, a design in leaf design that replies
# to the caller, and --type reaches leaf open.
: >"$RP_TMP/sub/sketch.excalidraw"
: >"$RP_TMP/sub/home.leaf"
: >"$RP_TMP/sub/NOTES"
# expect_leaf WHAT LINES...: the reader's arguments, one per line.
expect_leaf() {
    what=$1; shift
    rp_wait "[ -s '$RP_TMP/leaf.out' ]" 10 || rp_fail "the reader never ran for $what"
    [ "$(cat "$RP_TMP/leaf.out")" = "$(printf '%s\n' "$@")" ] ||
        rp_fail "the reader got for $what: $(cat "$RP_TMP/leaf.out")"
    rm -f "$RP_TMP/leaf.out"
}
rm -f "$RP_TMP/leaf.out"
act "$RP_TMP/reader" "$RP_TMP/sub/sketch.excalidraw" >/dev/null || rp_fail "view of a board failed"
expect_leaf board board "$RP_TMP/sub/sketch.excalidraw"
act "$RP_TMP/reader" "$RP_TMP/sub/home.leaf" >/dev/null || rp_fail "view of a design failed"
expect_leaf design design "$RP_TMP/sub/home.leaf" --reply-to "$RP_BLOCK"
PATH="$RP_TMP/reader:$PATH" lp "$plain" view --type md NOTES >/dev/null || rp_fail "view --type failed"
expect_leaf "--type" open --type md "$RP_TMP/sub/NOTES"
lp "$plain" view --type md >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--type without a file was accepted"
lp "$plain" run x --type md -- true >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--type with run was accepted"
err=$(PATH="$RP_TMP/reader:$PATH" lp "$plain" view --type 'md;x' NOTES 2>&1) && rp_fail "a bad --type was accepted"
printf '%s' "$err" | grep -q "takes md, rst" || rp_fail "bad --type message: $err"
err=$(lp "$(dumper v4)" view --type md NOTES 2>&1) && rp_fail "file_viewer took --type"
printf '%s' "$err" | grep -q "setup sets file_viewer" || rp_fail "file_viewer --type message: $err"
# --heading reaches a leaf that knows it, from show and view; an older one
# and other viewers show the file, with a note.
fake_leaf "$RP_TMP/hleaf" 'Usage: leaf [open] [file.md] leaf [open] --heading <slug> <file>'
printf '# Plan\n\n## Setup\n' >"$RP_TMP/sub/plan.md"
PATH="$RP_TMP/hleaf:$PATH" lp "$plain" view --heading '#setup' plan.md >/dev/null || rp_fail "view --heading failed"
expect_leaf "view --heading" open --heading=setup "$RP_TMP/sub/plan.md"
PATH="$RP_TMP/hleaf:$PATH" lp "$plain" show --heading setup plan.md >/dev/null || rp_fail "show --heading failed"
expect_leaf "show --heading" open --heading=setup "$RP_TMP/sub/plan.md"
err=$(PATH="$RP_TMP/reader:$PATH" lp "$plain" show --heading setup plan.md 2>&1) || rp_fail "show --heading with an older leaf failed: $err"
printf '%s' "$err" | grep -q "needs leaf 0.22.2" || rp_fail "older leaf --heading note: $err"
expect_leaf "--heading in an older leaf" open "$RP_TMP/sub/plan.md"
err=$(PATH="$RP_TMP/hleaf:$PATH" lp "$plain" view --heading x "my paper.pdf" 2>&1) && rp_fail "--heading took a PDF"
printf '%s' "$err" | grep -q "needs a Markdown file" || rp_fail "PDF --heading message: $err"
lp "$plain" show --heading >/dev/null 2>&1
[ $? -eq 2 ] || rp_fail "--heading without a value was accepted"
# setup's file_viewer gets a board as it is.
lp "$(dumper v5)" view sketch.excalidraw >/dev/null || rp_fail "file_viewer board failed"
rp_wait "[ -s '$RP_TMP/v5.json' ]" 10 || rp_fail "file_viewer never ran for the board"
[ "$(jq -c . "$RP_TMP/v5.json")" = "$(jq -cn --arg f "$RP_TMP/sub/sketch.excalidraw" '[$f]')" ] ||
    rp_fail "file_viewer got for the board: $(jq -c . "$RP_TMP/v5.json")"

# The old leaf can't view a PDF, and says which leaf is needed.
err=$(act "$RP_TMP/old" "$RP_TMP/sub/my paper.pdf" 2>&1) && rp_fail "view with the old leaf succeeded"
printf '%s' "$err" | grep -q "needs the leaf from leaf.dipxsy.app" || rp_fail "old leaf message: $err"

# A database URL: a reader that knows --database-url gets it in
# DATABASE_URL, with the caller's PGPASSWORD, and never in its arguments.
mkdir -p "$RP_TMP/dbleaf"
cat >"$RP_TMP/dbleaf/leaf" <<EOF
#!/bin/sh
if [ "\${1:-}" = --help ]; then echo 'Usage: leaf [open] [file.pdf] ... leaf open --database-url'; exit 0; fi
{ printf '%s\n' "\$@"; echo "url=\$DATABASE_URL"; echo "pw=\${PGPASSWORD:-}"; } >"$RP_TMP/db.out.tmp" &&
    mv "$RP_TMP/db.out.tmp" "$RP_TMP/db.out"
sleep 30
EOF
chmod +x "$RP_TMP/dbleaf/leaf"
# The database name is this test's own: suites running at once make files
# in the same TMPDIR.
db=app$$
url="postgresql://reader:s3cret@db.example.org:5432/$db?sslmode=require"
PATH="$RP_TMP/dbleaf:$PATH" PGPASSWORD=envpw lp "$plain" view "$url" >/dev/null ||
    rp_fail "beside view with a database URL failed"
rp_wait "[ -s '$RP_TMP/db.out' ]" 10 || rp_fail "leaf never ran for the database"
[ "$(cat "$RP_TMP/db.out")" = "$(printf 'open\n--database-url\nurl=%s\npw=envpw' "$url")" ] ||
    rp_fail "leaf got for the database: $(cat "$RP_TMP/db.out")"
lp "$plain" status | grep -q "Showing postgresql://reader@db.example.org:5432/$db\$" ||
    rp_fail "status doesn't show the database without its password: $(lp "$plain" status)"
lp "$plain" status | grep -q s3cret && rp_fail "status shows the password"
grep -lsF "/$db?" "${TMPDIR:-/tmp}"/beside-database.* >/dev/null && rp_fail "the URL file was left behind"
lp "$plain" close viewer >/dev/null 2>&1
# A reader without --database-url, and setup's file_viewer, refuse it.
err=$(act "$RP_TMP/reader" "$url" 2>&1) && rp_fail "an old reader took a database URL"
printf '%s' "$err" | grep -q "need leaf 0.20" || rp_fail "old reader message: $err"
err=$(REX_BLOCK=$RP_BLOCK rex do "$(dumper v3)" --action beside_view target="$url" 2>&1) &&
    rp_fail "file_viewer took a database URL"
printf '%s' "$err" | grep -q "setup sets file_viewer" || rp_fail "file_viewer message: $err"

# Markdown still opens, in the markdown pane with the old leaf's -w.
rm -f "$RP_TMP/leaf.out"
act "$RP_TMP/old" "$RP_TMP/sub/a.md" >/dev/null 2>&1 || rp_fail "Markdown with the old leaf failed"
rp_wait "[ -s '$RP_TMP/leaf.out' ]" 10 || rp_fail "the old leaf never ran"
[ "$(cat "$RP_TMP/leaf.out")" = "$(printf -- '-w\n%s' "$RP_TMP/sub/a.md")" ] ||
    rp_fail "the old leaf got: $(cat "$RP_TMP/leaf.out")"
exit 0
