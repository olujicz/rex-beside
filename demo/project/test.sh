#!/bin/sh
# The project's tests. Exits 1 when any check fails.
fail=0
check() {
    got=$(sh add.sh "$1" "$2")
    if [ "$got" = "$3" ]; then
        echo "ok    add $1 $2 = $3"
    else
        echo "FAIL  add $1 $2: want $3, got $got"
        fail=1
    fi
}
check 2 2 4
check 1 5 6
check 0 0 0
if [ $fail -eq 0 ]; then echo "all tests passed"; else echo "tests failed"; fi
exit $fail
