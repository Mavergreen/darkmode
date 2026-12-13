#!/bin/sh
# platform: host-agnostic
# gates/suite.sh <suite> [args] — run one integration suite for the test suite (CMakeLists.txt).
# Prints its last line; on a failure (a nonzero exit, or a FAIL on any
# line) prints the lines that say FAIL as well, and exits 1. A suite piped
# straight through `tail -1` gives make tail's status: a red suite passed.
out=$("$@" 2>&1); st=$?
fails=$(printf '%s\n' "$out" | grep 'FAIL')
if [ $st -ne 0 ] || [ -n "$fails" ]; then
    if [ -n "$fails" ]; then printf '%s\n' "$fails"; else printf '%s\n' "$out" | tail -1; echo "exit $st"; fi
    exit 1
fi
printf '%s\n' "$out" | tail -1
