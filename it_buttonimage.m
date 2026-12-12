#import <Cocoa/Cocoa.h>
#include "it_grab.h"
#include <dlfcn.h>

/* Integration test: a button's template image as it appears on screen, with
   the whole payload. Its cell draws the template for its style, "raised"
   (textured) or "light": a dark grey glyph, embossed, which on the dark
   faces the payload draws is barely there. Mojave's are light (0.85), a
   disabled one dimmer (about 0.5). Captured from the window server.
   Last line: BUTTONIMAGE OK / BUTTONIMAGE FAIL. Usage: it_buttonimage [dylib] */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static void settle(NSWindow *w) {
    [[[w contentView] superview] setNeedsDisplay:YES];
    [w display];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
}
/* the brightest and darkest grey in a 10x10 pt square at a button's middle
   (the glyph and the face round it), and its reddest pixel's red minus blue */
typedef struct { CGFloat lo, hi, red; } span;
static span middle(NSBitmapImageRep *r, NSWindow *w, NSButton *b) {
    span s = { 1, 0, 0 };
    if (!r) { g_fail = 1; return s; }
    CGFloat k = r.pixelsWide / NSWidth([w frame]);
    NSRect f = [b frame];
    CGFloat top = NSHeight([w frame]) - NSMaxY([[w contentView] convertRect:f toView:nil]);   /* from the window's top */
    NSInteger cx = (NSInteger)((NSMidX(f)) * k), cy = (NSInteger)((top + NSHeight(f) / 2) * k), d = (NSInteger)(5 * k);
    for (NSInteger y = cy - d; y < cy + d; y++)
        for (NSInteger x = cx - d; x < cx + d; x++) {
            NSColor *c = [[r colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            CGFloat g = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
            s.lo = MIN(s.lo, g); s.hi = MAX(s.hi, g); s.red = MAX(s.red, c.redComponent - c.blueComponent);
        }
    return s;
}

@interface ActiveWindow : NSWindow @end
@implementation ActiveWindow
- (BOOL)isKeyWindow { return YES; }
- (BOOL)isMainWindow { return YES; }
- (BOOL)_hasActiveAppearance { return YES; }
@end

static NSButton *button(NSView *cv, NSBezelStyle bezel, NSImage *img, CGFloat x, BOOL enabled) {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(x, 30, 40, 30)];
    [b setBezelStyle:bezel]; [b setTitle:@""]; [b setImage:img]; [b setEnabled:enabled];
    [cv addSubview:b];
    return b;
}

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    void *h = dlopen(lib, RTLD_NOW);
    if (!h) { printf("dlopen %s: %s\nBUTTONIMAGE FAIL\n", lib, dlerror()); return 1; }
    void (*act)(void) = dlsym(h, "dm_activate"), (*deact)(void) = dlsym(h, "dm_deactivate");
    if (!act || !deact) { printf("missing payload symbols\nBUTTONIMAGE FAIL\n"); return 1; }
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    deact();

    NSWindow *w = [[ActiveWindow alloc] initWithContentRect:NSMakeRect(200, 200, 400, 90)
        styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    [w orderFront:nil];
    NSView *cv = [w contentView];
    NSImage *add = [NSImage imageNamed:NSImageNameAddTemplate];
    NSImage *red = [[NSImage alloc] initWithSize:NSMakeSize(10, 10)];
    [red lockFocus]; [[NSColor redColor] set]; NSRectFill(NSMakeRect(0, 0, 10, 10)); [red unlockFocus];
    NSButton *tex = button(cv, NSTexturedSquareBezelStyle, add, 10, YES),
             *off = button(cv, NSTexturedSquareBezelStyle, add, 60, NO),
             *rnd = button(cv, NSTexturedRoundedBezelStyle, add, 110, YES),
             *colr = button(cv, NSTexturedSquareBezelStyle, red, 160, YES);
    /* Finder's action menu: a textured pull-down whose title is the gear */
    NSPopUpButton *pull = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(210, 30, 50, 30) pullsDown:YES];
    [pull setBezelStyle:NSTexturedRoundedBezelStyle];
    [pull addItemWithTitle:@""]; [[pull itemAtIndex:0] setImage:[NSImage imageNamed:NSImageNameActionTemplate]];
    [pull addItemWithTitle:@"One"];
    [cv addSubview:pull];
    /* a plain push button and a borderless one ("light" cells), on the
       window the payload darkens */
    NSButton *push = button(cv, NSRoundedBezelStyle, add, 270, YES),
             *bare = button(cv, NSRegularSquareBezelStyle, add, 320, YES);
    [bare setBordered:NO];
    NSBackgroundStyle own = [[tex cell] interiorBackgroundStyle];

    act(); settle(w);
    NSBitmapImageRep *r = it_grab(w);
    span t = middle(r, w, tex), o = middle(r, w, off), n = middle(r, w, rnd), c = middle(r, w, colr),
         p = middle(r, w, (NSButton *)pull), u = middle(r, w, push), b = middle(r, w, bare);
    printf("  dark:  textured %.3f on %.3f, disabled %.3f on %.3f, rounded %.3f on %.3f, red %.3f, pull-down %.3f on %.3f\n",
           t.hi, t.lo, o.hi, o.lo, n.hi, n.lo, c.red, p.hi, p.lo);
    /* lo: nothing darker than the face (10.9's glyph is a dark grey, its
       emboss a white line that alone reads 0.78) */
    expect("dark: a textured button's template glyph is light", t.hi > 0.75 && t.lo > 0.3 && t.lo < 0.5);
    expect("dark: ... a disabled one's dimmer, still over its face", o.hi < t.hi - 0.1 && o.hi > o.lo + 0.15);
    expect("dark: a textured rounded button's is light", n.hi > 0.75 && n.lo > 0.3);
    expect("dark: an image that is not a template keeps its colour", c.red > 0.6);
    expect("dark: a textured pull-down's template glyph is light", p.hi > 0.75 && p.lo > 0.3);
    printf("  dark:  push %.3f on %.3f, borderless %.3f on %.3f\n", u.hi, u.lo, b.hi, b.lo);
    expect("dark: a push button's template glyph is light", u.hi > 0.75 && u.lo > 0.15);
    expect("dark: a borderless button's is light on the window", b.hi > 0.75);
    expect("dark: the cell keeps its own style outside its draw", [[tex cell] interiorBackgroundStyle] == own);

    deact(); settle(w);
    r = it_grab(w);
    t = middle(r, w, tex); c = middle(r, w, colr);
    printf("  light: textured %.3f on %.3f, red %.3f\n", t.lo, t.hi, c.red);
    expect("light again: a dark glyph on the light face", t.lo < 0.4 && t.hi > 0.75);
    expect("light again: the red image", c.red > 0.6);
    [w close];
}
    puts(g_fail ? "BUTTONIMAGE FAIL" : "BUTTONIMAGE OK");
    return g_fail;
}
