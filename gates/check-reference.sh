#!/bin/sh
# platform: macOS-only -- the modern Mac host: builds gates/analyze against its Cocoa, drives the 10.9 VM over ssh
# gates/check-reference.sh — host only: the newest catalogue reference must have been made from
# this catalogue. Fails when a gate source (catalogue.m, the harness, the rule language) changed
# since; skips, saying how to make one, when there is none.
cd "$(dirname "$0")/.." || exit 1
# the newest by version, compared field by field (10.9's sort has no -V)
ref=$(ls gates/reference/macos-*.txt 2>/dev/null | awk '{ v = $0; sub(/.*macos-/, "", v); sub(/\.txt$/, "", v); split(v, a, "."); printf "%06d%06d%06d %s\n", a[1], a[2], a[3], $0 }' | sort | tail -1 | cut -d" " -f2-)
[ -n "$ref" ] || { echo "gates-check: SKIP: no reference in gates/reference/; regenerate: sh gates/reference.sh, on macOS 10.14+ (reference/ARTIFACTS.md)"; exit 0; }
want=$(sh gates/reference.sh --hash)
have=$(sed -n 's/^# gates-sha256 //p' "$ref")
[ "$want" = "$have" ] || { echo "gates-check: $ref is stale (the gate sources changed): run sh gates/reference.sh"; exit 1; }
echo "GATES-CHECK OK ($ref)"
