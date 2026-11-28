#!/bin/sh
# Layouts: where side panes go and that they share their space evenly,
# checked against the real geometry of a throwaway session.
set -u
. "$(dirname "$0")/lib.sh"
trap rp_session_stop EXIT
rp_session_start

# "label x y w h" per pane in the test window, in percent.
geometry() {
    rp_view | jq -r --arg b "$RP_BLOCK" '
        .windows[].layers[] | select(tostring | contains($b)) | . as $layer
        | [.layout | .. | objects | select(has("block_id") and has("rect"))][] | . as $l
        | ($layer.blocks[] | select(.block_id == $l.block_id) | .label // "caller") as $lab
        | "\($lab) \($l.rect | map(. * 100 | round) | join(" "))"'
}
rect() { geometry | awk -v l="$1" '$1 == l { print $2, $3, $4, $5 }'; }
expect() { # expect LABEL "X Y W H"
    got=$(rect "$1")
    [ "$got" = "$2" ] || rp_fail "$3: $1 at '$got', want '$2'; layout: $(geometry | tr '\n' ';')"
}
open() { l=$1; shift; rp_do rex_pane_run label="$l" argv='["sleep","60"]' "$@" >/dev/null || rp_fail "open $l"; }
reset() { rp_do rex_pane_close >/dev/null; }
label_caller() {
    rex api call session.set_block_label \
        "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$RP_BLOCK\",\"label\":\"caller\"}" >/dev/null
}
label_caller

# column: the caller keeps its share; panes stack evenly on the right, and a
# later -p is ignored.
open a layout=column
open b place=below
open c
expect caller "0 0 55 100" "column"
expect a "55 0 45 33" "column"
expect b "55 33 45 33" "column"
expect c "55 67 45 33" "column"

# Replacing keeps the place; closing evens out the rest.
open b
expect b "55 33 45 33" "replace in place"
rp_do rex_pane_close label=a >/dev/null
expect b "55 0 45 50" "close evens out"
expect c "55 50 45 50" "close evens out"
reset

# row: panes share a row below the caller.
open a layout=row
open b
expect caller "0 0 100 55" "row"
expect a "0 55 50 45" "row"
expect b "50 55 50 45" "row"
reset

# An explicit -p on the first pane picks column or row.
open a place=left
expect a "0 0 45 100" "-p left"
open b
expect b "0 50 45 50" "-p left stacks in the left column"
reset

# mixed: Markdown full height on the right, commands in a row below the
# caller, whatever order they open in.
open dev layout=mixed
open logs
rp_do rex_pane_run label=markdown argv='["sleep","60"]' >/dev/null || rp_fail "open markdown"
expect markdown "55 0 45 100" "mixed"
expect dev "0 55 28 45" "mixed"
expect logs "28 55 28 45" "mixed"
reset

# split: every pane splits the caller, as before layouts.
open a layout=split
open b place=below
expect a "55 0 45 100" "split"
expect b "0 55 55 45" "split"
reset

# arrange moves open panes into another layout without restarting them,
# and later panes join the new layout.
open a layout=column
open b
ids_before=$(rp_blocks | jq -c '[.blocks[] | select(.label == "a" or .label == "b") | .block_id] | sort')
rp_do rex_pane_run label=markdown argv='["sleep","60"]' >/dev/null || rp_fail "open markdown"
out=$(rp_do rex_pane_arrange layout=mixed) || rp_fail "arrange mixed: $out"
[ "$(printf '%s' "$out" | jq -c '[.layout, .moved]')" = '["mixed",3]' ] || rp_fail "arrange result: $out"
expect markdown "55 0 45 100" "arrange mixed"
expect a "0 55 28 45" "arrange mixed"
expect b "28 55 28 45" "arrange mixed"
[ "$(rp_blocks | jq -c '[.blocks[] | select(.label == "a" or .label == "b") | .block_id] | sort')" = "$ids_before" ] ||
    rp_fail "arrange restarted panes"
open c
expect c "37 55 18 45" "a pane after arrange joins the new layout"
rp_do rex_pane_arrange layout=row >/dev/null || rp_fail "arrange row"
expect caller "0 0 100 55" "arrange row"
# Panes keep their reading order (top to bottom, then left to right).
expect markdown "0 55 25 45" "arrange row"
expect a "25 55 25 45" "arrange row"
err=$(rp_do rex_pane_arrange layout=split 2>&1) && rp_fail "arrange split succeeded"
printf '%s' "$err" | grep -q "arrange into column, row, mixed or auto" || rp_fail "arrange split message: $err"
reset
[ "$(rp_do rex_pane_arrange | jq .moved)" = 0 ] || rp_fail "arrange with no panes"

# A bad layout is an error.
err=$(rp_do rex_pane_run label=x argv='["true"]' layout=grid 2>&1) && rp_fail "layout=grid succeeded"
printf '%s' "$err" | grep -q "layout must be auto, column, row, mixed or split" || rp_fail "bad layout message: $err"
exit 0
