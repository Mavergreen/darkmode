#import <Cocoa/Cocoa.h>
#include "ds_listbg.h"
#include "ds_paint.h"

/* ds_listbg's browser: an NSBrowser's own background (its empty columns and
   the space past the last; AppKit's default a literal +whiteColor) is the
   dark list colour while active and white again inactive, drawn as well as
   answered; a dark colour an app chose stays. Chess's Open panel, column view. */
@interface ITBrowserDelegate : NSObject <NSBrowserDelegate> @end
@implementation ITBrowserDelegate
- (NSInteger)browser:(NSBrowser *)b numberOfRowsInColumn:(NSInteger)c { (void)b; return c == 0 ? 3 : 0; }
- (void)browser:(NSBrowser *)b willDisplayCell:(id)cell atRow:(NSInteger)r column:(NSInteger)c {
    (void)b; (void)r; (void)c; [cell setStringValue:@"item"]; [cell setLeaf:YES]; }
@end

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%s: %s\n", ok ? "ok" : "FAIL", label);
    if (!ok) g_fail = 1;
}
static CGFloat lum(NSColor *c) {
    NSColor *r = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    return r ? ([r redComponent] + [r greenComponent] + [r blueComponent]) / 3 : -1;
}
/* the drawn lightness at x (mid height): past the first column, the browser's own */
static CGFloat drawn_at(NSView *v, CGFloat x) {
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:[v bounds]];
    [v cacheDisplayInRect:[v bounds] toBitmapImageRep:r];
    return lum([r colorAtX:(NSInteger)x y:(NSInteger)(NSHeight([v bounds]) / 2)]);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        ds_listbg_install();
        ITBrowserDelegate *d = [ITBrowserDelegate new];
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 300)
            styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
        [w setReleasedWhenClosed:NO];
        NSBrowser *b = [[NSBrowser alloc] initWithFrame:NSMakeRect(0, 0, 600, 300)];
        [b setDelegate:d];
        /* as the Open panel's: columns the user sizes, so space past the last */
        [b setColumnResizingType:NSBrowserUserColumnResizing]; [b setDefaultColumnWidth:150];
        [w setContentView:b];
        ds_set_active(1);
        [b loadColumnZero];
        [w orderFront:nil];
        expect("active: a browser's default background is dark", lum([b backgroundColor]) < 0.2);
        CGFloat on = drawn_at(b, 450);
        printf("  drawn past the first column, active: %.3f\n", on);
        expect("active: its empty columns draw dark", on < 0.2);
        ds_set_active(0);
        [b setNeedsDisplay:YES];
        expect("inactive: its background is white again", lum([b backgroundColor]) > 0.95);
        CGFloat off = drawn_at(b, 450);
        printf("  drawn past the first column, inactive: %.3f\n", off);
        expect("inactive (made while dark): its empty columns draw white", off > 0.95);
        CGFloat col = drawn_at(b, 40);
        printf("  drawn in the first column (made while dark), inactive: %.3f\n", col);
        expect("inactive: a column made while dark draws white (a colour of ours it copied reads native)", col > 0.95);
        NSColor *own = [NSColor colorWithCalibratedRed:0.3 green:0.1 blue:0.1 alpha:1];
        [b setBackgroundColor:own];
        ds_set_active(1);
        expect("active: a dark colour the app set stays its own", [[b backgroundColor] isEqual:own]);
        ds_set_active(0);
        [w orderOut:nil];
    }
    printf("%s\n", g_fail ? "LISTBG FAIL" : "LISTBG OK");
    return g_fail;
}
