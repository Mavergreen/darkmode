#!/bin/sh
# platform: host-agnostic
# build/gc-check.sh <otool> <dylib> — the payload must be GC-neutral: System Preferences on
# 10.9 is garbage-collected, and an __objc_imageinfo section would mark the payload otherwise.
# A payload that fails, or that otool cannot read, is removed, so the next build makes it again.
if ! lc=$("$1" -l "$2" 2>&1); then
    printf '%s\n' "$lc" >&2
    echo "GC CHECK FAILED: $1 could not read $2's load commands" >&2
    rm -f "$2"
    exit 1
fi
if printf '%s\n' "$lc" | grep -qi imageinfo; then
    echo "GC CHECK FAILED: __objc_imageinfo present in $2" >&2
    rm -f "$2"
    exit 1
fi
echo "GC-neutral OK"
