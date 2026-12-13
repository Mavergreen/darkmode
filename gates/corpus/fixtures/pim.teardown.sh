#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# Contacts and Calendar test data, through dmgate-PIM.app (AddressBook and
# EventKit). 10.9's privacy check (TCC) attributes anything started under
# ssh to the ssh session's root process and refuses it, so the work happens
# in an app launched with `open`, ad-hoc signed as dev.mavergreen.dmgate-PIM.
# Its grant is a standing one (approved by the maintainer, 2026-11-28),
# matched to that identifier, and is refreshed each time; the data is not.
#   sh pim.teardown.sh            delete dmgate- contacts and the dmgate-Calendar
#   sh pim.teardown.sh setup      the same, then make them again
# Self-contained: it also runs before a run, with no corpus files on the VM.
# PIM_APP (Mojave, gates/native.sh): a dmgate-PIM.app kept there and built only
# once, since 10.14 protects TCC.db: the app asks for access itself, a person
# answers once, and the grant holds only for that build. PIM_WAIT: seconds to
# wait for its answer (default 15).
set -u
mode=${1:-teardown}
W=$(mktemp -d /tmp/dmgate-pim.XXXXXX) || exit 1
A=${PIM_APP:-$W/dmgate-PIM.app}
trap 'pkill -9 -f "$A/" 2>/dev/null; rm -rf "$W"' EXIT
# (10.14 refuses to ask without the usage descriptions: an older build lacks them)
build=1; [ -n "${PIM_APP:-}" ] && [ -x "$A/Contents/MacOS/dmgate-PIM" ] &&
    grep -q NSContactsUsageDescription "$A/Contents/Info.plist" 2>/dev/null && build=0
if [ $build -eq 1 ]; then
mkdir -p "$A/Contents/MacOS"
cat > "$W/pim.m" <<'M'
#import <Foundation/Foundation.h>
#import <AddressBook/AddressBook.h>
#import <EventKit/EventKit.h>
static NSString *P = @"dmgate-";
#import <objc/message.h>
/* where no grant was written (10.14), ask, and wait for the answer */
static void ask(void) {
    EKEventStore *k = [[EKEventStore alloc] init];
    if ([k respondsToSelector:@selector(requestAccessToEntityType:completion:)]   /* not on 10.9 */
        && [EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent] == EKAuthorizationStatusNotDetermined) {
        dispatch_semaphore_t s = dispatch_semaphore_create(0);
        [k requestAccessToEntityType:EKEntityTypeEvent completion:^(BOOL ok, NSError *e) { dispatch_semaphore_signal(s); }];
        dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
    }
    Class cs = NSClassFromString(@"CNContactStore");   /* 10.11+ (10.9 has a private one) */
    if (cs && [cs respondsToSelector:sel_registerName("authorizationStatusForEntityType:")] && ((NSInteger (*)(id, SEL, NSInteger))objc_msgSend)(cs, sel_registerName("authorizationStatusForEntityType:"), 0) == 0) {
        dispatch_semaphore_t s = dispatch_semaphore_create(0);
        id st = [[cs alloc] init];
        void (^done)(BOOL, NSError *) = ^(BOOL ok, NSError *e) { dispatch_semaphore_signal(s); };
        ((void (*)(id, SEL, NSInteger, id))objc_msgSend)(st, sel_registerName("requestAccessForEntityType:completionHandler:"), 0, done);
        dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
    }
}
int main(int argc, char **argv) { @autoreleasepool {
    if (argc < 3) return 2;
    FILE *out = fopen(argv[2], "w"); if (!out) return 2;
    BOOL setup = !strcmp(argv[1], "setup");
    ask();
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
<key>NSContactsUsageDescription</key><string>The dark mode gate makes and removes its own test contacts.</string>
<key>NSCalendarsUsageDescription</key><string>The dark mode gate makes and removes its own test events.</string>
</dict></plist>
P
codesign -f -s - -i dev.mavergreen.dmgate-PIM "$A" 2>/dev/null || { echo "pim: signing failed" >&2; exit 1; }
fi
# the standing grant, matched to the identifier (any build satisfies it);
# 10.14 refuses the write, and the app asks instead
if [ -z "${PIM_APP:-}" ]; then
    echo 'identifier "dev.mavergreen.dmgate-PIM"' | csreq -r- -b "$W/req.bin" || exit 1
    HEX=$(xxd -p "$W/req.bin" | tr -d '\n')
    DB="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
    for svc in kTCCServiceAddressBook kTCCServiceCalendar; do
        sqlite3 "$DB" "insert or replace into access values('$svc','dev.mavergreen.dmgate-PIM',0,1,1,X'$HEX')" || exit 1
    done
fi
open -g "$A" --args "$mode" "$W/result"
n=0; while [ ! -s "$W/result" ] && [ $n -lt $(( ${PIM_WAIT:-15} * 2 )) ]; do sleep 0.5; n=$((n+1)); done
[ -s "$W/result" ] || { echo "pim: $mode got no answer (a privacy prompt on screen?)" >&2; exit 1; }
cat "$W/result" >&2
grep -q '^ok' "$W/result"
