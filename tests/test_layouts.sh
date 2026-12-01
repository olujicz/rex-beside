#!/bin/sh
# Where side panes go and that they share their space evenly, checked
# against the real geometry of a throwaway session. Its terminal doesn't
# follow the layout, so fit sizes it to its share of a window of $win cells
# before each pane opens, as a real window would.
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
win="300 60"
fit() {
    # shellcheck disable=SC2046,SC2086 # split "cols rows" and "x y w h" into words
    set -- $win $(rect caller)
    rex api call com.superlogical.terminal.resize "$(jq -nc --arg s "$RP_SESSION" --arg b "$RP_BLOCK" \
        --argjson c "$(($1 * $5 / 100))" --argjson r "$(($2 * $6 / 100))" \
        '{session_id: $s, block_id: $b, args: {columns: $c, rows: $r}}')" >/dev/null || rp_fail "resize"
}
open() { # open LABEL [PLACE]
    fit
    rp_do beside_run label="$1" argv='["sleep","60"]' force=1 ${2:+place="$2"} >/dev/null || rp_fail "open $1 $*"
}
rex api call session.set_block_label \
    "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$RP_BLOCK\",\"label\":\"caller\"}" >/dev/null

# A wide window: the caller keeps its share; panes stack evenly on the right.
open a
open b
open c
expect caller "0 0 55 100" "column"
expect a "55 0 45 33" "column"
expect b "55 33 45 33" "column"
expect c "55 67 45 33" "column"

# Replacing keeps the place; closing evens out the rest.
open b
expect b "55 33 45 33" "replace in place"
rp_do beside_close label=a >/dev/null
expect b "55 0 45 50" "close evens out"
expect c "55 50 45 50" "close evens out"
rp_do beside_close force=1 >/dev/null

# Both places at once: a column on the right and a row below, each
# balanced on its own; a pane without a place joins the last one used.
open plan right
open logs below
open tests below
open more
expect caller "0 0 55 55" "mixed"
expect plan "55 0 45 100" "mixed"
expect logs "0 55 18 45" "mixed"
expect tests "18 55 18 45" "mixed"
expect more "37 55 18 45" "default joins the last place"

# Replacing with another place moves the pane there.
open plan below
expect caller "0 0 100 55" "move to below"
expect plan "75 55 25 45" "move to below"
err=$(rp_do beside_run label=x argv='["true"]' place=left 2>&1) && rp_fail "place=left accepted"
printf '%s' "$err" | grep -q "place must be right or below" || rp_fail "bad place message: $err"
rp_do beside_close force=1 >/dev/null

# A nearly square window (960x800 px in 8x16 cells): the first pane goes below.
win="120 50"
open a
expect a "0 55 100 45" "narrow and tall"
rp_do beside_close force=1 >/dev/null

# No room for a readable column: -p right goes below, and beside says so.
win="60 40"
fit
err=$(REX_BLOCK=$RP_BLOCK REX_BESIDE_SCRIPT=$RP_HARNESS "$RP_REPO/bin/beside" run -p right a -- sleep 60 2>&1 >/dev/null) ||
    rp_fail "-p right in a narrow window: $err"
expect a "0 55 100 45" "no room on the right"
[ "$err" = "beside: not enough room on the right; opened a below" ] || rp_fail "room note: $err"
rp_do beside_close force=1 >/dev/null

# A full row overflows into the column; panes there stay readable.
win="80 24"
open a below
open b below
open c below
expect a "0 55 50 45" "row of two"
expect b "50 55 50 45" "row of two"
expect c "55 0 45 55" "third goes right"
rp_do beside_close force=1 >/dev/null

# A zoomed caller reports the whole window's cells; its shape in the layout
# still decides. Here it has 55% of a 200x50 window (880x800 px): below.
open mine
printf '[]\n' >"$XDG_STATE_HOME/rex-beside/panes.json" # mine is now the user's own pane
rex api call session.zoom_block "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$RP_BLOCK\",\"zoom\":true}" >/dev/null ||
    rp_fail "zoom"
rp_view | jq -e --arg b "$RP_BLOCK" '[.windows[] | select(.tiled_zoomed_block_id == $b)] | length == 1' >/dev/null ||
    rp_fail "the caller isn't zoomed"
rex api call com.superlogical.terminal.resize \
    "{\"session_id\":\"$RP_SESSION\",\"block_id\":\"$RP_BLOCK\",\"args\":{\"columns\":200,\"rows\":50}}" >/dev/null
rp_do beside_run label=a argv='["sleep","60"]' >/dev/null || rp_fail "open while zoomed"
expect a "0 55 55 45" "zoomed caller"
rex api call session.zoom_block "{\"session_id\":\"$RP_SESSION\",\"zoom\":false,\"window_id\":\"$RP_WINDOW\"}" >/dev/null
rp_do beside_close force=1 >/dev/null
REX_BLOCK=$RP_BLOCK rex block close "$(rp_blocks | jq -r '.blocks[] | select(.label == "mine") | .block_id')" >/dev/null

# setup's ratio sizes the first pane.
win="300 60"
fit
REX_BLOCK=$RP_BLOCK rex do "$(rp_harness_with ratio '{ ratio = 30 }')" --action beside_run \
    label=a argv='["sleep","60"]' >/dev/null || rp_fail "open with ratio 30"
expect a "70 0 30 100" "ratio 30"
exit 0
