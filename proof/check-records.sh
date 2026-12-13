#!/bin/sh
# platform: host-agnostic
# proof/check-records.sh [records-tool] — the records and the manifest against the newest
# references there are (none in a clone: reference/ARTIFACTS.md), from the top of the tree.
R=${1:-proof/records}
ref=$(ls gates/reference/macos-*.txt 2>/dev/null | tail -1)
aref=$(ls gates/reference/apps-macos-*.txt 2>/dev/null | tail -1)
exec "$R" check proof "${ref:--}" --expect-apps gates/corpus ${aref:+--apps-reference "$aref" --apps-bars proof/apps-bars.txt}
