#!/bin/sh
# Shows a detached job in a pane and exits with the job's status.
# Usage: follow.sh DIR   (DIR is a job folder, see bin/beside --_job)
#
# The pane only displays the job: closing it or killing this script leaves
# the job running. Ctrl+C is the exception: the terminal sends SIGINT to this
# pane's foreground group, not to the job, so it is forwarded to the job's
# own process group, and this script keeps following until the job ends.
dir=$1
[ -d "$dir" ] || {
    echo "follow.sh: no job folder: $dir" >&2
    exit 2
}
# type, not kind: the CLI removes kind once it has the result, which can be
# before this script starts (a watch that ends on its first round).
kind=$(cat "$dir/type" 2>/dev/null || cat "$dir/kind" 2>/dev/null)
start=$(date +%s)

# fmt_secs N: 45s, 2m13s or 1h02m (a copy of the one in bin/beside).
fmt_secs() {
    if [ "$1" -lt 60 ]; then printf '%ds\n' "$1"
    elif [ "$1" -lt 3600 ]; then printf '%dm%02ds\n' $(($1 / 60)) $(($1 % 60))
    else printf '%dh%02dm\n' $(($1 / 3600)) $(($1 % 3600 / 60))
    fi
}

# shellcheck disable=SC2329 # runs from the trap
forward_int() {
    pgid=$(cat "$dir/pgid" 2>/dev/null)
    case $pgid in '' | *[!0-9]*) return ;; esac
    # The runner leads its own group unless it started without job control;
    # then only the runner can be signalled (best effort: CMD may not get it).
    kill -INT "-$pgid" 2>/dev/null || kill -INT "$pgid" 2>/dev/null
}
trap forward_int INT

# new_bytes FILE OFFSET: prints what FILE gained after OFFSET bytes and sets
# size to its new length.
new_bytes() {
    size=$2
    [ -f "$1" ] || return 0
    size=$(wc -c <"$1")
    size=$((size + 0))
    [ "$size" -gt "$2" ] || return 0
    tail -c +$(($2 + 1)) "$1" | head -c $((size - $2))
}

out_off=0
err_off=0
seen=
tick=0
while :; do
    # Read the status first: output written before it is then all visible.
    finished=
    [ -f "$dir/status" ] && finished=1
    if [ "$kind" = watch ]; then
        now=$(cksum "$dir/view" 2>/dev/null)
        if [ -n "$now" ] && [ "$now" != "$seen" ]; then
            seen=$now
            printf '\033[H\033[2J'
            cat "$dir/view"
        fi
    else
        new_bytes "$dir/out" "$out_off"
        out_off=$size
        new_bytes "$dir/err" "$err_off"
        err_off=$size
    fi
    [ -n "$finished" ] && break
    [ -d "$dir" ] || {
        echo "follow.sh: the job folder is gone: $dir" >&2
        exit 1
    }
    sleep 0.2
    # About once a second: a runner that was killed never writes its status.
    tick=$((tick + 1))
    if [ $((tick % 5)) -eq 0 ]; then
        pgid=$(cat "$dir/pgid" 2>/dev/null)
        case $pgid in
            '' | *[!0-9]*) ;;
            *)
                # As job_gone in bin/beside: the runner, and the group it may
                # lead, where a killed runner leaves the command running.
                if ! kill -0 "$pgid" 2>/dev/null && ! kill -0 "-$pgid" 2>/dev/null &&
                    [ ! -f "$dir/status" ]; then
                    printf 'beside: the %s command ended without reporting its status\n' "$(cat "$dir/label" 2>/dev/null)"
                    : >"$dir/lost"
                    printf '1\n' >"$dir/status.tmp" && mv "$dir/status.tmp" "$dir/status"
                fi
                ;;
        esac
    fi
done

status=$(cat "$dir/status" 2>/dev/null)
status=${status:-1}
if [ "$kind" != watch ] && [ "$status" != 0 ]; then
    # From the job's start when the runner wrote it (--after starts this
    # pane later), else from this script's.
    started=$(cat "$dir/started" 2>/dev/null)
    case $started in '' | *[!0-9]*) ;; *) start=$started ;; esac
    printf '\nbeside: exit %s after %s\n' "$status" "$(fmt_secs $(($(date +%s) - start)))"
fi
# Tell the CLI the folder may go; if it already took the job (kind) away,
# the folder is ours to remove.
: >"$dir/followed"
[ -f "$dir/kind" ] || rm -rf "$dir"
exit "$status"
