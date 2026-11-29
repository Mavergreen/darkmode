#!/bin/sh
# Contacts and Calendar test data, through dmgate-PIM.app (AddressBook and
# EventKit). 10.9's privacy check (TCC) attributes anything started under
# ssh to the ssh session's root process and refuses it, so the work happens
# in an app launched with `open`, ad-hoc signed as dev.mavergreen.dmgate-PIM.
# Its grant is a standing one (approved by the maintainer, 2026-11-28),
# matched to that identifier, and is refreshed each time; the data is not.
#   sh pim.teardown.sh            delete dmgate- contacts and the dmgate-Calendar
#   sh pim.teardown.sh setup      the same, then make them again
# Self-contained: it also runs before a run, with no corpus files on the VM.
set -u
mode=${1:-teardown}
W=$(mktemp -d /tmp/dmgate-pim.XXXXXX) || exit 1
trap 'pkill -9 -f "$W/dmgate-PIM.app" 2>/dev/null; rm -rf "$W"' EXIT
A=$W/dmgate-PIM.app
mkdir -p "$A/Contents/MacOS"
cat > "$W/pim.m" <<'M'
#import <Foundation/Foundation.h>
#import <AddressBook/AddressBook.h>
#import <EventKit/EventKit.h>
static NSString *P = @"dmgate-";
int main(int argc, char **argv) { @autoreleasepool {
    if (argc < 3) return 2;
    FILE *out = fopen(argv[2], "w"); if (!out) return 2;
    BOOL setup = !strcmp(argv[1], "setup");
    ABAddressBook *ab = [ABAddressBook sharedAddressBook];
    if (!ab) { fprintf(out, "FAIL no address book access\n"); return 1; }
    int gone = 0;
    for (ABPerson *p in [ab people])
        if ([[p valueForProperty:kABFirstNameProperty] hasPrefix:P]) { [ab removeRecord:p]; gone++; }
    EKEventStore *s = [[EKEventStore alloc] initWithAccessToEntityTypes:EKEntityMaskEvent];
    if ([EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent] != EKAuthorizationStatusAuthorized) {
        fprintf(out, "FAIL no calendar access\n"); return 1; }
    NSError *e = nil;
    for (EKCalendar *c in [s calendarsForEntityType:EKEntityTypeEvent])
        if ([[c title] hasPrefix:P] && ![s removeCalendar:c commit:YES error:&e]) { fprintf(out, "FAIL remove calendar\n"); return 1; }
    int people = 0, events = 0;
    if (setup) {
        NSArray *names = @[@[@"dmgate-Ada", @"Lovelace", @"Analytical Engines"], @[@"dmgate-Grace", @"Hopper", @"Navy"], @[@"dmgate-Alan", @"Turing", @"Bletchley Park"]];
        for (NSArray *n in names) {
            ABPerson *p = [[ABPerson alloc] init];
            [p setValue:n[0] forProperty:kABFirstNameProperty]; [p setValue:n[1] forProperty:kABLastNameProperty];
            [p setValue:n[2] forProperty:kABOrganizationProperty];
            ABMutableMultiValue *m = [[ABMutableMultiValue alloc] init];
            [m addValue:[NSString stringWithFormat:@"%@@example.com", [n[1] lowercaseString]] withLabel:kABEmailWorkLabel];
            [p setValue:m forProperty:kABEmailProperty];
            ABMutableMultiValue *t = [[ABMutableMultiValue alloc] init];
            [t addValue:@"+1 555 0100" withLabel:kABPhoneWorkLabel];
            [p setValue:t forProperty:kABPhoneProperty];
            [ab addRecord:p]; people++;
        }
        EKSource *local = nil;
        for (EKSource *src in [s sources]) if ([src sourceType] == EKSourceTypeLocal) local = src;
        if (!local) { fprintf(out, "FAIL no local calendar source\n"); return 1; }
        EKCalendar *c = [EKCalendar calendarForEntityType:EKEntityTypeEvent eventStore:s];
        [c setTitle:@"dmgate-Calendar"]; [c setSource:local];
        if (![s saveCalendar:c commit:YES error:&e]) { fprintf(out, "FAIL save calendar\n"); return 1; }
        /* fixed dates (the week of Monday 10 March 2025), so the grids look
           the same every day the corpus runs; the corpus goes there */
        NSCalendar *g = [NSCalendar currentCalendar];
        NSDateComponents *dc = [[NSDateComponents alloc] init];
        [dc setYear:2025]; [dc setMonth:3]; [dc setDay:10];
        NSDate *day = [g dateFromComponents:dc];
        struct { int d, h, len; const char *t; BOOL all; } ev[] = {
            { 0, 10, 1, "dmgate-Standup", NO }, { 0, 14, 2, "dmgate-Design review", NO },
            { 1, 0, 24, "dmgate-Offsite", YES }, { 2, 9, 1, "dmgate-Dentist", NO }, { 4, 16, 1, "dmgate-Retro", NO } };
        for (unsigned i = 0; i < sizeof ev / sizeof ev[0]; i++) {
            EKEvent *x = [EKEvent eventWithEventStore:s];
            [x setTitle:@(ev[i].t)]; [x setCalendar:c]; [x setAllDay:ev[i].all];
            NSDateComponents *off = [[NSDateComponents alloc] init];
            [off setDay:ev[i].d]; [off setHour:ev[i].h];
            NSDate *st = [g dateByAddingComponents:off toDate:day options:0];
            [x setStartDate:st]; [x setEndDate:[st dateByAddingTimeInterval:ev[i].len * 3600.0 - (ev[i].all ? 1 : 0)]];
            if (![s saveEvent:x span:EKSpanThisEvent commit:YES error:&e]) { fprintf(out, "FAIL save event\n"); return 1; }
            events++;
        }
    }
    if (![ab save]) { fprintf(out, "FAIL save address book\n"); return 1; }
    fprintf(out, "ok %s: removed %d contact(s); made %d contact(s), %d event(s)\n", argv[1], gone, people, events);
    fclose(out);
} return 0; }
M
cc -fobjc-arc -framework Foundation -framework AddressBook -framework EventKit -o "$A/Contents/MacOS/dmgate-PIM" "$W/pim.m" 2>/dev/null || { echo "pim: build failed" >&2; exit 1; }
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>dmgate-PIM</string>
<key>CFBundleIdentifier</key><string>dev.mavergreen.dmgate-PIM</string>
<key>CFBundleName</key><string>dmgate-PIM</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign -f -s - -i dev.mavergreen.dmgate-PIM "$A" 2>/dev/null || { echo "pim: signing failed" >&2; exit 1; }
# the standing grant, matched to the identifier (any build satisfies it)
echo 'identifier "dev.mavergreen.dmgate-PIM"' | csreq -r- -b "$W/req.bin" || exit 1
HEX=$(xxd -p "$W/req.bin" | tr -d '\n')
DB="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
for svc in kTCCServiceAddressBook kTCCServiceCalendar; do
    sqlite3 "$DB" "insert or replace into access values('$svc','dev.mavergreen.dmgate-PIM',0,1,1,X'$HEX')" || exit 1
done
open -g "$A" --args "$mode" "$W/result"
n=0; while [ ! -s "$W/result" ] && [ $n -lt 30 ]; do sleep 0.5; n=$((n+1)); done
[ -s "$W/result" ] || { echo "pim: $mode got no answer (a privacy prompt on screen?)" >&2; exit 1; }
cat "$W/result" >&2
grep -q '^ok' "$W/result"
