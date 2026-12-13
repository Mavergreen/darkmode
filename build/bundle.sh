#!/bin/sh
# platform: host-agnostic
# build/bundle.sh <records-tool> <payload> <bundle> — the payload as a MIP bundle, from the top of
# a built tree. The records are checked first: a record the gate refuses never reaches a bundle.
set -u
log=$(sh proof/check-records.sh "$1" 2>&1) || { printf '%s\n' "$log"; exit 1; }
RECORDS="$1" sh mipbundle.sh "$2" targets.conf "$3" proof
