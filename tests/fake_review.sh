#!/bin/sh
# A stand-in review tool for the tests, so they don't need tuicr.
#   fake_review.sh open DIR ARGS...  writes ARGS to DIR/args, one per line,
#                                    then waits until DIR/quit exists; exits
#                                    1 after half a second when DIR/fail
#                                    exists (later than Rex's 250 ms, so
#                                    Rex alone wouldn't keep the pane)
#   fake_review.sh comments DIR      prints DIR/result.json, else a result
#                                    saying nothing was reviewed; exits 3
#                                    when DIR/broken exists
mode=$1 dir=$2
shift 2
case $mode in
    open)
        printf '%s\n' "$@" >"$dir/args"
        if [ -e "$dir/fail" ]; then
            echo "fake failed" >&2
            sleep 0.5
            exit 1
        fi
        while [ ! -e "$dir/quit" ]; do sleep 0.1; done
        rm -f "$dir/quit"
        ;;
    comments)
        if [ -e "$dir/broken" ]; then
            echo "broken" >&2
            exit 3
        fi
        if [ -e "$dir/result.json" ]; then
            cat "$dir/result.json"
        else
            echo '{"status":"nothing_reviewed","comments":[]}'
        fi
        ;;
    *) exit 2 ;;
esac
