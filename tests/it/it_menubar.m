#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <objc/runtime.h>
#include <spawn.h>
#include <sys/wait.h>
#include <mach-o/dyld.h>

/* Integration test: the menu bar on screen (dm.menubar.v2), with the whole
   payload, this test's own app in front. On 10.9 the translucent bar shows
   the desktop picture, not the windows under it: over the VM's default
   desktop (10.9's green "Wave") a translucent bar is tinted green, an opaque
   one neutral grey. A white window under the bar checks it stays dark
   whatever is there. Translucency off (a user setting) runs in a child,
   since HIToolbox reads that setting once. Last line: ITMENUBAR OK / ITMENUBAR FAIL.
   Usage: it_menubar [dylib] */

extern char **environ;
static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static void spin(double s) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
static CGFloat grey(NSColor *c) { return [[c colorUsingColorSpaceName:NSDeviceWhiteColorSpace] whiteComponent]; }

static CGFloat g_barh;
static void *g_payload;
static CGFloat g_chroma;   /* set by bar_mean: mean max-min of r, g, b */
static NSWindow *g_under;
/* the bar over a stretch clear of titles and status items: mean grey */
static CGFloat bar_mean(void) {
    NSRect f = [[NSScreen mainScreen] frame];
    CGImageRef img = CGWindowListCreateImage(CGRectMake(f.size.width * 0.55, 3, f.size.width * 0.15, g_barh - 6),
                                             kCGWindowListOptionOnScreenOnly, kCGNullWindowID, kCGWindowImageDefault);
    if (!img) return -1;
    NSBitmapImageRep *r = [[[NSBitmapImageRep alloc] initWithCGImage:img] autorelease];
    CGImageRelease(img);
    double sum = 0, chroma = 0; long n = 0;
    for (NSInteger y = 0; y < r.pixelsHigh; y++) for (NSInteger x = 0; x < r.pixelsWide; x += 2) {
        NSColor *c = [[r colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
        CGFloat hi = MAX(MAX([c redComponent], [c greenComponent]), [c blueComponent]);
        CGFloat lo = MIN(MIN([c redComponent], [c greenComponent]), [c blueComponent]);
        sum += grey(c); chroma += hi - lo; n++;
    }
    g_chroma = n ? chroma / n : -1;
    return n ? sum / n : -1;
}
/* the titles after the Apple logo: brightest and darkest grey */
static void titles(CGFloat *lo, CGFloat *hi) {
    CGImageRef img = CGWindowListCreateImage(CGRectMake(60, 2, 240, g_barh - 4),
                                             kCGWindowListOptionOnScreenOnly, kCGNullWindowID, kCGWindowImageDefault);
    *lo = 1; *hi = 0;
    if (!img) { *lo = -1; *hi = -1; return; }
    NSBitmapImageRep *r = [[[NSBitmapImageRep alloc] initWithCGImage:img] autorelease];
    CGImageRelease(img);
    for (NSInteger y = 0; y < r.pixelsHigh; y++) for (NSInteger x = 0; x < r.pixelsWide; x++) {
        CGFloat v = grey([r colorAtX:x y:y]);
        if (v < *lo) *lo = v;
        if (v > *hi) *hi = v;
    }
}
static CGFloat over(CGFloat white) {
    [g_under setBackgroundColor:[NSColor colorWithDeviceWhite:white alpha:1]];
    [g_under display];
    spin(0.8);
    return bar_mean();
}

/* A black fill into a bitmap context after the given widgets were drawn into
   it through the payload's menu-bar handler: the fill's grey. */
typedef int (*cuidraw_fn)(void *, CGRect, CGContextRef, CFDictionaryRef, CFDictionaryRef *);
typedef int (*handler_fn)(cuidraw_fn, const void *, void *, CGRect, CGContextRef, CFDictionaryRef, CFDictionaryRef *);
static int no_draw(void *r, CGRect f, CGContextRef c, CFDictionaryRef o, CFDictionaryRef *res) { (void)r; (void)f; (void)c; (void)o; (void)res; return 0; }
static CGFloat fill_after(void *h, NSArray *widgets) {
    handler_fn handler = (handler_fn)dlsym(h, "ds_menubar_cuidraw");
    if (!handler) return -1;
    unsigned char px[4 * 4 * 4] = { 0 };
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(px, 4, 4, 8, 16, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    for (NSString *w in widgets)
        handler(no_draw, (const void *)fill_after, NULL, CGRectMake(0, 0, 4, 4), c, (CFDictionaryRef)@{ @"widget": w }, NULL);
    CGColorRef black = CGColorCreateGenericGray(0, 1);
    CGContextSetFillColorWithColor(c, black);
    CGColorRelease(black);
    CGContextFillRect(c, CGRectMake(0, 0, 4, 4));
    CGContextRelease(c);
    return px[0] / 255.0;
}

/* No Quartz Extreme (a VM's 10.9): Window Server draws no translucent bar,
   and the payload asks for none in its own process at load, before HIToolbox
   reads the setting. So there the payload is loaded where MIP loads it,
   right after -[NSApplication init], and the bar expected dark and opaque. */
static int g_qe = 1;
static const char *g_early;
static id (*o_app_init)(id, SEL);
static id app_init_then_load(id self, SEL _cmd) {
    self = o_app_init(self, _cmd);
    if (g_early) dlopen(g_early, RTLD_NOW);
    return self;
}
static void write_fixes(int proven);
static void load_early(const char *lib, int proven) {
    if (g_qe) return;
    write_fixes(proven);
    g_early = lib;
    Method m = class_getInstanceMethod([NSApplication class], @selector(init));
    o_app_init = (id (*)(id, SEL))method_setImplementation(m, (IMP)app_init_then_load);
}

static void app_with_menu(void) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSMenu *main = [[NSMenu alloc] initWithTitle:@""];
    for (NSString *t in @[ @"it_menubar", @"File", @"Edit", @"View", @"Window" ]) {
        NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:t action:NULL keyEquivalent:@""];
        [i setSubmenu:[[NSMenu alloc] initWithTitle:t]];
        [main addItem:i];
    }
    [NSApp setMainMenu:main];
    [NSApp finishLaunching];
    NSRect f = [[NSScreen mainScreen] frame];
    g_barh = NSMaxY(f) - NSMaxY([[NSScreen mainScreen] visibleFrame]);
    if (g_barh < 10) g_barh = 22;
    NSRect u = NSMakeRect(f.size.width * 0.5, NSMaxY(f) - 60, f.size.width * 0.25, 60);
    g_under = [[NSWindow alloc] initWithContentRect:u styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [g_under setReleasedWhenClosed:NO];
    [g_under setFrame:u display:NO];   /* borderless: not kept below the bar */
    [g_under orderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    spin(1.0);
}

/* proven: no `proven` key, so this app gets the app fixes too (CUIDraw goes
   through CUIDraw_ours); unproven: a `proven` list without this app, so only
   the system fixes (dm.menubar.v2 rebinds CUIDraw itself). No `off` key: on. */
static void write_fixes(int proven) {
    NSString *p = @"/tmp/it_menubar.plist";
    NSDictionary *plist = proven ? @{} : @{ @"proven": @[ @"com.example.other" ] };
    [plist writeToFile:p atomically:YES];
    setenv("DM_FIXES_PLIST", [p fileSystemRepresentation], 1);
    setenv("DM_FIXES_APP", "com.example.itmenubar", 1);
}
static void *load(const char *lib, int proven, void (**act)(void), void (**deact)(void)) {
    write_fixes(proven);
    void *h = dlopen(lib, RTLD_NOW);
    g_payload = h;
    if (!h) { printf("dlopen %s: %s\n", lib, dlerror()); return NULL; }
    *act = dlsym(h, "dm_activate"); *deact = dlsym(h, "dm_deactivate");
    if (!*act || !*deact) { printf("missing payload symbols\n"); return NULL; }
    spin(0.3);   /* the payload applies the machine's mode on its first turn */
    return h;
}

/* a child (a fresh process: HIToolbox reads translucency once, and the proven
   list is read at load): dark, then prints "measure <over white> <over black>
   <chroma> <titles' brightest>" */
static int child(const char *lib, int proven) {
    load_early(lib, proven);
    app_with_menu();
    void (*act)(void), (*deact)(void);
    if (!load(lib, proven, &act, &deact)) return 1;
    act(); spin(0.8);
    CGFloat w = over(1), b = over(0), chroma = g_chroma, lo, hi;
    titles(&lo, &hi);
    printf("measure %.3f %.3f %.3f %.3f\n", w, b, chroma, hi);
    deact(); spin(0.5);
    return 0;
}
typedef struct { double w, b, chroma, hi; } measure;
static int run_child(const char *self, const char *lib, int proven, measure *m) {
    int fd[2]; pipe(fd);
    posix_spawn_file_actions_t fa; posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, fd[1], 1);
    posix_spawn_file_actions_addclose(&fa, fd[0]);
    char *argv[] = { (char *)self, "--child", (char *)lib, proven ? "proven" : "unproven", NULL };
    pid_t pid;
    if (posix_spawn(&pid, self, &fa, NULL, argv, environ)) return 0;
    close(fd[1]);
    char buf[4096] = ""; ssize_t n, got = 0;
    while ((n = read(fd[0], buf + got, sizeof buf - 1 - got)) > 0) got += n;
    buf[got] = 0; close(fd[0]);
    int st; waitpid(pid, &st, 0);
    char *line = strstr(buf, "measure ");
    return line && sscanf(line, "measure %lf %lf %lf %lf", &m->w, &m->b, &m->chroma, &m->hi) == 4;
}
static void translucency(int on) {
    const char *argv_off[] = { "/usr/bin/defaults", "write", "-g", "AppleEnableMenuBarTransparency", "-bool", "false", NULL };
    const char *argv_on[] = { "/usr/bin/defaults", "delete", "-g", "AppleEnableMenuBarTransparency", NULL };
    pid_t pid; int st;
    posix_spawn(&pid, "/usr/bin/defaults", NULL, NULL, (char **)(on ? argv_on : argv_off), environ);
    waitpid(pid, &st, 0);
}
static void restore_translucency(void) { translucency(1); }

int main(int argc, char **argv) { @autoreleasepool {
    g_qe = CGDisplayUsesOpenGLAcceleration(CGMainDisplayID());
    if (argc == 4 && !strcmp(argv[1], "--child")) return child(argv[2], !strcmp(argv[3], "proven"));
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    char self[PATH_MAX]; uint32_t sz = sizeof self;
    _NSGetExecutablePath(self, &sz);
    load_early(lib, 1);
    app_with_menu();
    void (*act)(void), (*deact)(void);
    if (!load(lib, 1, &act, &deact)) { puts("ITMENUBAR FAIL"); return 1; }
    CGFloat w, b, lo, hi;
    /* The stock light bar's mean over white. With QE it is translucent and
       light. Without QE (a VM's 10.9) it is an opaque grey gradient whose
       shade follows AppleEnableMenuBarTransparency, read once per process:
       0.965 -> 0.765 top to bottom with it NO (the payload sets that in its
       own process, so its light bar after a switch is this one, mean 0.86),
       0.898 -> 0.627 at the default (a process without the payload, mean
       0.773). The dark bar is 0.20. A killed run can leave the global key NO
       (its atexit never ran), which lightens every fresh app's stock bar:
       start from the default. */
    const CGFloat stock = g_qe ? 0.8 : 0.7;
    translucency(1);

    deact(); spin(0.8);
    w = over(1); titles(&lo, &hi);
    printf("  light: bar %.3f over white, titles %.3f..%.3f\n", w, lo, hi);
    expect("light: the stock bar", w > stock && lo < 0.3);

    act(); spin(0.8);
    w = over(1); b = over(0); titles(&lo, &hi);
    CGFloat chroma = g_chroma;
    printf("  dark:  bar %.3f over white, %.3f over black, chroma %.3f, titles %.3f..%.3f\n", w, b, chroma, lo, hi);
    expect("switch to dark: the bar is dark", w >= 0 && w < 0.35);
    if (g_qe) expect("switch to dark: the bar is translucent (the desktop's tint)", chroma > 0.03);
    else expect("switch to dark, no Quartz Extreme: the bar is opaque", chroma >= 0 && chroma < 0.02 && b < 0.3);
    expect("switch to dark: titles are light on the bar", hi > 0.8 && hi > w + 0.4);
    /* tinted by the desktop: meaningful with the bar dark (a stock bar is tinted too) */

    /* a context that drew the bar and then a menu's widget (a freed context's address, reused) */
    CGFloat bar_text = fill_after(g_payload, @[ @"kCUIWidgetMenuBar" ]);
    CGFloat menu_text = fill_after(g_payload, @[ @"kCUIWidgetMenuBar", @"kCUIWidgetMenu" ]);
    printf("  black fill after the bar %.3f, after the bar then a menu %.3f\n", bar_text, menu_text);
    expect("the bar's context: a black fill is lightened", bar_text > 0.8);
    expect("a reused context: a menu's black text stays black", menu_text >= 0 && menu_text < 0.2);

    deact(); spin(0.8);
    w = over(1); titles(&lo, &hi);
    printf("  light again: bar %.3f, titles %.3f..%.3f\n", w, lo, hi);
    expect("switch to light: the stock bar", w > stock && lo < 0.3);

    /* another app, with no payload, in front: its own stock bar, also when
       the mode switches while it is in front (we, behind it, resend ours) */
    act(); spin(0.5);
    system("open -a Stickies; sleep 3; osascript -e 'tell application \"Stickies\" to activate'");
    spin(1.5);
    w = over(1);
    printf("  Stickies in front: bar %.3f\n", w);
    expect("another app in front: the stock bar", w > stock);
    deact(); spin(0.8); act(); spin(0.8);
    w = over(1); titles(&lo, &hi);
    printf("  Stickies in front, switched to light and dark behind it: bar %.3f, titles %.3f..%.3f\n", w, lo, hi);
    expect("a switch behind another app: its stock bar and dark titles", w > stock && lo < 0.3);
    system("osascript -e 'tell application \"Stickies\" to quit'");
    [NSApp activateIgnoringOtherApps:YES];
    spin(1.0);
    deact(); spin(0.5);

    /* an unproven app (system fixes only): the same dark bar and light titles */
    measure m = { -1, -1, -1, -1 };
    int ok = run_child(self, lib, 0, &m);
    printf("  unproven: bar %.3f, chroma %.3f, titles up to %.3f\n", m.w, m.chroma, m.hi);
    if (g_qe) expect("an unproven app: the bar is dark and translucent", ok && m.w >= 0 && m.w < 0.35 && m.chroma > 0.03);
    else expect("an unproven app, no Quartz Extreme: the bar is dark and opaque", ok && m.w >= 0 && m.w < 0.35 && m.b < 0.3 && m.chroma < 0.02);
    expect("an unproven app: titles are light on the bar", ok && m.hi > 0.8 && m.hi > m.w + 0.4);

    atexit(restore_translucency);
    translucency(0);
    for (int proven = 1; proven >= 0; proven--) {
        m.w = m.b = m.chroma = m.hi = -1;
        ok = run_child(self, lib, proven, &m);
        printf("  translucency off, %s: bar %.3f over white, %.3f over black, chroma %.3f, titles up to %.3f\n",
               proven ? "proven" : "unproven", m.w, m.b, m.chroma, m.hi);
        expect(proven ? "translucency off: dark and opaque" : "translucency off, an unproven app: dark and opaque",
               ok && m.w >= 0 && m.w < 0.3 && m.b < 0.3 && m.chroma >= 0 && m.chroma < 0.02);
        expect(proven ? "translucency off: titles are light" : "translucency off, an unproven app: titles are light",
               ok && m.hi > 0.8 && m.hi > m.w + 0.4);
    }
    translucency(1);
    [g_under close];
}
    puts(g_fail ? "ITMENUBAR FAIL" : "ITMENUBAR OK");
    return g_fail;
}
