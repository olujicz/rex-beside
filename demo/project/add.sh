#!/bin/sh
# The code under test: prints the sum of two numbers. It has a bug that the
# demo finds with the tests and then fixes.
echo $(($1 - $2))
