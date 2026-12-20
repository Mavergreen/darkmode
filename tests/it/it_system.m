#import <Cocoa/Cocoa.h>
#include "it_grab.h"
#include <dlfcn.h>
#include <spawn.h>
#include <sys/wait.h>
#include <mach-o/dyld.h>

/* Integration test: an app the bundle's parameters do not list as proven
   gets the system fixes only (proof/CONTRACT.md, "fixes.plist"): its colours
   and controls stay stock in dark. A proven one is dark as today. Each case
   runs in a child, since the payload reads its parameters once, at load.
   Last line: SYSTEM OK / SYSTEM FAIL. Usage: it_system [dylib] */

extern char **environ;
static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static CGFloat grey(NSColor *c) { return [[c colorUsingColorSpaceName:NSDeviceWhiteColorSpace] whiteComponent]; }
/* system colours resolve when drawn to the screen: fill with textColor */
@interface ITTextSwatch : NSView @end
@implementation ITTextSwatch
- (void)drawRect:(NSRect)r { [[NSColor textColor] set]; NSRectFill(r); }
@end

/* the child: load the payload as app <app>, go dark, report two greys */
static int child(const char *lib, const char *app) {
    NSString *p = @"/tmp/it_system.plist";
    [@{ @"proven": @[ @"com.example.other" ] } writeToFile:p atomically:YES];
    setenv("DM_FIXES_PLIST", [p fileSystemRepresentation], 1);
    setenv("DM_FIXES_APP", app, 1);
    [NSApplication sharedApplication];
    void *h = dlopen(lib, RTLD_NOW);
    if (!h) { printf("dlopen %s: %s\n", lib, dlerror()); return 1; }
    void (*act)(void) = dlsym(h, "dm_activate"), (*deact)(void) = dlsym(h, "dm_deactivate");
    if (!act || !deact) { printf("missing payload symbols\n"); return 1; }
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 200, 80)
        styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    [[w contentView] addSubview:[[ITTextSwatch alloc] initWithFrame:NSMakeRect(100, 20, 40, 40)]];
    [w orderFront:nil];
    act();
    [[w contentView] setNeedsDisplay:YES]; [w display];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
    NSBitmapImageRep *r = it_grab(w);
    CGFloat k = r ? r.pixelsWide / NSWidth([w frame]) : 1;
    CGFloat text = r ? grey([r colorAtX:(NSInteger)(120 * k) y:(NSInteger)(r.pixelsHigh - 40 * k)]) : -1;
    CGFloat win = r ? grey([r colorAtX:(NSInteger)(30 * k) y:(NSInteger)(r.pixelsHigh - 40 * k)]) : -1;
    printf("text %.3f window %.3f\n", text, win);
    deact();
    [w close];
    unlink([p fileSystemRepresentation]);
    return 0;
}

static int run(const char *self, const char *lib, const char *app, CGFloat *text, CGFloat *face) {
    int fd[2]; pipe(fd);
    posix_spawn_file_actions_t fa; posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, fd[1], 1);
    posix_spawn_file_actions_addclose(&fa, fd[0]);
    char *argv[] = { (char *)self, "--child", (char *)lib, (char *)app, NULL };
    pid_t pid;
    if (posix_spawn(&pid, self, &fa, NULL, argv, environ)) return 0;
    close(fd[1]);
    char buf[4096] = ""; ssize_t n, got = 0;
    while ((n = read(fd[0], buf + got, sizeof buf - 1 - got)) > 0) got += n;
    buf[got] = 0; close(fd[0]);
    int st; waitpid(pid, &st, 0);
    char *line = strstr(buf, "text ");
    return line && sscanf(line, "text %lf window %lf", text, face) == 2;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc == 4 && !strcmp(argv[1], "--child")) return child(argv[2], argv[3]);
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    char self[PATH_MAX]; uint32_t sz = sizeof self;
    _NSGetExecutablePath(self, &sz);
    CGFloat text = -1, face = -1;
    int ok = run(self, lib, "com.example.unproven", &text, &face);
    printf("  unproven: text %.3f window %.3f\n", text, face);
    expect("unproven: text colour stays stock", ok && text >= 0 && text < 0.2);
    expect("unproven: the window stays stock", ok && face > 0.8);
    ok = run(self, lib, "com.example.other", &text, &face);
    printf("  proven:   text %.3f window %.3f\n", text, face);
    expect("proven: dark as today (text colour)", ok && text > 0.8);
    expect("proven: dark as today (window)", ok && face >= 0 && face < 0.3);
}
    puts(g_fail ? "SYSTEM FAIL" : "SYSTEM OK");
    return g_fail;
}
