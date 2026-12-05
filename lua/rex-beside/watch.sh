#!/bin/sh
# Runs a status command again and again in a pane and shows its latest
# output, until it succeeds, the --until check passes, the --fail check
# matches or the time runs out. Runs under run.sh, which reports the state.
#
# Usage: watch.sh LABEL EVERY TIMEOUT UNTIL FAIL PROGRESS BAR -- CMD [ARGS...]
#   EVERY and TIMEOUT are seconds; UNTIL, FAIL and PROGRESS are sh commands
#   that read one round's output on stdin, or empty. PROGRESS prints how far
#   along the work is (N/M, N of M, N% or a bare N), which shows as a bar
#   and goes to Rex with the pane's state. BAR is 1 for the compact view:
#   the bar, the times and the output's last line, redrawn every second.
# Exits 0 (done), 1 (FAIL matched), 124 (timed out), 129 (its pane was
# closed) or 130 (Ctrl+C).
label=$1 every=$2 timeout=$3 until_cmd=$4 fail_cmd=$5 progress_cmd=$6 bar=$7
shift 8
# shellcheck source=lua/rex-beside/status.sh
. "$(dirname "$0")/status.sh"
pct='' steps='' tick=0

now() { date +%s; }
start=$(now)
deadline=$((start + timeout))
round=0 rc=0 pid='' changed=$start
# The rounds' files live in a folder only this user can enter, so nobody
# can put a link where one is about to be written.
work=$(mktemp -d "${TMPDIR:-/tmp}/beside-watch.XXXXXX") || exit 1
out=$work/out
: >"$out"
trap 'rm -rf "$work"' EXIT

# fmt_secs N: 45s, 2m13s or 1h02m.
fmt_secs() {
    if [ "$1" -lt 60 ]; then
        printf '%ds\n' "$1"
    elif [ "$1" -lt 3600 ]; then
        printf '%dm%02ds\n' $(($1 / 60)) $(($1 % 60))
    else
        printf '%dh%02dm\n' $(($1 / 3600)) $(($1 % 3600 / 60))
    fi
}

# tree PID: PID and every process under it, parents first.
tree() {
    echo "$1"
    for t_kid in $(pgrep -P "$1" 2>/dev/null); do
        tree "$t_kid"
    done
}

# stop PID: ends a command run in the background and every process it
# started (they ignore Ctrl+C, as sh runs background commands that way):
# TERM, then KILL for what is left after a second, so one that ignores
# TERM can't hold the watch past its deadline. The tree is listed again
# before KILL, as a TERM trap may have started more processes.
stop() {
    s_pids=$(tree "$1")
    # shellcheck disable=SC2086 # a list of PIDs
    kill $s_pids 2>/dev/null
    s_i=0
    while [ $s_i -lt 5 ] && kill -0 "$1" 2>/dev/null; do
        sleep 0.2
        s_i=$((s_i + 1))
    done
    s_all=$(for s_p in $s_pids; do tree "$s_p"; done)
    # shellcheck disable=SC2086 # a list of PIDs
    kill -KILL $s_all 2>/dev/null
}

# run_until_deadline IN CMD...: runs CMD with stdin IN and its output in
# $out, and returns its status; 124 when the deadline cut it off.
run_until_deadline() {
    in=$1
    shift
    "$@" <"$in" >"$out.next" 2>&1 &
    pid=$!
    r_polls=0
    while kill -0 "$pid" 2>/dev/null; do
        # The compact view keeps moving while a slow round runs.
        r_polls=$((r_polls + 1))
        if [ -n "$bar" ] && [ $((r_polls % 5)) -eq 0 ]; then
            tick=$((tick + 1))
            show
        fi
        if [ "$(now)" -ge "$deadline" ]; then
            stop "$pid"
            wait "$pid" 2>/dev/null
            pid=''
            return 124
        fi
        sleep 0.2
    done
    wait "$pid"
    r=$?
    pid=''
    return $r
}

# parse_progress: reads the PROGRESS check's output and sets pct (0 to
# 100) and steps ("7/13" or empty) from its first line that has a number.
# Of several N/M on a line it takes the last with N no more than M, so a
# date such as 12/03 before the count isn't read as progress. Leaves them
# as they were when there is none.
parse_progress() {
    p_got=$(awk '
        /[0-9]/ {
            if (match($0, /[0-9]+(\.[0-9]+)?[ ]*%/)) {
                v = substr($0, RSTART, RLENGTH); sub(/[ ]*%/, "", v); p = v + 0; s = ""
            } else if (match($0, /[0-9]+[ ]*(\/|of)[ ]*[0-9]+/)) {
                rest = $0; fm = 0
                while (match(rest, /[0-9]+[ ]*(\/|of)[ ]*[0-9]+/)) {
                    v = substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
                    n = v; sub(/[^0-9].*/, "", n); m = v; sub(/.*[^0-9]/, "", m)
                    if (m + 0 > 0 && n + 0 <= m + 0) { fn = n + 0; fm = m + 0 }
                }
                if (fm == 0) next
                p = fn * 100 / fm; s = fn "/" fm
            } else if (match($0, /^[ ]*[0-9]+(\.[0-9]+)?[ ]*$/)) {
                p = $0 + 0; s = ""
            } else next
            if (p > 100) p = 100
            if (p < 0) p = 0
            printf "%d %s\n", p, s
            exit
        }')
    [ -n "$p_got" ] || return 0
    pct=${p_got%% *} steps=${p_got#* }
}

# size: sets rows and cols to the pane's size, at least 1 x 20 (24 x 80
# when it is not a terminal).
size() {
    s_got=$(stty size 2>/dev/null) || s_got=''
    rows=${s_got% *} cols=${s_got#* }
    case "$rows $cols" in
        *[!0-9\ ]* | ' '*) rows=24 cols=80 ;;
    esac
    [ "$rows" -ge 1 ] || rows=1
    [ "$cols" -ge 20 ] || cols=20
}
size

# Colours, unless NO_COLOR is set.
if [ -n "${NO_COLOR:-}" ]; then
    c_off='' c_dim='' c_run='' c_ok='' c_bad='' c_warn=''
else
    c_off=$(printf '\033[0m') c_dim=$(printf '\033[2m') c_run=$(printf '\033[36m')
    c_ok=$(printf '\033[32m') c_bad=$(printf '\033[31m') c_warn=$(printf '\033[33m')
fi

# repeat N TEXT: TEXT N times.
repeat() {
    r_i=0
    while [ "$r_i" -lt "$1" ]; do
        printf '%s' "$2"
        r_i=$((r_i + 1))
    done
}

# bar WIDTH COLOUR: a bar WIDTH cells wide, filled to pct in eighths of a
# cell. Without a pct, a block that slides back and forth with tick.
bar() {
    b_w=$1
    if [ -n "$pct" ]; then
        b_e=$((pct * b_w * 8 / 100))
        b_full=$((b_e / 8)) b_part=$((b_e % 8))
        case $b_part in
            0) b_c='' ;; 1) b_c='▏' ;; 2) b_c='▎' ;; 3) b_c='▍' ;;
            4) b_c='▌' ;; 5) b_c='▋' ;; 6) b_c='▊' ;; *) b_c='▉' ;;
        esac
        b_rest=$((b_w - b_full))
        [ -z "$b_c" ] || b_rest=$((b_rest - 1))
        printf '%s%s%s%s%s%s' "$2" "$(repeat "$b_full" '█')" "$b_c" "$c_dim" \
            "$(repeat "$b_rest" '░')" "$c_off"
    else
        b_len=$((b_w / 5))
        [ "$b_len" -ge 1 ] || b_len=1
        b_span=$((b_w - b_len))
        b_at=$((tick % (2 * b_span)))
        [ "$b_at" -le "$b_span" ] || b_at=$((2 * b_span - b_at))
        printf '%s%s%s%s%s%s%s%s' "$c_dim" "$(repeat "$b_at" '░')" "$c_off" "$2" \
            "$(repeat "$b_len" '█')" "$c_dim" "$(repeat $((b_span - b_at)) '░')" "$c_off"
    fi
}

# bar_line COLOUR: the label, the bar and how far along, on one line.
# It stays a column short of the edge, so it never wraps: in a narrow
# pane the step count goes first, then the label gets shorter.
bar_line() {
    bl_tail=''
    [ -z "$pct" ] || bl_tail=" $pct%"
    bl_steps=''
    [ -z "$steps" ] || bl_steps=" · $steps"
    bl_name=$(clean "$label" 20)
    [ $((cols - ${#bl_name} - ${#bl_tail} - ${#bl_steps} - 2)) -ge 5 ] || bl_steps=''
    bl_tail="$bl_tail$bl_steps"
    bl_room=$((cols - ${#bl_tail} - 2 - 5))
    [ "$bl_room" -ge 1 ] || bl_room=1
    [ "${#bl_name}" -le "$bl_room" ] || bl_name=$(clean "$bl_name" "$bl_room")
    bl_w=$((cols - ${#bl_name} - ${#bl_tail} - 2))
    [ "$bl_w" -ge 1 ] || bl_w=1
    printf '%s %s%s\n' "$bl_name" "$(bar "$bl_w" "$1")" "$bl_tail"
}

# fit TEXT: TEXT cut to a column short of the pane's width, counted in
# bytes so it is the same with every cut, and never halfway through a
# character. GNU cut ends what clean prints with a newline and BSD cut
# doesn't: the command substitution drops it, so there is one either way.
fit() {
    printf '%s\n' "$(clean "$1" "$((cols - 1))")"
}

# spinner: a frame for tick.
spinner() {
    case $((tick % 10)) in
        0) echo '⠋' ;; 1) echo '⠙' ;; 2) echo '⠹' ;; 3) echo '⠸' ;; 4) echo '⠼' ;;
        5) echo '⠴' ;; 6) echo '⠦' ;; 7) echo '⠧' ;; 8) echo '⠇' ;; *) echo '⠏' ;;
    esac
}

# timing: the round, the time elapsed and left and, from round 2, how long
# ago the output last changed, so a stall shows.
timing() {
    elapsed=$(($(now) - start))
    left=$((timeout - elapsed))
    [ "$left" -ge 0 ] || left=0
    since=''
    [ "$round" -lt 2 ] || since=" · changed $(fmt_secs $(($(now) - changed))) ago"
    printf 'round %s · %s elapsed · %s left%s' "$round" \
        "$(fmt_secs "$elapsed")" "$(fmt_secs "$left")" "$since"
}

# show_bar [CLOSING]: the compact view. While it runs: the bar, the times
# and as many of the output's last lines as fit. Converged, the closing
# line comes last, after the output lines that still fit; failed or timed
# out, the whole output and then the closing line.
show_bar() {
    size
    case ${1:-} in
        '') sb_col=$c_run sb_mark=$(spinner) ;;
        converged*) sb_col=$c_ok sb_mark='✔' ;;
        timed*) sb_col=$c_warn sb_mark='⏱' ;;
        *) sb_col=$c_bad sb_mark='✖' ;;
    esac
    # Converged is done: a full bar, without a count that says otherwise.
    case ${1:-} in
        converged*)
            [ -z "$pct" ] || pct=100
            [ "${steps%/*}" = "${steps#*/}" ] || steps=''
            ;;
    esac
    {
        bar_line "$sb_col"
        printf '%s%s%s %s%s%s\n' "$sb_col" "$sb_mark" "$c_off" "$c_dim" "$(fit "$(timing)")" "$c_off"
        [ "$rc" -eq 0 ] || fit "(status command exited $rc)"
        # The output's last lines, as many as the pane has rows left, with
        # one kept for the closing line, so it is always the last line.
        sb_keep=$((rows - 2))
        [ "$rc" -eq 0 ] || sb_keep=$((sb_keep - 1))
        [ -z "${1:-}" ] || sb_keep=$((sb_keep - 1))
        [ "$sb_keep" -ge 0 ] || sb_keep=0
        tr -d '\r' <"$out" | awk 'NF' | tail -n "$sb_keep" | while IFS= read -r sb_line; do
            printf '%s%s%s\n' "$c_dim" "$(fit "› $sb_line")" "$c_off"
        done
        [ -z "${1:-}" ] || fit "beside: $1"
    } >"$out.view"
    case ${1:-} in
        '' | converged*)
            # Never a newline after the pane's last row: that would scroll
            # the bar away.
            printf '\033[H'
            awk -v r="$rows" 'NR > r { exit } { if (NR > 1) printf "\n"; printf "%s\033[K", $0 }' "$out.view"
            printf '\033[J'
            ;;
        *)
            # Failed or timed out: the whole output, to read why; the
            # pane scrolls to its end.
            printf '\033[H\033[2J'
            sed -n 2p "$out.view"
            cat "$out"
            [ "$rc" -eq 0 ] || printf '(status command exited %s)\n' "$rc"
            printf 'beside: %s\n' "$1"
            ;;
    esac
}

# show [CLOSING]: redraws the pane: a header, the bar when there is a
# PROGRESS check, the last round's output, the status command's exit status
# when it failed, and the closing line.
show() {
    if [ -n "$bar" ]; then
        show_bar "$@"
        return
    fi
    size
    printf '\033[H\033[2J\033[3J'
    printf '%s · %s\n' "$label" "$(timing)"
    [ -z "$pct" ] || bar_line "$c_run"
    cat "$out"
    [ "$rc" -eq 0 ] || printf '(status command exited %s)\n' "$rc"
    [ -z "${1:-}" ] || printf 'beside: %s\n' "$1"
}

# tell_rex: the pane's state with how far along it is, for Rex's tab and
# session indicators.
msg="Watching $*"
tell_rex() {
    [ -n "$pct" ] || return 0
    # The percentage first: Rex cuts a long message short.
    tr_msg="$pct%"
    [ -z "$steps" ] || tr_msg="$tr_msg ($steps)"
    report working "$tr_msg · $msg" "$pct"
}

# finish STATUS CLOSING: the last view; never returns.
finish() {
    show "$2"
    [ -z "$bar" ] || printf '\033[?25h'
    rm -rf "$work"
    exit "$1"
}

# shellcheck disable=SC2329 # runs from the trap
stopped() {
    [ -z "$pid" ] || stop "$pid"
    finish 130 "stopped after $(fmt_secs $(($(now) - start)))"
}
trap stopped INT TERM
# The pane was closed: nothing to show any more, only cleaning up.
# shellcheck disable=SC2329 # runs from the trap
hung_up() {
    [ -z "$pid" ] || stop "$pid"
    [ -z "$bar" ] || printf '\033[?25h'
    rm -rf "$work"
    exit 129
}
trap hung_up HUP

# The compact view redraws in place, without a cursor.
if [ -n "$bar" ]; then
    printf '\033[?25l\033[H\033[2J'
    show
fi

while :; do
    [ "$(now)" -lt "$deadline" ] || finish 124 "timed out after $(fmt_secs $(($(now) - start)))"
    round=$((round + 1))
    run_until_deadline /dev/null "$@"
    rc=$?
    cmp -s "$out.next" "$out" || changed=$(now)
    mv "$out.next" "$out"
    if [ "$rc" -eq 124 ] && [ "$(now)" -ge "$deadline" ]; then
        rc=0
        finish 124 "timed out after $(fmt_secs $(($(now) - start))) (round $round did not finish)"
    fi
    if [ -n "$fail_cmd" ] && run_until_deadline "$out" sh -c "$fail_cmd"; then
        finish 1 "failed after $(fmt_secs $(($(now) - start))): the --fail check matched"
    fi
    if [ -n "$until_cmd" ]; then
        run_until_deadline "$out" sh -c "$until_cmd" && ok=1 || ok=''
    else
        [ "$rc" -eq 0 ] && ok=1 || ok=''
    fi
    if [ -n "$progress_cmd" ] && run_until_deadline "$out" sh -c "$progress_cmd"; then
        parse_progress <"$out.next"
        tell_rex
    fi
    [ -z "$ok" ] || finish 0 "converged after $(fmt_secs $(($(now) - start))) ($round rounds)"
    show
    nap=$every
    left=$((deadline - $(now)))
    [ "$nap" -le "$left" ] || nap=$left
    if [ -z "$bar" ]; then
        [ "$nap" -le 0 ] || sleep "$nap"
        continue
    fi
    # The compact view: the spinner and the times move every second.
    while [ "$nap" -gt 0 ]; do
        sleep 1
        nap=$((nap - 1))
        tick=$((tick + 1))
        show
    done
done
