#!/bin/sh
# Tests proof/records against small proof trees built here.
# Last line: TEST_RECORDS OK / TEST_RECORDS FAIL.
DIR="$(cd "$(dirname "$0")" && pwd)"
R=${RECORDS:-$DIR/records}
T=$(mktemp -d /tmp/test_records.XXXXXX)
trap 'rm -rf "$T"' EXIT
fail=0
expect() { if [ "$2" = "$3" ]; then printf '%-60s ok\n' "$1"; else printf '%-60s FAIL\n    got:  %s\n    want: %s\n' "$1" "$2" "$3"; fail=1; fi; }
has() { case "$2" in *"$3"*) printf '%-60s ok\n' "$1" ;; *) printf '%-60s FAIL\n    got:  %s\n    want: ...%s...\n' "$1" "$2" "$3"; fail=1 ;; esac; }

printf '# gates-sha256 x\n# os 27\nrole.adaptive surface dark=0.1 light=1\nbutton.push face dark=0.1 light=1\n' > "$T/ref.txt"

# tree <name> [catalogue-of-dm.x]: a proof dir with the base manifest
tree() {
    d=$T/$1; mkdir -p "$d/apps"; cat=${2:-'"button.push"'}
    cat > "$d/fixes.json" <<EOF
{"schema": 1, "fixes": [
 {"id": "dm.appviews.fixed-getter.v1", "kinds": ["draw.custom"], "scope": "app",
  "params": ["class", "getter", "role"], "catalogue": ["role.adaptive"], "module": "ds_appviews.c"},
 {"id": "dm.bare.v1", "kinds": ["web.content"], "scope": "app", "params": ["class"], "catalogue": [], "module": "ds_webview.c"},
 {"id": "dm.x.v1", "kinds": [], "scope": "general", "params": [], "catalogue": [$cat], "module": "ds_paint.c"}
]}
EOF
    echo "$d"
}
# record <dir> <bundle-id> <fixes-json> <findings-json> <verdict> <analyzer-json> [file name]
record() {
    cat > "$1/apps/${7:-$2.json}" <<EOF
{"schema": 1, "bundle_id": "$2", "name": "X", "kind": "app", "proven": null,
 "analyzer": $6, "fixes": $3, "findings": $4, "driven": null, "verdict": "$5", "date": "2026-11-29"}
EOF
}
run() { "$R" check "$1" "$T/ref.txt" 2>&1; }
row='{"class": "ABColoredView", "getter": "backgroundColor", "role": "adaptive"}'
an='{"report_sha256": "ab", "drydock_version": "1"}'

d=$(tree good); record "$d" com.example.x "{\"dm.appviews.fixed-getter.v1\": [$row]}" '[]' unproven null
out=$(run "$d"); st=$?
expect "good: exit 0" "$st" 0
expect "good: last line" "$(echo "$out" | tail -1)" "RECORDS OK"

d=$(tree noanalyzer); record "$d" com.example.x '{}' '[]' proven null
out=$(run "$d"); st=$?
expect "proven without analyzer: exit 1" "$st" 1
has "proven without analyzer: says so" "$out" "RECORDS: apps/com.example.x.json: proven without an analyzer report"
expect "proven without analyzer: last line" "$(echo "$out" | tail -1)" "RECORDS FAIL"

d=$(tree blocking); record "$d" com.example.x '{}' '[{"id": "f1", "kind": "draw.custom", "verdict": "UNCOVERED"}]' proven "$an"
has "blocking finding" "$(run "$d")" "apps/com.example.x.json: proven with blocking finding f1"

d=$(tree unresolved); record "$d" com.example.x '{}' '[{"id": "f2", "kind": "color.literal", "verdict": "UNRESOLVED"}]' proven "$an"
has "unresolved finding blocks too" "$(run "$d")" "proven with blocking finding f2"

d=$(tree unknownfix); record "$d" com.example.x '{"dm.nope.v1": [{}]}' '[]' unproven null
has "unknown fix" "$(run "$d")" "apps/com.example.x.json: unknown fix dm.nope.v1"

d=$(tree badkey); record "$d" com.example.x '{"dm.appviews.fixed-getter.v1": [{"class": "A", "getr": "b"}]}' '[]' unproven null
has "unknown param key" "$(run "$d")" "apps/com.example.x.json: dm.appviews.fixed-getter.v1 row 1: unknown key getr"

rows=$row; i=1; while [ $i -lt 9 ]; do rows="$rows, $row"; i=$((i + 1)); done
d=$(tree toomany); record "$d" com.example.x "{\"dm.appviews.fixed-getter.v1\": [$rows]}" '[]' unproven null
has "too many rows" "$(run "$d")" "apps/com.example.x.json: dm.appviews.fixed-getter.v1: 9 rows, at most 8"

d=$(tree badrole); record "$d" com.example.x '{"dm.appviews.fixed-getter.v1": [{"class": "A", "role": "purple"}]}' '[]' unproven null
has "unknown role" "$(run "$d")" "apps/com.example.x.json: dm.appviews.fixed-getter.v1 row 1: unknown role purple"

d=$(tree nocat '"fix.nope"'); record "$d" com.example.x '{}' '[]' unproven null
has "catalogue entry missing" "$(run "$d")" "RECORDS: fixes.json: dm.x.v1: catalogue entry fix.nope not in $T/ref.txt"

d=$(tree noreason); record "$d" com.example.x '{}' '[{"id": "f3", "kind": "image.light", "verdict": "EXCEPTED"}]' unproven null
has "excepted without reason" "$(run "$d")" "apps/com.example.x.json: finding f3: EXCEPTED without a reason"

d=$(tree unproved); record "$d" com.example.x '{}' '[{"id": "f4", "kind": "web.content", "verdict": "COVERED", "fix": "dm.bare.v1"}]' unproven null
has "covered by a fix nothing proves" "$(run "$d")" "apps/com.example.x.json: finding f4: COVERED by dm.bare.v1, which no catalogue entry proves"

d=$(tree badverdict); record "$d" com.example.x '{}' '[{"id": "f5", "kind": "web.content", "verdict": "MAYBE"}]' unproven null
has "unknown verdict" "$(run "$d")" "apps/com.example.x.json: finding f5: unknown verdict MAYBE"

d=$(tree badname); record "$d" com.example.x '{}' '[]' unproven null other.json
has "file name must be the bundle id" "$(run "$d")" "apps/other.json: file name does not match bundle_id com.example.x"

d=$(tree badjson); printf '{"schema": 1, "bundle_id": ' > "$d/apps/com.example.x.json"
has "unreadable record" "$(run "$d")" "apps/com.example.x.json: not valid JSON"

# every declared param is required in a row
d=$(tree missingparam); record "$d" com.example.x '{"dm.appviews.fixed-getter.v1": [{"class": "V", "role": "adaptive"}]}' '[]' unproven null
has "a row missing a declared param" "$(run "$d")" "apps/com.example.x.json: dm.appviews.fixed-getter.v1 row 1: no getter"
# a row given twice
d=$(tree duprow); record "$d" com.example.x "{\"dm.appviews.fixed-getter.v1\": [$row, $row]}" '[]' unproven null
has "a duplicate row" "$(run "$d")" "apps/com.example.x.json: dm.appviews.fixed-getter.v1 row 2: the same as row 1"
# a role the fix's own catalogue doesn't prove
d=$(tree roleproof); printf '# gates-sha256 x\n# os 27\nfix.adaptive fill dark=0.1 light=1\nbutton.push face dark=0.1 light=1\n' > "$T/ref-role.txt"
sed 's/"catalogue": \["role.adaptive"\]/"catalogue": ["fix.adaptive"]/' "$d/fixes.json" > "$d/f.tmp" && mv "$d/f.tmp" "$d/fixes.json"
record "$d" com.example.x '{"dm.appviews.fixed-getter.v1": [{"class": "V", "getter": "g", "role": "window-background"}]}' '[]' unproven null
has "a role its fix doesn't prove" "$("$R" check "$d" "$T/ref-role.txt" 2>&1)" "dm.appviews.fixed-getter.v1 row 1: role window-background, which its catalogue doesn't prove (no fix.window-background)"
record "$d" com.example.x '{"dm.appviews.fixed-getter.v1": [{"class": "V", "getter": "g", "role": "adaptive"}]}' '[]' unproven null
expect "a role its fix proves, exit 0" "$("$R" check "$d" "$T/ref-role.txt" >/dev/null 2>&1; echo $?)" 0
# proven needs the analyzer report's digest
d=$(tree nodigest); record "$d" com.example.x '{}' '[]' proven '{"drydock_version": "1"}'
has "proven without the report digest" "$(run "$d")" "apps/com.example.x.json: proven without an analyzer report digest"

# a fix.<role> catalogue entry proves the fixed getter only
d=$(tree fixcite); printf '# gates-sha256 x\n# os 27\nfix.adaptive fill dark=0.1 light=1\nbutton.push face dark=0.1 light=1\n' > "$T/ref-fix.txt"
sed 's/"catalogue": \[\], "module": "ds_webview.c"/"catalogue": ["fix.adaptive"], "module": "ds_webview.c"/' "$d/fixes.json" > "$d/f.tmp" && mv "$d/f.tmp" "$d/fixes.json"
has "a fix.<role> entry cited by another fix is refused" "$("$R" check "$d" "$T/ref-fix.txt" 2>&1)" "fixes.json: dm.bare.v1 cites fix.adaptive, which proves only dm.appviews.fixed-getter.v1"

# params: every record's rows, proven or not, under its bundle id
d=$(tree params); record "$d" com.example.x "{\"dm.appviews.fixed-getter.v1\": [$row]}" '[]' unproven null
record "$d" com.example.y '{"dm.bare.v1": [{"class": "W1"}, {"class": "W2"}]}' '[]' unproven null
"$R" params "$d" "$T/p.plist"; st=$?
pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$T/p.plist" 2>&1; }
expect "params: exit 0" "$st" 0
expect "params: an unproven record's row" "$(pb com.example.x:dm.appviews.fixed-getter.v1:0:class)" "ABColoredView"
expect "params: its role" "$(pb com.example.x:dm.appviews.fixed-getter.v1:0:role)" "adaptive"
expect "params: a second row" "$(pb com.example.y:dm.bare.v1:1:class)" "W2"

# allow: proven records only, sorted
d=$(tree allow); record "$d" com.example.b '{}' '[]' proven "$an"; record "$d" com.example.a '{}' '[]' proven "$an"
record "$d" com.example.c '{}' '[]' unproven null
expect "allow: the proven ones, sorted" "$("$R" allow "$d")" "allow: com.example.a
allow: com.example.b"
d=$(tree allownone); record "$d" com.example.c '{}' '[]' unproven null
expect "allow: none proven, nothing printed" "$("$R" allow "$d")" ""

# --expect-apps: every app a corpus drives has a record
d=$(tree expect); record "$d" com.example.x '{}' '[]' unproven null
mkdir -p "$T/corpus"; printf 'app com.example.x\nwindow X\n' > "$T/corpus/a.corpus"; printf 'app com.example.gone\n' > "$T/corpus/b.corpus"
out=$("$R" check "$d" "$T/ref.txt" --expect-apps "$T/corpus" 2>&1); st=$?
expect "expect-apps: a missing record fails" "$st" 1
has "expect-apps: names the app and its corpus" "$out" "no record for com.example.gone (b.corpus)"
rm "$T/corpus/b.corpus"
expect "expect-apps: all present, exit 0" "$("$R" check "$d" "$T/ref.txt" --expect-apps "$T/corpus" >/dev/null 2>&1; echo $?)" 0
# the real tree: every corpus app and helper has a record
ref=$(ls "$DIR"/../gates/reference/macos-*.txt | tail -1)
out=$("$R" check "$DIR" "$ref" --expect-apps "$DIR/../gates/corpus" 2>&1); st=$?
expect "the real proof dir covers the corpus" "$st" 0
[ $st = 0 ] || printf '%s\n' "$out" | grep "no record" | sed 's/^/    /'

if [ $fail = 0 ]; then echo "TEST_RECORDS OK"; else echo "TEST_RECORDS FAIL"; exit 1; fi
