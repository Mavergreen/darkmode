#!/bin/sh
# platform: macOS-only -- reads the plists records writes with plutil and PlistBuddy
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

# tree <name> [catalogue-of-dm.x] [another fix]: a proof dir with the base manifest
tree() {
    d=$T/$1; mkdir -p "$d/apps"; cat=${2:-'"button.push"'}
    cat > "$d/fixes.json" <<EOF
{"schema": 1, "fixes": [
 {"id": "dm.appviews.fixed-getter.v1", "kinds": ["draw.custom"], "scope": "app",
  "params": ["class", "getter", "role"], "catalogue": ["role.adaptive"], "module": "ds_appviews.c"},
 {"id": "dm.bare.v1", "kinds": ["web.content"], "scope": "app", "params": ["class"], "catalogue": [], "module": "ds_webview.c"},
 {"id": "dm.x.v1", "kinds": [], "scope": "general", "params": [], "catalogue": [$cat], "module": "ds_paint.c"}${3:+,
 $3}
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
# drecord <dir> <bundle-id> <scores-json> [scenario]: proven, with an analyzer report
drecord() {
    cat > "$1/apps/$2.json" <<EOF
{"schema": 1, "bundle_id": "$2", "name": "X", "kind": "app", "proven": null, "analyzer": $an,
 "fixes": {}, "findings": [], "driven": {"scenario": "${4:-ed}", "scores": $3, "captures_sha256": "cd"},
 "verdict": "proven", "date": "2026-11-29"}
EOF
}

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

# system fixes: every app gets them, no record lists them, only they cite menubar.* and friends
printf '# gates-sha256 x\n# os 27\nrole.adaptive surface dark=0.1 light=1\nbutton.push face dark=0.1 light=1\nmenubar.x bar dark=0.1 light=1\n' > "$T/ref-sys.txt"
sys='{"id": "dm.sys.v1", "kinds": [], "scope": "system", "params": [], "catalogue": ["menubar.x"], "module": "ds_x.c"}'
srun() { "$R" check "$1" "$T/ref-sys.txt" 2>&1; }
d=$(tree sysgood '"button.push"' "$sys")
expect "a system fix, exit 0" "$(srun "$d" >/dev/null; echo $?)" 0
d=$(tree syskinds '"button.push"' "$(echo "$sys" | sed 's/"kinds": \[\]/"kinds": ["draw.custom"]/')")
has "a system fix with kinds" "$(srun "$d")" "fixes.json: dm.sys.v1: a system fix covers no finding kinds"
d=$(tree sysparams '"button.push"' "$(echo "$sys" | sed 's/"params": \[\]/"params": ["class"]/')")
has "a system fix with params" "$(srun "$d")" "fixes.json: dm.sys.v1: a system fix takes no params"
d=$(tree sysrecord '"button.push"' "$sys"); record "$d" com.example.x '{"dm.sys.v1": []}' '[]' unproven null
has "a record listing a system fix" "$(srun "$d")" "apps/com.example.x.json: dm.sys.v1 is a system fix: no record lists it"
d=$(tree syscite '"menubar.x"')
has "menubar.* cited by another fix" "$(srun "$d")" "fixes.json: dm.x.v1 cites menubar.x, which proves only system fixes"
d=$(tree sysrole '"button.push"' "$(echo "$sys" | sed 's/"menubar.x"/"role.adaptive"/')")
has "a system fix citing a role entry" "$(srun "$d")" "fixes.json: dm.sys.v1 cites role.adaptive; a system fix cites only menubar.*, statusitems.*, dock.*"
d=$(tree offname); record "$d" off '{}' '[]' unproven null
has "a record named off" "$(srun "$d")" "apps/off.json: off is reserved"
d=$(tree provenname); record "$d" proven '{}' '[]' unproven null
has "a record named proven" "$(srun "$d")" "apps/proven.json: proven is reserved"
d=$(tree unpaintedname); record "$d" unpainted '{}' '[]' unproven null
has "a record named unpainted" "$(srun "$d")" "apps/unpainted.json: unpainted is reserved"
d=$(tree sysoff '"button.push"' "$(echo "$sys" | sed 's/}$/, "off": true}/')")
"$R" params "$d" "$T/sysoff.plist" 2>/dev/null
expect "off into params" "$(plutil -convert json -o - "$T/sysoff.plist" 2>/dev/null)" '{"off":["dm.sys.v1"]}'
d=$(tree syson '"button.push"' "$sys")
"$R" params "$d" "$T/syson.plist" 2>/dev/null
expect "nothing off: no off key" "$(plutil -convert json -o - "$T/syson.plist" 2>/dev/null)" '{}'

# params: every record's rows, proven or not, under its bundle id
d=$(tree params); record "$d" com.example.x "{\"dm.appviews.fixed-getter.v1\": [$row]}" '[]' unproven null
record "$d" com.example.y '{"dm.bare.v1": [{"class": "W1"}, {"class": "W2"}]}' '[]' unproven null
"$R" params "$d" "$T/p.plist"; st=$?
pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$T/p.plist" 2>&1; }
expect "params: exit 0" "$st" 0
expect "params: an unproven record's row" "$(pb com.example.x:dm.appviews.fixed-getter.v1:0:class)" "ABColoredView"
expect "params: its role" "$(pb com.example.x:dm.appviews.fixed-getter.v1:0:role)" "adaptive"
expect "params: a second row" "$(pb com.example.y:dm.bare.v1:1:class)" "W2"

# paints: false: the app paints itself; params lists it under unpainted, sorted; it lists the answer only
ans='{"id": "dm.appearance.v1", "kinds": [], "scope": "app", "params": [], "catalogue": [], "module": "ds_appearance.c"}'
paints() { sed "s/\"verdict\"/\"paints\": $3, \"verdict\"/" "$1/apps/$2.json" > "$1/p.tmp" && mv "$1/p.tmp" "$1/apps/$2.json"; }
d=$(tree paints '"button.push"' "$ans")
record "$d" com.example.y '{"dm.appearance.v1": []}' '[]' unproven null; paints "$d" com.example.y false
record "$d" com.example.w '{}' '[]' unproven null; paints "$d" com.example.w false
record "$d" com.example.x "{\"dm.appearance.v1\": [], \"dm.appviews.fixed-getter.v1\": [$row]}" '[]' unproven null; paints "$d" com.example.x true
out=$(run "$d"); st=$?
expect "paints false (and true): exit 0" "$st" 0
"$R" params "$d" "$T/paints.plist" 2>/dev/null
ppb() { /usr/libexec/PlistBuddy -c "Print :$1" "$T/paints.plist" 2>/dev/null; }
expect "paints false: unpainted's first, sorted" "$(ppb unpainted:0)" com.example.w
expect "paints false: unpainted's second" "$(ppb unpainted:1)" com.example.y
expect "paints false: no third" "$(ppb unpainted:2 >/dev/null; echo $?)" 1
expect "paints false: its answer, no rows" "$(ppb com.example.y:dm.appearance.v1:0 >/dev/null; echo $?)$(ppb com.example.y:dm.appearance.v1 >/dev/null; echo $?)" 10
d=$(tree paintsfix '"button.push"' "$ans")
record "$d" com.example.y '{"dm.appearance.v1": [], "dm.bare.v1": [{"class": "W1"}]}' '[]' unproven null; paints "$d" com.example.y false
out=$(run "$d"); st=$?
expect "paints false with a painting fix: exit 1" "$st" 1
has "paints false with a painting fix: says so" "$out" "apps/com.example.y.json: paints is false, but it lists dm.bare.v1: an app that paints itself gets only dm.appearance.v1"
d=$(tree paintsno); record "$d" com.example.x '{}' '[]' unproven null
sed 's/"verdict"/"paints": "no", "verdict"/' "$d/apps/com.example.x.json" > "$d/x.tmp" && mv "$d/x.tmp" "$d/apps/com.example.x.json"
has "paints not a boolean" "$(run "$d")" "apps/com.example.x.json: paints is not a boolean"

# allow: proven records only, sorted, and only from a tree records check passes
# (it takes check's arguments: the reference, the apps reference, the corpus)
mkdir -p "$T/allowcorpus"
for b in a b; do printf 'app com.example.%s\nstate new\n  wait 1\n' $b > "$T/allowcorpus/$b.corpus"; done
printf 'margin 0.02\nnoise 0.006\nceiling light_area=0.05 low_contrast_text=0.10\n' > "$T/allow-apps.txt"
aallow() { "$R" allow "$1" "$T/ref.txt" --apps-reference "$T/allow-apps.txt" --expect-apps "$T/allowcorpus" 2>/dev/null; }
asc='{"new": {"light_area": 0.01, "low_contrast_text": 0.02, "restore": 0, "switch": 0, "crash": 0}}'
d=$(tree allow); drecord "$d" com.example.b "$asc" b; drecord "$d" com.example.a "$asc" a
record "$d" com.example.c '{}' '[]' unproven null
expect "allow: the proven ones, sorted" "$(aallow "$d")" "allow: com.example.a
allow: com.example.b"
d=$(tree allownone); record "$d" com.example.a '{}' '[]' unproven null; record "$d" com.example.b '{}' '[]' unproven null
expect "allow: none proven, nothing printed" "$(aallow "$d")" ""
d=$(tree allowbad); drecord "$d" com.example.a "$asc" a
drecord "$d" com.example.b '{"new": {"light_area": 0.5, "low_contrast_text": 0.02, "restore": 0, "switch": 0, "crash": 0}}' b
out=$(aallow "$d" 2>/dev/null); st=$?
expect "allow: a tree check refuses, exit 1" "$st" 1
expect "allow: ... and nothing on stdout" "$out" ""

# the driven bar: a proven record's driven scores against Mojave's (an apps reference)
printf '# Mojave 10.14.6\nmargin 0.02\nnoise 0.006\nceiling light_area=0.05 low_contrast_text=0.10\ned new light_area=0.01 low_contrast_text=0.20\n' > "$T/apps-ref.txt"
sc() { printf '{"new": {"light_area": %s, "low_contrast_text": %s, "restore": %s, "switch": %s, "crash": %s}%s}' "$1" "$2" "$3" "${SW:-0}" "$4" "${5:-}"; }
mkdir -p "$T/barcorpus"; printf 'app com.example.x\nstate new\n  wait 1\n' > "$T/barcorpus/ed.corpus"
printf 'app com.example.other\nstate new\n  wait 1\n' > "$T/barcorpus/other.corpus"
arun() { "$R" check "$1" "$T/ref.txt" --apps-reference "${2:-$T/apps-ref.txt}" --expect-apps "$T/barcorpus" 2>&1; }
# (the corpus names com.example.other too: each bar tree has a record for it)
orec() { record "$1" com.example.other '{}' '[]' unproven null; }
d=$(tree barok); orec "$d"; drecord "$d" com.example.x "$(sc 0.02 0.21 0 0)"
out=$(arun "$d"); st=$?
expect "bar: within it, exit 0" "$st" 0
expect "bar: within it, last line" "$(echo "$out" | tail -1)" "RECORDS OK"
d=$(tree barover); orec "$d"; drecord "$d" com.example.x "$(sc 0.01 0.25 0 0)"
has "bar: over it" "$(arun "$d")" "apps/com.example.x.json: driven new low_contrast_text 0.2500 over the bar 0.2200"
d=$(tree barceil); orec "$d"; drecord "$d" com.example.x "$(sc 0.01 0.20 0 0 ', "prefs": {"light_area": 0.06, "low_contrast_text": 0, "restore": 0, "switch": 0, "crash": 0}')"
has "bar: a state Mojave lacks, over the ceiling" "$(arun "$d")" "apps/com.example.x.json: driven prefs light_area 0.0600 over the ceiling 0.0500"
d=$(tree barcrash); orec "$d"; drecord "$d" com.example.x "$(sc 0.01 0.20 0.003 1)"
out=$(arun "$d")
has "bar: a crash fails" "$out" "apps/com.example.x.json: driven new crash 1"
case "$out" in *"restore"*) printf '%-60s FAIL\n    got: %s\n' "bar: a restore within the noise passes" "$out"; fail=1 ;; *) printf '%-60s ok\n' "bar: a restore within the noise passes" ;; esac
# restore and switch: within the noise (the reference's noise line), not exactly 0
d=$(tree barrestore); orec "$d"; drecord "$d" com.example.x "$(sc 0.01 0.20 0.007 0)"
has "bar: a restore over the noise fails" "$(arun "$d")" "apps/com.example.x.json: driven new restore 0.0070 over the noise 0.0060"
d=$(tree barswitch); orec "$d"; drecord "$d" com.example.x "$(SW=0.007 sc 0.01 0.20 0 0)"
has "bar: a switch over the noise fails" "$(arun "$d")" "apps/com.example.x.json: driven new switch 0.0070 over the noise 0.0060"
d=$(tree barswitchok); orec "$d"; drecord "$d" com.example.x "$(SW=0.003 sc 0.01 0.20 0.003 0)"
out=$(arun "$d"); st=$?
expect "bar: restore and switch within the noise, exit 0" "$st" 0
d=$(tree barnoswitch); orec "$d"; drecord "$d" com.example.x '{"new": {"light_area": 0.01, "low_contrast_text": 0.20, "restore": 0, "crash": 0}}'
has "bar: no switch score" "$(arun "$d")" "apps/com.example.x.json: driven new: no switch"
printf 'margin 0.02\nceiling light_area=0.05 low_contrast_text=0.10\ned new light_area=0.01 low_contrast_text=0.20\n' > "$T/apps-nonoise.txt"
has "bar: a reference with no noise line is refused" "$(arun "$d" "$T/apps-nonoise.txt")" "no noise line"
d=$(tree barnodriven); orec "$d"; record "$d" com.example.x '{}' '[]' proven "$an"
has "bar: proven with no driven run" "$(arun "$d")" "apps/com.example.x.json: proven without a driven run"
d=$(tree barnoref); drecord "$d" com.example.x "$(sc 0.01 0.20 0 0)"
has "bar: no apps reference" "$(run "$d")" "apps/com.example.x.json: proven, but there is no apps reference to hold it to (needs Mojave; regenerate: sh gates/native.sh"
# the bar can't be passed by leaving things out
d=$(tree barwrong); orec "$d"; drecord "$d" com.example.x "$(sc 0.01 0.20 0 0)" other
has "bar: a scenario that drives another app" "$(arun "$d")" "apps/com.example.x.json: driven scenario other drives com.example.other, not this app"
printf 'margin 0.02\nnoise 0.006\nceiling light_area=0.05 low_contrast_text=0.10\ned new light_area=0.01 low_contrast_text=0.20\ned prefs light_area=0.01 low_contrast_text=0.20\n' > "$T/apps-ref2.txt"
d=$(tree barpart); orec "$d"; drecord "$d" com.example.x "$(sc 0.01 0.20 0 0)"
has "bar: a state Mojave has, left out" "$(arun "$d" "$T/apps-ref2.txt")" "apps/com.example.x.json: driven has no score for prefs, which the apps reference has"
d=$(tree barunknown); orec "$d"; drecord "$d" com.example.x "$(sc 0.01 0.20 0 0)" edd
has "bar: a scenario with no corpus file" "$(arun "$d")" "apps/com.example.x.json: driven scenario edd is not a corpus app"
d=$(tree bargeneric); orec "$d"; drecord "$d" com.example.x "$(sc 0.01 0.04 0 0)" generic-com.example.x
out=$(arun "$d"); st=$?
expect "bar: generic-<its own id>, under the ceiling, exit 0" "$st" 0
d=$(tree bargenericother); orec "$d"; drecord "$d" com.example.x "$(sc 0.01 0.04 0 0)" generic-com.example.other
has "bar: generic- for another app" "$(arun "$d")" "apps/com.example.x.json: driven scenario generic-com.example.other drives com.example.other, not this app"
d=$(tree barnocorpus); drecord "$d" com.example.x "$(sc 0.01 0.20 0 0)"
has "bar: a corpus scenario needs the corpus dir" "$("$R" check "$d" "$T/ref.txt" --apps-reference "$T/apps-ref.txt" 2>&1)" "apps/com.example.x.json: driven scenario ed: no corpus dir to tie it to this app (--expect-apps)"

printf 'margin 0.02\n' > "$T/apps-bad.txt"
out=$("$R" check "$d" "$T/ref.txt" --apps-reference "$T/apps-bad.txt" 2>&1); st=$?
has "bar: a reference with no ceiling is refused" "$out" "no ceiling line"

# --expect-apps: every app a corpus drives has a record
d=$(tree expect); record "$d" com.example.x '{}' '[]' unproven null
mkdir -p "$T/corpus"; printf 'app com.example.x\nwindow X\n' > "$T/corpus/a.corpus"; printf 'app com.example.gone\n' > "$T/corpus/b.corpus"
out=$("$R" check "$d" "$T/ref.txt" --expect-apps "$T/corpus" 2>&1); st=$?
expect "expect-apps: a missing record fails" "$st" 1
has "expect-apps: names the app and its corpus" "$out" "no record for com.example.gone (b.corpus)"
rm "$T/corpus/b.corpus"
expect "expect-apps: all present, exit 0" "$("$R" check "$d" "$T/ref.txt" --expect-apps "$T/corpus" >/dev/null 2>&1; echo $?)" 0
# the real tree: every corpus app and helper has a record
ref=$(ls "$DIR"/../gates/reference/macos-*.txt 2>/dev/null | tail -1)
out=$("$R" check "$DIR" "${ref:--}" --expect-apps "$DIR/../gates/corpus" 2>&1); st=$?
expect "the real proof dir covers the corpus" "$st" 0
[ $st = 0 ] || printf '%s\n' "$out" | grep "no record" | sed 's/^/    /'

if [ $fail = 0 ]; then echo "TEST_RECORDS OK"; else echo "TEST_RECORDS FAIL"; exit 1; fi
