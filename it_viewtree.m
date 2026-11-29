#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <objc/runtime.h>
#include "ds_coverage.h"

/* Integration test: the view-tree probe, asked for by notification. With
   coverage on, the payload listens for "<DS_VIEWTREE_NOTE>.<its pid>" and
   then loads the probe (DM_VIEWTREE_DYLIB, here gates/vm/viewtree.dylib) and
   calls its viewtree_dump(): the app's view tree in its temp dir. No
   debugger. A sublayer's delegate (not retained) is never messaged.
   Last line: VIEWTREE OK / VIEWTREE FAIL. */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
@interface Gone : NSObject @end
@implementation Gone
- (BOOL)isKindOfClass:(Class)c { (void)c; printf("a sublayer's delegate was messaged\nVIEWTREE FAIL\n"); abort(); }
@end

/* a view whose -backgroundColor is not an object (Calendar has one) */
static void *odd_bg(id s, SEL c) { (void)s; (void)c; return (void *)2; }

static void post(int pid) {
    char name[128];
    snprintf(name, sizeof name, "%s.%d", DS_VIEWTREE_NOTE, pid);
    CFStringRef n = CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDistributedCenter(), n, NULL, NULL, true);
    CFRelease(n);
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.5]];
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    setenv("DM_VIEWTREE_DYLIB", "gates/vm/viewtree.dylib", 1);
    NSString *tree = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"viewtree-%d.txt", getpid()]];
    [[NSFileManager defaultManager] removeItemAtPath:tree error:NULL];

    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 200, 100)
                                              styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    [w setTitle:@"probe me"];
    [[w contentView] setWantsLayer:YES];
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 10, 150, 22)];
    f.stringValue = @"hello";
    [[w contentView] addSubview:f];
    Class odd = objc_allocateClassPair([NSView class], "OddColourView", 0);
    class_addMethod(odd, @selector(backgroundColor), (IMP)odd_bg, "^{CGColor=}16@0:8");
    objc_registerClassPair(odd);
    [[w contentView] addSubview:[[odd alloc] initWithFrame:NSMakeRect(170, 10, 20, 20)]];
    NSView *pic = [[NSView alloc] initWithFrame:NSMakeRect(10, 40, 20, 20)];
    [pic setWantsLayer:YES];
    NSImage *white = [[NSImage alloc] initWithSize:NSMakeSize(4, 4)];
    [white lockFocus]; [[NSColor whiteColor] set]; NSRectFill(NSMakeRect(0, 0, 4, 4)); [white unlockFocus];
    [[w contentView] addSubview:pic];
    [[pic layer] setContents:white];
    CALayer *orphan = [CALayer layer];
    orphan.delegate = [[Gone alloc] init];
    [[[w contentView] layer] addSublayer:orphan];
    [w orderFront:nil];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];

    post(getpid());
    expect("coverage off: no tree", ![[NSFileManager defaultManager] fileExistsAtPath:tree]);

    char log[1024];
    snprintf(log, sizeof log, "%s/it_viewtree-%d.log", getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp", getpid());
    ds_coverage_open(log);
    post(getpid() + 1);
    expect("another app's note: no tree", ![[NSFileManager defaultManager] fileExistsAtPath:tree]);
    post(getpid());
    NSString *t = [NSString stringWithContentsOfFile:tree encoding:NSUTF8StringEncoding error:NULL];
    expect("its own note: a tree", t != nil);
    expect("the tree names the window", t && [t rangeOfString:@"WINDOW"].location != NSNotFound
                                         && [t rangeOfString:@"probe me"].location != NSNotFound);
    expect("a view whose backgroundColor is no object is listed, not messaged",
           t && [t rangeOfString:@"OddColourView ["].location != NSNotFound);
    expect("a layer showing an NSImage: its grey", t && [t rangeOfString:@"contents=NSImage:"].location != NSNotFound);
    expect("the tree has the text field, with its colours",
           t && [t rangeOfString:@"NSTextField ["].location != NSNotFound && [t rangeOfString:@" fg="].location != NSNotFound);
    [[NSFileManager defaultManager] removeItemAtPath:tree error:NULL];
    post(getpid());
    expect("asked again: a fresh tree", [[NSFileManager defaultManager] fileExistsAtPath:tree]);
    [[NSFileManager defaultManager] removeItemAtPath:tree error:NULL];
    unlink(log);
} printf("%s\n", g_fail ? "VIEWTREE FAIL" : "VIEWTREE OK"); return g_fail; }
