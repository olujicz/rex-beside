#!/bin/sh
# Sourced by bin/beside: what blocks until a pane is done, for run -w,
# watch -w, wait, review -w, review --comments, next and news. Expects
# bin/beside's rex_call and $tmo, $kflag, $all and $json.

# pane_line LABEL: the status line ("label TAB state TAB detail TAB block
# ID TAB place TAB started TAB ports") of this tab's pane labelled LABEL, or nothing
# when there is none. Fails when Rex doesn't answer.
pane_line() {
    pl_out=$(rex_call beside_status report -- label="$1") || return 1
    printf '%s\n' "$pl_out" | sed -n 1p
}

# restarted LABEL BLOCK: says that a restart of the Rex server ended LABEL's
# command, whose status nobody knows, and exits 3. Waiting for its pane would
# take forever: Rex put a shell there.
restarted() {
    echo "beside: $1 (pane $2) ended when the Rex server restarted; its command's status is unknown" >&2
    exit 3
}

# wait_pane LABEL BLOCK: waits for the command in BLOCK (at most $tmo
# seconds when set), prints what the pane shows and exits with the
# command's status; exits 75 when it still runs after $tmo. A pane started
# hidden (even one moved into view since) whose command succeeded is
# closed after that (unless -k), so hidden runs don't pile up; a failed one
# stays, in view.
wait_pane() {
    wp_status=''
    if [ -n "$tmo" ]; then
        # --for must be more than 0; with 0 it only looks.
        if [ "$tmo" != 0 ]; then
            rex wait --for "${tmo}s" "$2" >/dev/null 2>&1
            wp_status=$?
        fi
        # rex wait --for exits 1 on a timeout too, so the pane's state says
        # whether the command ended. Any other state, such as one not
        # reported yet, counts as still running.
        wp_line=$(pane_line "$1") || {
            printf "beside: Rex didn't say whether %s still runs in pane %s; collect it with beside wait %s\n" \
                "$1" "$2" "$1" >&2
            exit 75
        }
        case $(printf '%s\n' "$wp_line" | awk -F '\t' -v b="$2" '$4 == b { print $2 }') in
            done | error | idle | exited) wp_status='' ;;
            restarted) restarted "$1" "$2" ;;
            '') ;; # the pane is gone: see below
            *)
                printf 'beside: %s is still running in pane %s; collect it with beside wait %s\n' \
                    "$1" "$2" "$1" >&2
                exit 75
                ;;
        esac
    fi
    # rex wait returns the command's exit status, at once when it has ended.
    if [ -z "$wp_status" ]; then
        rex wait "$2" >/dev/null 2>&1
        wp_status=$?
    fi
    # Its result is being read here, so it is no news.
    rex_call beside_news -- seen="$2" >/dev/null 2>&1
    # It also returns 1 when the pane closes first. A pane that closed
    # after its command ended (one not kept) has nothing more to show.
    if ! rex block inspect "$2" >/dev/null 2>&1; then
        case $wp_status in
            1)
                echo "beside: the $1 pane was closed before the command finished" >&2
                exit 1
                ;;
            3)
                # rex wait found no pane: it closed before the wait began.
                echo "beside: the $1 pane was closed before beside could wait for it; its command's status is unknown" >&2
                exit 3
                ;;
        esac
        exit "$wp_status"
    fi
    # The terminal may still be drawing the last output: capture until two
    # captures agree, for at most about a second.
    wp_prev=$(rex capture -b "$2" --trim --unwrap 2>/dev/null)
    wp_i=0
    while [ $wp_i -lt 5 ]; do
        sleep 0.2
        wp_cur=$(rex capture -b "$2" --trim --unwrap 2>/dev/null)
        [ "$wp_cur" = "$wp_prev" ] && break
        wp_prev=$wp_cur
        wp_i=$((wp_i + 1))
    done
    [ -z "$wp_prev" ] || printf '%s\n' "$wp_prev"
    if [ "$wp_status" = 0 ] && [ -z "$kflag" ] &&
        [ "$(pane_line "$1" | awk -F '\t' -v b="$2" '$4 == b { print $6 }')" = hidden ]; then
        rex block close "$2" >/dev/null 2>&1
    fi
    exit "$wp_status"
}

# wait_label LABEL: wait_pane for this tab's pane labelled LABEL.
wait_label() {
    # A question Rex didn't answer (the client said why) isn't a missing pane.
    wl_line=$(pane_line "$1") || exit 1
    wl_block=$(printf '%s\n' "$wl_line" | cut -f 4)
    if [ -z "$wl_block" ]; then
        echo "beside: no pane labelled $1 that rex-beside opened in this tab" >&2
        exit 1
    fi
    [ "$(printf '%s\n' "$wl_line" | cut -f 2)" != restarted ] || restarted "$1" "$wl_block"
    wait_pane "$1" "$wl_block"
}

# review_comments FIELD... -- ARGS...: the comments action's FIELDs for
# this repository.
review_comments() {
    set -- "$@" cwd="$PWD" search_path="$PATH"
    [ -z "$all" ] || set -- "$@" all=1
    rex_call beside_review_comments "$@"
}

# review_open ARGS...: the block ID of the review while it is still open,
# else nothing.
review_open() {
    ro_out=$(review_comments open block_id -- if_closed=1 "$@") || exit 1
    [ "$(printf '%s\n' "$ro_out" | sed -n 1p)" = true ] || return 0
    printf '%s\n' "$ro_out" | sed -n 2p
}

# print_review ARGS...: prints a review's comments, as text or with --json
# as JSON, and exits 0.
print_review() {
    pr_field=text
    [ -z "$json" ] || pr_field=json
    review_comments "$pr_field" -- "$@" || exit 1
    exit 0
}

# review_wait BLOCK: waits until the review in BLOCK is closed and prints
# its comments; with --timeout, exits 75 when it is still open after that.
# It asks for BLOCK's review by name, so another review of the same
# repository opened meanwhile isn't mistaken for it.
review_wait() {
    while :; do
        if [ -n "$tmo" ]; then
            # --for must be more than 0; with 0 it only looks.
            [ "$tmo" = 0 ] || rex wait --for "${tmo}s" "$1" >/dev/null 2>&1
        else
            rex wait "$1" >/dev/null 2>&1
        fi
        rw_open=$(review_open block="$1") || exit 1
        [ -n "$rw_open" ] || print_review block="$1"
        if [ -n "$tmo" ]; then
            echo "beside: the review is still open; run beside review --comments -w to keep waiting" >&2
            exit 75
        fi
        # rex wait returned while the tool still runs: don't spin.
        sleep 1
    done
}

# wait_next: beside next. Waits for something new in the shared shell and
# prints it; exits 75 when nothing came in $tmo seconds.
wait_next() {
    nx_end='' nx_polls=0
    [ -z "$tmo" ] || nx_end=$(($(date +%s) + tmo))
    while :; do
        # The client exits 100 while nothing is new.
        rex_call beside_cowork_next @next --
        nx_status=$?
        [ $nx_status = 100 ] || exit $((nx_status != 0))
        if [ -n "$nx_end" ] && [ "$(date +%s)" -ge "$nx_end" ]; then
            echo "beside: nothing new in the cowork shell yet; run beside next again" >&2
            exit 75
        fi
        # Look often at first, then less: each look reads the screen.
        nx_polls=$((nx_polls + 1))
        if [ $nx_polls -le 20 ]; then
            sleep 0.5
        elif [ $nx_polls -le 40 ]; then
            sleep 1
        else
            sleep 2
        fi
    done
}

# wait_news: beside news. Prints a line for each pane the caller opened that
# has ended since it last asked. With -w, waits for the first while one may
# still come: exits 75 after $tmo seconds, and 0 without a line when none of
# its panes runs any more, a later beside news -w took over, or the program
# that asked is gone ($BESIDE_PARENT, else the parent process).
wait_news() {
    nw_end='' nw_ask=0 nw_mine=''
    [ -z "$tmo" ] || nw_end=$(($(date +%s) + tmo))
    while :; do
        # Asking Rex costs more than looking in the folder, so it is asked at
        # first, when there is news, and else about once a minute: a pane
        # the user closed leaves no news.
        if [ $nw_ask -le 0 ]; then
            nw_out=$(rex_call beside_news enabled pending dir text --) || exit 1
            if [ "$(printf '%s\n' "$nw_out" | sed -n 1p)" != true ]; then
                echo "beside: news needs setup's agent = { wake = true }" >&2
                exit 1
            fi
            nw_text=$(printf '%s\n' "$nw_out" | sed 1,3d)
            [ -z "$nw_text" ] || printf '%s\n' "$nw_text"
            [ -n "$wait" ] && [ -z "$nw_text" ] &&
                [ "$(printf '%s\n' "$nw_out" | sed -n 2p)" = true ] || exit 0
            nw_dir=$(printf '%s\n' "$nw_out" | sed -n 3p)
            if [ -z "$nw_mine" ]; then
                { mkdir -p "$nw_dir" && printf '%s\n' $$ >"$nw_dir/.waiter"; } || exit 1
                # In use: news.lua removes folders untouched for long.
                touch "$nw_dir"
                nw_mine=1
            fi
            nw_ask=30
        fi
        if [ -n "$nw_end" ] && [ "$(date +%s)" -ge "$nw_end" ]; then
            echo "beside: no news yet" >&2
            exit 75
        fi
        sleep 2
        nw_ask=$((nw_ask - 1))
        [ "$(cat "$nw_dir/.waiter" 2>/dev/null)" = $$ ] || exit 0
        kill -0 "${BESIDE_PARENT:-$PPID}" 2>/dev/null || exit 0
        for nw_file in "$nw_dir"/*; do
            [ -e "$nw_file" ] || break
            # A moment for a beside wait that is reading this result to
            # drop it.
            sleep 1
            nw_ask=0
            break
        done
    done
}
