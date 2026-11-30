#import <Foundation/Foundation.h>
#import <ApplicationServices/ApplicationServices.h>
/* gates/vm/ax — the switching run's awkward moments, through the
   accessibility API. Partway through a run the ssh session loses its
   accessibility trust (osascript through System Events and any process the
   session starts are refused alike), so this is built as dmgate-AX.app
   (gates/vm/axapp.sh), launched with `open` (its own responsible process)
   and holds a standing grant of its own. It writes what it prints, then
   "exit <n>", to the file its first argument names:
     ax <out> trusted                    exit 0 when this process may use AX
     ax <out> text <pid>                 the first non-empty text area's value, any window
     ax <out> minimise <pid> <0|1>       every window minimised, or shown again
     ax <out> press <pid> <prefix>       the first element whose description starts
                                   with prefix pressed (Calendar's event: its popover)
   Exit 1 when the element or the call fails. */
static id attr(AXUIElementRef e, CFStringRef a) {
    CFTypeRef v = NULL;
    return AXUIElementCopyAttributeValue(e, a, &v) == kAXErrorSuccess ? CFBridgingRelease(v) : nil;
}
static NSArray *windows(pid_t pid) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    NSArray *w = attr(app, kAXWindowsAttribute);
    CFRelease(app);
    return w ?: @[];
}
/* depth-first, the first element for which f says yes */
static AXUIElementRef find(AXUIElementRef e, BOOL (^f)(AXUIElementRef), int depth) {
    if (f(e)) return e;
    if (depth > 40) return NULL;
    for (id c in attr(e, kAXChildrenAttribute) ?: @[]) {
        AXUIElementRef r = find((__bridge AXUIElementRef)c, f, depth + 1);
        if (r) return r;
    }
    return NULL;
}

static int run(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "trusted")) return AXIsProcessTrusted() ? 0 : 1;
    if (argc < 3) goto usage;
    pid_t pid = atoi(argv[2]);
    if (!strcmp(argv[1], "text") && argc == 3) {
        for (id w in windows(pid)) {
            __block NSString *text = nil;
            find((__bridge AXUIElementRef)w, ^BOOL(AXUIElementRef e) {
                if (![attr(e, kAXRoleAttribute) isEqual:(__bridge id)kAXTextAreaRole]) return NO;
                NSString *v = attr(e, kAXValueAttribute);
                if (![v length]) return NO;
                text = v; return YES;
            }, 0);
            if (text) { printf("%s\n", [text UTF8String]); return 0; }
        }
        return 1;
    }
    if (!strcmp(argv[1], "minimise") && argc == 4) {
        NSArray *ws = windows(pid);
        if (![ws count]) return 1;
        int bad = 0;
        for (id w in ws)
            bad |= AXUIElementSetAttributeValue((__bridge AXUIElementRef)w, kAXMinimizedAttribute,
                                                atoi(argv[3]) ? kCFBooleanTrue : kCFBooleanFalse) != kAXErrorSuccess;
        return bad;
    }
    if (!strcmp(argv[1], "press") && argc == 4) {
        NSString *prefix = @(argv[3]);
        for (id w in windows(pid)) {
            AXUIElementRef e = find((__bridge AXUIElementRef)w, ^BOOL(AXUIElementRef x) {
                NSString *d = attr(x, kAXDescriptionAttribute);
                return [d isKindOfClass:[NSString class]] && [d hasPrefix:prefix];
            }, 0);
            if (e) return AXUIElementPerformAction(e, kAXPressAction) == kAXErrorSuccess ? 0 : 1;
        }
        return 1;
    }
usage:
    printf("usage: ax <out> trusted | text <pid> | minimise <pid> <0|1> | press <pid> <prefix>\n");
    return 2;
}
int main(int argc, char **argv) { @autoreleasepool {
    if (argc < 2 || !freopen(argv[1], "w", stdout)) return 2;
    int r = run(argc - 1, argv + 1);
    printf("exit %d\n", r);
    return r;
} }
