#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# /tmp/dmgate/dmgate-Crasher.app: shows a window, then abort()s, so 10.9
# shows its crash dialog (owned by UserNotificationCenter)
set -e
# its teardown dismisses the dialog by killing UserNotificationCenter, so
# refuse while it shows an alert of someone else's
unc=$(pgrep -x UserNotificationCenter | head -1 || true)
if [ -n "$unc" ] && [ -n "$("${WINLIST:-/tmp/dmgate/winlist}" "$unc" 2>/dev/null)" ]; then
    echo "crasher: another alert is showing (UserNotificationCenter); dismiss it first" >&2; exit 1
fi
A=/tmp/dmgate/dmgate-Crasher.app
rm -rf "$A"; mkdir -p "$A/Contents/MacOS"
cat > /tmp/dmgate/crasher.m <<'M'
#import <Cocoa/Cocoa.h>
@interface Boom : NSObject @end
@implementation Boom - (void)boom { abort(); } @end
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 300, 200)
            styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
        [w setTitle:@"dmgate-Crasher"]; [w makeKeyAndOrderFront:nil];
        [NSTimer scheduledTimerWithTimeInterval:1.5 target:[Boom new] selector:@selector(boom) userInfo:nil repeats:NO];
        [NSApp activateIgnoringOtherApps:YES]; [NSApp run];
    }
}
M
cc -fobjc-arc -framework Cocoa -o "$A/Contents/MacOS/dmgate-Crasher" /tmp/dmgate/crasher.m
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>dmgate-Crasher</string>
<key>CFBundleIdentifier</key><string>dev.mavergreen.dmgate-Crasher</string>
<key>CFBundleName</key><string>dmgate-Crasher</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
P
