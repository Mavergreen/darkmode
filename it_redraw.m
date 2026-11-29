#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <objc/runtime.h>
#include "it_fixes.h"

/* Integration test: a mode switch redraws every view, layer-backed ones too.
   In a layer-backed tree (Calendar's windows) each view caches its own
   layer's contents, so invalidating the content view alone leaves the
   subviews showing what they drew in the other mode. Counts drawRect: calls
   of a view nested inside a layer-backed window, on screen, across
   dm_activate and dm_deactivate. Last line: REDRAW OK / REDRAW FAIL.
   Usage: it_redraw [path/to/darkmode.dylib] */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}

@interface Counter : NSView { @public int draws; } @end
@implementation Counter
- (void)drawRect:(NSRect)r { draws++; [[NSColor grayColor] set]; NSRectFill(r); }
@end

/* stands in for a sublayer's delegate that is gone: layers do not retain
   their delegates, so messaging one may crash */
@interface Gone : NSObject @end
@implementation Gone
- (BOOL)isKindOfClass:(Class)c { (void)c; printf("a sublayer's delegate was messaged\nREDRAW FAIL\n"); abort(); }
@end

/* like Calendar's CalUIMonthDayView: its layer is painted a fixed light
   colour, and its day number is an image remade from -backgroundColor in
   -updateDateFieldAnimated:. The switch must darken the layer before the
   image is remade on it. */
static CGFloat g_made_bg = -1;
static id day_bg(id s, SEL c) { (void)s; (void)c; return [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1]; }
static id day_text(id s, SEL c) { (void)s; (void)c; return [NSColor colorWithSRGBRed:0.15 green:0.15 blue:0.15 alpha:1]; }
static void day_make(id s, SEL c, BOOL animated) {
    (void)c; (void)animated;
    NSColor *bg = [[s performSelector:@selector(backgroundColor)] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    g_made_bg = bg ? (bg.redComponent + bg.greenComponent + bg.blueComponent) / 3 : -1;
}

/* a toolbar item's view: it lives in the window's frame view, beside the
   content view, not under it (Calendar's and Mail's search fields) */
static Counter *g_item;
@interface ItemToolbar : NSObject <NSToolbarDelegate> @end
@implementation ItemToolbar
- (NSToolbarItem *)toolbar:(NSToolbar *)t itemForItemIdentifier:(NSString *)i willBeInsertedIntoToolbar:(BOOL)f {
    NSToolbarItem *it = [[NSToolbarItem alloc] initWithItemIdentifier:i];
    g_item = [[Counter alloc] initWithFrame:NSMakeRect(0, 0, 60, 22)];
    [it setView:g_item]; [it setMinSize:NSMakeSize(60, 22)]; [it setMaxSize:NSMakeSize(60, 22)];
    return it;
}
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)t { return @[@"item"]; }
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)t { return @[@"item"]; }
@end

static void settle(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]]; }

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    Class lbv = objc_allocateClassPair([NSView class], "CalUILayerBackedView", 0);   /* Calendar's, as ds_layerbg looks for it */
    objc_registerClassPair(lbv);
    Class dv = objc_allocateClassPair(lbv, "CalUIMonthDayView", 0);
    class_addMethod(dv, @selector(backgroundColor), (IMP)day_bg, "@16@0:8");
    class_addMethod(dv, @selector(dateStringColor), (IMP)day_text, "@16@0:8");
    class_addMethod(dv, @selector(updateDateFieldAnimated:), (IMP)day_make, "v20@0:8c16");
    objc_registerClassPair(dv);
    it_fixes("it_redraw", @{   /* Calendar's record's rows */
        @"dm.layerbg.prefix.v1": @[ @{ @"prefix": @"CalUI", @"sentinel": @"CalUILayerBackedView", @"role": @"adaptive" } ],
        @"dm.appviews.imaged-text.v1": @[ @{ @"class": @"CalUIMonthDayView", @"bg": @"backgroundColor", @"text": @"dateStringColor",
                                             @"refresh": @"updateDateFieldAnimated:", @"role": @"adaptive" } ] });
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    void *h = dlopen(lib, RTLD_NOW);
    if (!h) { printf("dlopen %s: %s\nREDRAW FAIL\n", lib, dlerror()); return 1; }
    void (*act)(void) = dlsym(h, "dm_activate"), (*deact)(void) = dlsym(h, "dm_deactivate");
    if (!act || !deact) { printf("missing payload symbols\nREDRAW FAIL\n"); return 1; }
    deact();

    Counter *views[2];
    for (int layered = 0; layered < 2; layered++) {
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100 + 150 * layered, 100, 120, 120)
                                                  styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
        [w setReleasedWhenClosed:NO];
        [[w contentView] setWantsLayer:layered];
        NSView *mid = [[NSView alloc] initWithFrame:NSMakeRect(10, 10, 100, 100)];
        Counter *c = [[Counter alloc] initWithFrame:NSMakeRect(10, 10, 60, 60)];
        [mid addSubview:c];
        [[w contentView] addSubview:mid];
        [w orderFront:nil];
        views[layered] = c;
    }
    /* a window not on screen (Finder keeps borderless ones): drawing it has
       no context, and CoreGraphics logs "invalid context 0x0" */
    NSWindow *off = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 300, 60, 60)
                                                styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [off setReleasedWhenClosed:NO];
    [off orderFront:nil]; [off orderOut:nil];   /* realized, then off screen */
    Counter *offc = [[Counter alloc] initWithFrame:NSMakeRect(0, 0, 60, 60)];
    [[off contentView] addSubview:offc];
    NSWindow *tw = [[NSWindow alloc] initWithContentRect:NSMakeRect(400, 100, 200, 60)
                                               styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [tw setReleasedWhenClosed:NO];
    NSToolbar *tb = [[NSToolbar alloc] initWithIdentifier:@"it_redraw"];
    ItemToolbar *td = [[ItemToolbar alloc] init];
    [tb setDelegate:td];
    [tw setToolbar:tb];
    [[[tw contentView] superview] setWantsLayer:YES];
    [tw orderFront:nil];
    /* the app's own sublayers in the layer-backed window: an image it set
       (no delegate to redraw it), and one whose delegate is gone */
    NSView *host = [views[1] superview];
    CALayer *pic = [CALayer layer];
    pic.frame = CGRectMake(0, 0, 8, 8);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:8 pixelsHigh:8
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    id image = (id)[rep CGImage];
    pic.contents = image;
    [host.layer addSublayer:pic];
    CALayer *orphan = [CALayer layer];
    orphan.delegate = [[Gone alloc] init];
    [host.layer addSublayer:orphan];
    NSView *day = [[dv alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
    [host addSubview:day];
    [day setWantsLayer:YES];
    [[day layer] setBackgroundColor:CGColorGetConstantColor(kCGColorWhite)];
    settle();
    int before[2] = { views[0]->draws, views[1]->draws };
    int item_before = g_item ? g_item->draws : -1;
    int off_before = offc->draws;
    act();
    expect("a window not on screen is not drawn by the switch", offc->draws == off_before);
    CGFloat made_dark = g_made_bg;
    settle();
    int dark[2] = { views[0]->draws, views[1]->draws };
    int item_dark = g_item ? g_item->draws : -1;
    deact(); settle();
    printf("  draws: plain %d -> %d -> %d, layer-backed %d -> %d -> %d\n",
           before[0], dark[0], views[0]->draws, before[1], dark[1], views[1]->draws);
    expect("plain window: the nested view redraws for dark", dark[0] > before[0]);
    expect("layer-backed window: the nested view redraws for dark", dark[1] > before[1]);
    expect("layer-backed window: the nested view redraws for light", views[1]->draws > dark[1]);
    printf("  toolbar item draws: %d -> %d -> %d\n", item_before, item_dark, g_item ? g_item->draws : -1);
    expect("layer-backed window: a toolbar item's view redraws for dark", item_before >= 0 && item_dark > item_before);
    expect("a day's date image is remade on its darkened layer", made_dark >= 0 && made_dark < 0.2);
    expect("an image the app set on its own sublayer survives the switches", pic.contents == image);
} printf("%s\n", g_fail ? "REDRAW FAIL" : "REDRAW OK"); return g_fail; }
