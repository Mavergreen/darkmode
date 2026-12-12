#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include "ds_appviews.h"
#include "ds_paint.h"
#include "ds_params.h"
#include "ds_color.h"

/* Integration test for ds_appviews. Stands in for Contacts' ABColoredView
   (an NSView with its own -backgroundColor) with a class of that name built
   at runtime. Last line: APPVIEWS OK / APPVIEWS FAIL. */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-56s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static CGFloat lum(NSColor *c) {
    c = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    return c ? (c.redComponent + c.greenComponent + c.blueComponent) / 3 : -1;
}
static NSColor *g_white, *g_red;
static id bg_white(id s, SEL c) { (void)s; (void)c; return g_white; }
/* Finder's TListHeaderRowView: its colour stored when made, copied from
   its outline view's -backgroundColor (ours, if made while dark) */
static char k_stored;
static id bg_stored(id s, SEL c) { (void)c; return objc_getAssociatedObject(s, &k_stored); }
static id bg_red(id s, SEL c)   { (void)s; (void)c; return g_red; }
/* like Contacts: updateLayer paints the layer from its ivar, not the getter */
static void update_layer_from_ivar(id s, SEL c) { (void)c; [[s layer] setBackgroundColor:[g_white CGColor]]; }
/* like Contacts outside a layer: drawRect: fills from its ivar */
static void draw_from_ivar(id s, SEL c, NSRect r) { (void)s; (void)c; [g_white set]; NSRectFill(r); }
/* like Keychain Access's KeyPreview: drawRect: fills with +[NSColor whiteColor] */
static void draw_literal_white(id s, SEL c, NSRect r) { (void)c; [[NSColor whiteColor] set]; NSRectFill([s bounds]); (void)r; }
static CGFloat drawn_lum(NSView *v) {
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    return lum([rep colorAtX:rep.pixelsWide / 2 y:rep.pixelsHigh / 2]);
}
/* like Xcode's DVTBorderedView: paints its own getters' colour (left half)
   and gradient (right half), then a white mark of its own in the middle */
static NSColor *g_pg_stored;
static NSGradient *g_pg_grad;
static id pg_color(id s, SEL c) { (void)s; (void)c; return g_pg_stored; }
static id pg_grad(id s, SEL c) { (void)s; (void)c; return g_pg_grad; }
static id pg_text(id s, SEL c) { (void)s; (void)c; return [[NSAttributedString alloc] initWithString:@"abc"]; }
static void pg_draw(id s, SEL c, NSRect r) {
    (void)c; (void)r;
    [[s backgroundColor] set]; NSRectFill(NSMakeRect(0, 0, 20, 20));
    [(NSGradient *)[s performSelector:@selector(backgroundGradient)] drawInRect:NSMakeRect(20, 0, 20, 20) angle:90];
    [[NSColor whiteColor] set]; NSRectFill(NSMakeRect(16, 6, 8, 8));
}
static CGFloat drawn_lum_at(NSView *v, NSInteger x) {
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    return lum([rep colorAtX:x * rep.pixelsWide / 40 y:rep.pixelsHigh / 2]);
}
/* like Dictionary's DSIndexTableView: -drawBackgroundInClipRect: fills from
   +colorWithSRGBRed: (0.97); drawRect: then draws a row's white (a selected
   row's text) outside it, in the middle */
static CGFloat g_fill_white = -1;   /* +whiteColor, asked inside that method */
static void fill_bg_srgb(id s, SEL c, NSRect r) { (void)s; (void)c; [[NSColor colorWithSRGBRed:0.97 green:0.97 blue:0.97 alpha:1] setFill]; NSRectFill(r); g_fill_white = lum([NSColor whiteColor]); }
static void draw_fill_then_white(id s, SEL c, NSRect r) {
    (void)c; (void)r;
    ((void (*)(id, SEL, NSRect))objc_msgSend)(s, @selector(drawBackgroundInClipRect:), [s bounds]);
    [[NSColor whiteColor] set]; NSRectFill(NSMakeRect(8, 8, 4, 4));
}
static CGFloat drawn_lum_corner(NSView *v) {
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    return lum([rep colorAtX:1 y:1]);
}
/* brightest pixel of a view as drawn (text on a background) */
static CGFloat brightest(NSView *v) {
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    CGFloat m = 0;
    for (NSInteger y = 0; y < rep.pixelsHigh; y++) for (NSInteger x = 0; x < rep.pixelsWide; x++) {
        CGFloat l = lum([rep colorAtX:x y:y]); if (l > m) m = l; }
    return m;
}
/* a cell-based table's data: one row, "MMMM" (Activity Monitor's list) */
@interface OneRow : NSObject <NSTableViewDataSource> @end
@implementation OneRow
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { (void)t; return 1; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)r { (void)t; (void)c; (void)r; return @"MMMM"; }
@end
/* like Font Book's FBBackgroundView: -drawRect: fills -backgroundColor
   (white) only if -drawsBackground */
static void fb_draw(id s, SEL c, NSRect r) {
    (void)c;
    if (![s drawsBackground]) return;
    [[s backgroundColor] set]; NSRectFill(r);
}
static NSTextField *black_label(NSString *s) {
    NSTextField *t = [[NSTextField alloc] initWithFrame:NSMakeRect(2, 2, 116, 26)];
    t.stringValue = s; t.bezeled = NO; t.drawsBackground = NO; t.editable = NO;
    t.font = [NSFont boldSystemFontOfSize:18];
    t.textColor = [NSColor colorWithCalibratedWhite:0 alpha:1];
    return t;
}
/* like Calendar's CalUIMonthDayView: the day number is an image rendered
   from -dateStringColor on -backgroundColor (for font smoothing), made in
   -updateDateFieldAnimated:; recorded here as the colours it was made from */
static NSColor *g_date_dark, *g_made_text, *g_made_bg;
static int g_made_animated = -1;
static id date_dark(id s, SEL c) { (void)s; (void)c; return g_date_dark; }
static void make_date(id s, SEL c, BOOL animated) {
    (void)c; g_made_animated = animated;
    g_made_text = [s performSelector:@selector(dateStringColor)];
    g_made_bg = [s performSelector:@selector(backgroundColor)];
}
/* like Calendar's CalUIFontSmoothedTextLayer ("March 2025"): a layer that
   draws its -attrTitle, a literal dark attributed string, in drawInContext: */
static NSAttributedString *g_title;
static NSColor *g_drawn_title, *g_drawn_year;
static id attr_title(id s, SEL c) { (void)s; (void)c; return g_title; }
/* a run with no colour draws in the default, black */
static NSColor *run_colour(NSAttributedString *as, NSUInteger i) {
    NSColor *c = [as attribute:NSForegroundColorAttributeName atIndex:i effectiveRange:NULL];
    return c ? c : [NSColor blackColor];
}
static void draw_title(id s, SEL c, CGContextRef ctx) {
    (void)c; (void)ctx;
    NSAttributedString *as = [s performSelector:@selector(attrTitle)];
    g_drawn_title = run_colour(as, 0);
    g_drawn_year = run_colour(as, [as length] - 1);
}
/* like Calendar's CalUIDatePickerSegmentedCell ("Today"): its
   drawWithFrame:inView: draws the attributed string in its _today ivar,
   read directly */
static NSColor *g_drawn_today;
static id g_today_seen;
static void draw_today(id s, SEL c, NSRect r, NSView *v) {
    (void)c; (void)r; (void)v;
    g_today_seen = object_getIvar(s, class_getInstanceVariable(object_getClass(s), "_today"));
    g_drawn_today = run_colour(g_today_seen, 0);
}
/* like VoiceOver Utility's DecoratedTableCell: its drawInteriorWithFrame:inView:
   draws its text with the attributes in its _textAttributes ivar (a literal
   +blackColor foreground), read directly */
static NSColor *g_drawn_attr;
static id g_attr_seen;
static void draw_attr(id s, SEL c, NSRect r, NSView *v) {
    (void)c; (void)r; (void)v;
    g_attr_seen = object_getIvar(s, class_getInstanceVariable(object_getClass(s), "_textAttributes"));
    g_drawn_attr = [g_attr_seen objectForKey:NSForegroundColorAttributeName];
}
static Class attr_cell_class(const char *name) {
    Class k = objc_allocateClassPair([NSCell class], name, 0);
    class_addIvar(k, "_textAttributes", sizeof(id), 3, "@\"NSMutableDictionary\"");
    class_addMethod(k, @selector(drawInteriorWithFrame:inView:), (IMP)draw_attr, "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48");
    objc_registerClassPair(k);
    return k;
}
static int g_nav_marked;
static void nav_mark(id s, SEL c, BOOL f) {
    if (f) g_nav_marked++;
    struct objc_super sup = { s, [NSSegmentedControl class] };
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, c, f);
}
static CGFloat layer_lum(NSView *v) {
    CGColorRef c = v.layer.backgroundColor;
    if (!c || CGColorGetNumberOfComponents(c) < 3) return -1;
    const CGFloat *k = CGColorGetComponents(c);
    return (k[0] + k[1] + k[2]) / 3;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        g_white = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
        g_red = [NSColor colorWithSRGBRed:0.8 green:0.1 blue:0.1 alpha:1];
        Class k = objc_allocateClassPair([NSView class], "ABColoredView", 0);
        class_addMethod(k, @selector(backgroundColor), (IMP)bg_white, "@16@0:8");
        class_addMethod(k, @selector(wantsUpdateLayer), imp_implementationWithBlock(^BOOL(id x) { (void)x; return YES; }), "c16@0:8");
        class_addMethod(k, @selector(updateLayer), (IMP)update_layer_from_ivar, "v16@0:8");
        class_addMethod(k, @selector(drawRect:), (IMP)draw_from_ivar, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(k);
        Class r = objc_allocateClassPair([NSView class], "ABRedView", 0);
        class_addMethod(r, @selector(backgroundColor), (IMP)bg_red, "@16@0:8");
        objc_registerClassPair(r);
        id v = [[k alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        Class kp = objc_allocateClassPair([NSView class], "KeyPreview", 0);
        class_addMethod(kp, @selector(drawRect:), (IMP)draw_literal_white, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(kp);
        Class pp = objc_allocateClassPair([NSView class], "PasswordPreview", 0);   /* a sibling, for a password item */
        class_addMethod(pp, @selector(drawRect:), (IMP)draw_literal_white, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(pp);
        NSView *ppreview = [[pp alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
        NSWindow *ppwin = [[NSWindow alloc] initWithContentRect:ppreview.frame styleMask:NSBorderlessWindowMask
                                                        backing:NSBackingStoreBuffered defer:NO];
        [ppwin setContentView:ppreview];
        Class bx = objc_allocateClassPair([NSView class], "ITBoxView", 0);   /* Activity Monitor's CPU/memory box */
        class_addMethod(bx, @selector(drawRect:), (IMP)draw_literal_white, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(bx);
        NSView *box = [[bx alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
        g_pg_stored = [NSColor colorWithCalibratedWhite:0.93 alpha:1];
        g_pg_grad = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedWhite:0.9 alpha:1] endingColor:[NSColor colorWithCalibratedWhite:0.8 alpha:1]];
        Class pgc = objc_allocateClassPair([NSView class], "ITPaintedView", 0);
        class_addMethod(pgc, @selector(backgroundColor), (IMP)pg_color, "@16@0:8");
        class_addMethod(pgc, @selector(backgroundGradient), (IMP)pg_grad, "@16@0:8");
        class_addMethod(pgc, @selector(attributedTitle), (IMP)pg_text, "@16@0:8");
        class_addMethod(pgc, @selector(drawRect:), (IMP)pg_draw, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(pgc);
        NSView *pgv = [[pgc alloc] initWithFrame:NSMakeRect(0, 0, 40, 20)];
        NSWindow *pgwin = [[NSWindow alloc] initWithContentRect:pgv.frame styleMask:NSBorderlessWindowMask
                                                        backing:NSBackingStoreBuffered defer:NO];
        [pgwin setContentView:pgv];
        Class fv = objc_allocateClassPair([NSView class], "ITFillView", 0);
        class_addMethod(fv, @selector(drawBackgroundInClipRect:), (IMP)fill_bg_srgb, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        class_addMethod(fv, @selector(drawRect:), (IMP)draw_fill_then_white, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(fv);
        NSView *fillv = [[fv alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
        NSWindow *fvwin = [[NSWindow alloc] initWithContentRect:fillv.frame styleMask:NSBorderlessWindowMask
                                                        backing:NSBackingStoreBuffered defer:NO];
        [fvwin setContentView:fillv];
        NSWindow *bxwin = [[NSWindow alloc] initWithContentRect:box.frame styleMask:NSBorderlessWindowMask
                                                        backing:NSBackingStoreBuffered defer:NO];
        [bxwin setContentView:box];
        Class fbb = objc_allocateClassPair([NSView class], "FBBackgroundView", 0);
        class_addMethod(fbb, @selector(backgroundColor), (IMP)bg_white, "@16@0:8");
        class_addMethod(fbb, @selector(drawsBackground), imp_implementationWithBlock(^BOOL(id x) { (void)x; return YES; }), "c16@0:8");
        class_addMethod(fbb, @selector(drawRect:), (IMP)fb_draw, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(fbb);
        Class fbe = objc_allocateClassPair(fbb, "FBMultiPreviewErrorView", 0);   /* "No fonts selected" */
        objc_registerClassPair(fbe);
        Class fbq = objc_allocateClassPair(fbb, "XYZQuietBackgroundView", 0);   /* drawsBackground NO */
        class_addMethod(fbq, @selector(drawsBackground), imp_implementationWithBlock(^BOOL(id x) { (void)x; return NO; }), "c16@0:8");
        objc_registerClassPair(fbq);
        NSView *fberr = [[fbe alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)], *fbquiet = [[fbq alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
        NSWindow *fbwin = [[NSWindow alloc] initWithContentRect:fberr.frame styleMask:NSBorderlessWindowMask
                                                        backing:NSBackingStoreBuffered defer:NO];
        [fbwin setContentView:fberr];
        NSWindow *fqwin = [[NSWindow alloc] initWithContentRect:fbquiet.frame styleMask:NSBorderlessWindowMask
                                                        backing:NSBackingStoreBuffered defer:NO];
        [fqwin setContentView:fbquiet];
        CGFloat quiet_light = drawn_lum(fbquiet);
        NSView *preview = [[kp alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
        NSWindow *pwin = [[NSWindow alloc] initWithContentRect:preview.frame styleMask:NSBorderlessWindowMask
                                                       backing:NSBackingStoreBuffered defer:NO];
        [pwin setContentView:preview];

        NSView *drawn = [[k alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
        NSWindow *win = [[NSWindow alloc] initWithContentRect:drawn.frame styleMask:NSBorderlessWindowMask
                                                      backing:NSBackingStoreBuffered defer:NO];
        [win setContentView:drawn];

        /* Contacts' card: hard-black values on the coloured view */
        NSView *card = [[k alloc] initWithFrame:NSMakeRect(0, 0, 120, 30)];
        NSTextField *value = black_label(@"MMMM");
        [card addSubview:value];
        NSWindow *cardwin = [[NSWindow alloc] initWithContentRect:card.frame styleMask:NSBorderlessWindowMask
                                                          backing:NSBackingStoreBuffered defer:NO];
        [cardwin setContentView:card];
        /* Activity Monitor's ImageTextCell, a pane's label: a cell that answers
           black from its own -textColor, on a plain window (no listed view) */
        Class dtc = objc_allocateClassPair([NSTextFieldCell class], "ITDarkTextCell", 0);
        class_addMethod(dtc, @selector(textColor), imp_implementationWithBlock(^id(id x) { (void)x;
            return [NSColor colorWithCalibratedWhite:0 alpha:1]; }), "@16@0:8");
        objc_registerClassPair(dtc);
        NSView *dtplain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 120, 30)];
        NSTextField *dtlabel = black_label(@"MMMM");
        NSTextFieldCell *dtcell = [[dtc alloc] initTextCell:@"MMMM"];
        dtcell.font = dtlabel.font;
        [dtlabel setCell:dtcell];
        [dtplain addSubview:dtlabel];
        NSWindow *dtwin = [[NSWindow alloc] initWithContentRect:dtplain.frame styleMask:NSBorderlessWindowMask
                                                        backing:NSBackingStoreBuffered defer:NO];
        [dtwin setContentView:dtplain];
        CGFloat dt_light = brightest(dtplain);
        /* Contacts' person list: a row view that fills its own selection in a
           literal pale blue */
        Class srv = objc_allocateClassPair([NSTableRowView class], "ITSelRowView", 0);
        class_addMethod(srv, @selector(drawSelectionInRect:), imp_implementationWithBlock(^(id x, NSRect r) { (void)x;
            [[NSColor colorWithCalibratedRed:0.96 green:0.97 blue:1 alpha:1] set]; NSRectFill(r); }), "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16");
        objc_registerClassPair(srv);
        NSTableRowView *selrow = [[srv alloc] initWithFrame:NSMakeRect(0, 0, 120, 24)];
        [selrow setSelected:YES];
        NSTextField *selname = black_label(@"MMMM");   /* its name, a muted grey-blue chosen for the pale selection */
        [selname setAttributedStringValue:[[NSAttributedString alloc] initWithString:@"MMMM"
            attributes:@{ NSForegroundColorAttributeName: [NSColor colorWithCalibratedRed:0.40 green:0.45 blue:0.55 alpha:1],
                          NSFontAttributeName: [NSFont boldSystemFontOfSize:13] }]];
        [selname setFrame:NSMakeRect(2, 2, 52, 20)];   /* clear of the row's centre, where the selection is read */
        [selrow addSubview:selname];
        NSWindow *selwin = [[NSWindow alloc] initWithContentRect:selrow.frame styleMask:NSBorderlessWindowMask
                                                         backing:NSBackingStoreBuffered defer:NO];
        [selwin setContentView:selrow];
        CGFloat sel_light = drawn_lum(selrow);
        /* a label filling the stock controlColor (Contacts' "All Contacts") */
        NSTextField *cclabel = black_label(@"MMMM");
        [cclabel setDrawsBackground:YES];   /* a nib's own instance of controlColor, as Contacts' is */
        [cclabel setBackgroundColor:[NSKeyedUnarchiver unarchiveObjectWithData:[NSKeyedArchiver archivedDataWithRootObject:[NSColor controlColor]]]];
        /* Contacts' fading image view: it remakes its cached image on a message of its own */
        static int refreshed; refreshed = 0;
        Class rfv = objc_allocateClassPair([NSView class], "ITRefreshView", 0);
        class_addMethod(rfv, @selector(itRefresh), imp_implementationWithBlock(^(id x) { (void)x; refreshed++; }), "v16@0:8");
        objc_registerClassPair(rfv);
        NSWindow *rfwin = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 40, 20) styleMask:NSBorderlessWindowMask
                                                        backing:NSBackingStoreBuffered defer:NO];
        [[rfwin contentView] addSubview:[[rfv alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)]];
        /* the same label elsewhere (not on a listed view) */
        NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 120, 30)];
        [plain addSubview:black_label(@"MMMM")];
        NSWindow *plainwin = [[NSWindow alloc] initWithContentRect:plain.frame styleMask:NSBorderlessWindowMask
                                                           backing:NSBackingStoreBuffered defer:NO];
        [plainwin setContentView:plain];

        /* Finder's list: a view-based table row (dark while active), its name
           field's literal black text */
        NSTableRowView *row = [[NSTableRowView alloc] initWithFrame:NSMakeRect(0, 0, 120, 30)];
        row.backgroundColor = [NSColor colorWithCalibratedWhite:0.12 alpha:1];
        NSView *cellview = [[NSView alloc] initWithFrame:row.bounds];
        [cellview addSubview:black_label(@"MMMM")];
        [row addSubview:cellview];
        NSWindow *rowwin = [[NSWindow alloc] initWithContentRect:row.frame styleMask:NSBorderlessWindowMask
                                                         backing:NSBackingStoreBuffered defer:NO];
        [rowwin setContentView:row];

        /* Activity Monitor's process list: a cell-based table, no row views;
           its columns' cells carry literal black (archived) */
        NSTableView *ctable = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 120, 30)];
        NSTableColumn *ccol = [[NSTableColumn alloc] initWithIdentifier:@"c"];
        [ccol setWidth:116];
        NSTextFieldCell *ccell = [[NSTextFieldCell alloc] initTextCell:@""];
        ccell.textColor = [NSColor colorWithCalibratedWhite:0 alpha:1];
        ccell.font = [NSFont boldSystemFontOfSize:18];
        [ccol setDataCell:ccell];
        [ctable addTableColumn:ccol];
        [ctable setHeaderView:nil];
        [ctable setRowHeight:26];
        [ctable setBackgroundColor:[NSColor colorWithCalibratedWhite:0.12 alpha:1]];
        static OneRow *onerow; onerow = [[OneRow alloc] init];
        [ctable setDataSource:onerow];
        NSWindow *ctwin = [[NSWindow alloc] initWithContentRect:ctable.frame styleMask:NSBorderlessWindowMask
                                                        backing:NSBackingStoreBuffered defer:NO];
        [ctwin setContentView:ctable];
        [ctable reloadData];

        /* Finder's list header bar: a table row view whose -updateLayer paints
           its layer from its own white */
        Class hr = objc_allocateClassPair([NSTableRowView class], "TListHeaderRowView", 0);
        class_addMethod(hr, @selector(backgroundColor), (IMP)bg_white, "@16@0:8");
        class_addMethod(hr, @selector(wantsUpdateLayer), imp_implementationWithBlock(^BOOL(id x) { (void)x; return YES; }), "c16@0:8");
        class_addMethod(hr, @selector(updateLayer), (IMP)update_layer_from_ivar, "v16@0:8");
        objc_registerClassPair(hr);
        NSView *header = [[hr alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        [header setWantsLayer:YES];

        /* the rows come from a record's parameters, as the bundle gives them: a
           class absent here first (an app update renamed it), then today's
           three, then one only the records name */
        Class itf = objc_allocateClassPair([NSView class], "ITFixedView", 0);
        class_addMethod(itf, @selector(backgroundColor), (IMP)bg_white, "@16@0:8");
        objc_registerClassPair(itf);
        NSView *itfv = [[itf alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        Class its = objc_allocateClassPair([NSView class], "ITStoredView", 0);
        class_addMethod(its, @selector(backgroundColor), (IMP)bg_stored, "@16@0:8");
        objc_registerClassPair(its);
        id stored = [[its alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        NSDictionary *(^frow)(NSString *, NSString *) = ^NSDictionary *(NSString *cls, NSString *role) {
            return @{ @"class": cls, @"getter": @"backgroundColor", @"role": role }; };
        NSString *plist = [NSTemporaryDirectory() stringByAppendingPathComponent:@"it_appviews-fixes.plist"];
        [@{ @"it_appviews": @{ @"dm.appviews.fixed-getter.v1": @[
            frow(@"NoSuchView", @"adaptive"), frow(@"ABColoredView", @"adaptive"), frow(@"TListHeaderRowView", @"adaptive"),
            frow(@"FBBackgroundView", @"adaptive"), frow(@"ITFixedView", @"window-background"),
            frow(@"ITStoredView", @"adaptive") ],
            /* each table's rows: one whose class is absent first, then the stand-ins,
               named only here (IT*) so only the records can hook them */
            @"dm.appviews.imaged-text.v1": @[
                @{ @"class": @"NoSuchView", @"bg": @"backgroundColor", @"text": @"dateStringColor", @"refresh": @"updateDateFieldAnimated:", @"role": @"adaptive" },
                @{ @"class": @"ITMonthDayView", @"bg": @"backgroundColor", @"text": @"dateStringColor", @"refresh": @"updateDateFieldAnimated:", @"role": @"adaptive" } ],
            @"dm.appviews.switch-refresh.v1": @[ @{ @"class": @"NoSuchView", @"selector": @"x" },
                @{ @"class": @"ITRefreshView", @"selector": @"itRefresh" } ],
            @"dm.appviews.selection.v1": @[ @{ @"class": @"NoSuchRow" }, @{ @"class": @"ITSelRowView" } ],
            @"dm.appviews.dark-text.v1": @[ @{ @"class": @"NoSuchCell", @"getter": @"textColor" },
                @{ @"class": @"ITDarkTextCell", @"getter": @"textColor" } ],
            @"dm.appviews.literal-draw.v1": @[ @{ @"class": @"NoSuchView", @"role": @"adaptive" },
                @{ @"class": @"KeyPreview", @"role": @"adaptive" }, @{ @"class": @"PasswordPreview", @"role": @"adaptive" },
                @{ @"class": @"ITBoxView", @"role": @"adaptive" } ],
            @"dm.appviews.painted-getter.v1": @[ @{ @"class": @"NoSuchView", @"getter": @"backgroundColor", @"role": @"adaptive" },
                @{ @"class": @"ITPaintedView", @"getter": @"backgroundColor noSuchGetter  backgroundGradient attributedTitle", @"role": @"adaptive" } ],
            @"dm.appviews.literal-fill.v2": @[ @{ @"class": @"NoSuchView", @"selector": @"drawBackgroundInClipRect:", @"role": @"adaptive" },
                @{ @"class": @"ITFillView", @"selector": @"noSuchSelector:", @"role": @"adaptive" },
                @{ @"class": @"ITFillView", @"selector": @"drawBackgroundInClipRect:", @"role": @"adaptive" } ],
            @"dm.appviews.text-layer.v1": @[ @{ @"class": @"NoSuchLayer", @"getter": @"attrTitle" },
                @{ @"class": @"ITTextLayer", @"getter": @"attrTitle" } ],
            @"dm.appviews.datepicker.v1": @[ @{ @"cell": @"NoSuchCell", @"control": @"NoSuchControl", @"ivar": @"_today" },
                @{ @"cell": @"ITDateCell", @"control": @"ITDateControl", @"ivar": @"_today" } ],
            @"dm.appviews.attr-ivar.v1": @[ @{ @"class": @"NoSuchCell", @"ivar": @"_textAttributes" },
                @{ @"class": @"ITAttrCell", @"ivar": @"_textAttributes" } ] } }
            writeToFile:plist atomically:YES];
        setenv("DM_FIXES_PLIST", [plist fileSystemRepresentation], 1);
        setenv("DM_FIXES_APP", "it_appviews", 1);
        ds_params_load();
        ds_appviews_install();
        ds_appviews_install();   /* idempotent */
        expect("inactive: drawn native", drawn_lum(drawn) > 0.95);
        expect("inactive: literal white drawn white", drawn_lum(preview) > 0.95);
        expect("inactive: a listed method's sRGB fill drawn light", drawn_lum_corner(fillv) > 0.95);
        expect("inactive: native colour", lum([v backgroundColor]) > 0.95);
        id ruler_bg = [NSRulerView performSelector:@selector(backgroundColor)];
        [NSRulerView performSelector:@selector(_labelCell)];   /* made light, as a ruler on screen makes it */
        ds_set_active(1);
        expect("active: a listed view's white background is dark", lum([v backgroundColor]) < 0.2);
        {   /* ds_col_window (0.16, device RGB, as the palette is), not the adaptive grey */
            NSColor *c = [[(id)itfv backgroundColor] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
            expect("active: a class only the records name is hooked, in its role",
                   c && fabs([c redComponent] - 0.16) < 0.01); }
        id other = [[r alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        expect("active: drawn dark", drawn_lum(drawn) >= 0 && drawn_lum(drawn) < 0.2);
        expect("active: a listed view's literal white draws dark", drawn_lum(preview) >= 0 && drawn_lum(preview) < 0.2);
        expect("active: a sibling preview's literal white draws dark", drawn_lum(ppreview) >= 0 && drawn_lum(ppreview) < 0.2);
        expect("active: Activity Monitor's box's literal white draws dark", drawn_lum(box) >= 0 && drawn_lum(box) < 0.2);
        expect("active: a listed method's sRGB fill draws dark", drawn_lum_corner(fillv) >= 0 && drawn_lum_corner(fillv) < 0.25);
        expect("active: white drawn outside that method stays white", drawn_lum(fillv) > 0.95);
        expect("active: +whiteColor inside that method stays white (its text)", g_fill_white > 0.95);
        expect("active: a painted getter's colour draws dark", drawn_lum_at(pgv, 4) >= 0 && drawn_lum_at(pgv, 4) < 0.25);
        expect("active: a painted getter's gradient draws dark", drawn_lum_at(pgv, 36) >= 0 && drawn_lum_at(pgv, 36) < 0.35);
        expect("active: the rest of its drawing is its own", drawn_lum_at(pgv, 20) > 0.95);
        expect("active: a painted getter's uncoloured text comes back light",
               lum([[(id)pgv attributedTitle] attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL]) > 0.7);
        id pg_own = g_pg_stored;
        g_pg_stored = [(id)pgv backgroundColor];   /* the app stores what it read */
        expect("active: a stored dark one is not darkened twice", lum([(id)pgv backgroundColor]) < 0.25);
        expect("active: an sRGB colour made outside it stays light",
               lum([NSColor colorWithSRGBRed:0.97 green:0.97 blue:0.97 alpha:1]) > 0.95);
        /* the text ruler (TextEdit's): its colours are NSRulerView's own
           class getters */
        { CGFloat l = lum([NSRulerView performSelector:@selector(backgroundColor)]);
          expect("active: the ruler's background is dark", l >= 0 && l < 0.25); }
        /* the windows redraw before any apply: the ruler's label cell, as the
           ruler fetches it to draw, already has this switch's colour */
        expect("active, before any apply: the ruler's label cell draws light",
               lum([[NSRulerView performSelector:@selector(_labelCell)] textColor]) > 0.8);
        /* native: the numbers near white (up to 0.9 over a 10%-white ground) */
        expect("active: the ruler's numbers are near white",
               lum([NSRulerView performSelector:@selector(labelColor)]) > 0.8);
        expect("active: the ruler's hash marks are light",
               lum([NSRulerView performSelector:@selector(rulerLineColor)]) > 0.5);
        expect("active: Font Book's empty preview draws dark", drawn_lum(fberr) >= 0 && drawn_lum(fberr) < 0.2);
        expect("active: a background view that draws none still draws none", fabs(drawn_lum(fbquiet) - quiet_light) < 0.01);
        expect("active: whiteColor outside drawing stays white", lum([NSColor whiteColor]) > 0.95);
        expect("active: black text on a listed view draws light", brightest(card) > 0.7);
        expect("active: the text field's stored colour is unchanged",
               [value.textColor isEqual:[NSColor colorWithCalibratedWhite:0 alpha:1]]);
        expect("active: black text in a table row draws light", brightest(row) > 0.7);
        expect("active: black text in a cell-based table draws light", brightest(ctable) > 0.7);
        [header updateLayer];
        expect("active: Finder's list header bar is painted dark", layer_lum(header) >= 0 && layer_lum(header) < 0.2);
        expect("active: a label's stock controlColor background is clear",
               [[[cclabel cell] backgroundColor] alphaComponent] == 0);
        expect("inactive: a listed row's own selection draws as it does (pale)", sel_light > 0.9);
        CGFloat sel_active = drawn_lum(selrow);
        printf("  selection: inactive %.3f, active %.3f\n", sel_light, sel_active);
        expect("active: a listed row's selection is the palette's, dark", sel_active >= 0 && sel_active < 0.35);
        expect("active: ... and a dark background to its cells", [selrow interiorBackgroundStyle] == NSBackgroundStyleDark);
        printf("  selected row's text: brightest %.3f\n", brightest(selrow));
        expect("active: ... its text draws light on it", brightest(selrow) > 0.8);
        expect("inactive: a listed cell's own black draws dark", dt_light < 0.5);
        expect("active: a listed cell's own black draws light", brightest(dtplain) > 0.7);
        expect("active: ... its stored colour unchanged", lum([dtcell textColor]) < 0.1);
        expect("active: black text elsewhere is left alone (window bg only)",
               lum(value.textColor) < 0.1 && brightest(plain) < 0.99);
        [v setWantsLayer:YES];
        [v updateLayer];
        expect("active: its layer is painted dark", layer_lum(v) >= 0 && layer_lum(v) < 0.2);
        expect("an unlisted class is untouched", [[other backgroundColor] isEqual:g_red]);
        { /* the ruler's tab stops (TextEdit's): dark-grey triangle images */
          NSImage *tri = [[NSImage alloc] initWithSize:NSMakeSize(9, 9)];
          [tri lockFocus]; [[NSColor colorWithCalibratedWhite:0.3 alpha:1] set];
          NSBezierPath *bp = [NSBezierPath bezierPath];
          [bp moveToPoint:NSMakePoint(0, 9)]; [bp lineToPoint:NSMakePoint(9, 9)]; [bp lineToPoint:NSMakePoint(4.5, 0)]; [bp fill];
          [tri unlockFocus];
          NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)];
          [sv setDocumentView:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)]];
          [sv setHasHorizontalRuler:YES]; [sv setRulersVisible:YES];
          NSRulerView *rv = [sv horizontalRulerView];
          [rv setClientView:[sv documentView]];
          [rv setReservedThicknessForMarkers:12];
          NSRulerMarker *mk = [[NSRulerMarker alloc] initWithRulerView:rv markerLocation:30 image:tri imageOrigin:NSMakePoint(4.5, 0)];
          [rv addMarker:mk];
          NSRect at = [mk imageRectInRuler];
          NSBitmapImageRep *rep = [rv bitmapImageRepForCachingDisplayInRect:rv.bounds];
          [rv cacheDisplayInRect:rv.bounds toBitmapImageRep:rep];
          CGFloat hi = 0, sc = rep.pixelsWide / rv.bounds.size.width;
          for (NSInteger y = (NSInteger)(NSMinY(at) * sc); y < (NSInteger)(NSMaxY(at) * sc); y++)
              for (NSInteger x = (NSInteger)(NSMinX(at) * sc); x < (NSInteger)(NSMaxX(at) * sc); x++) {
                  NSColor *c = [[rep colorAtX:x y:([rv isFlipped] ? y : rep.pixelsHigh - 1 - y)] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
                  CGFloat l = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
                  if (l > hi) hi = l;
              }
          printf("  tab stop: brightest %.3f in %s\n", hi, NSStringFromRect(at).UTF8String);
          expect("active: the ruler's tab stops draw light", hi > 0.7);
          expect("active: ... the marker keeps its own image", [mk image] == tri); }
        refreshed = 0;
        ds_appviews_apply();
        expect("a switch sends a listed view its own refresh, once", refreshed == 1);
        expect("active: the ruler's label cell (made once) draws light",
               lum([[NSRulerView performSelector:@selector(_labelCell)] textColor]) > 0.8);
        /* made while dark: the list background it copies is ours (ds_listbg's) */
        objc_setAssociatedObject(stored, &k_stored, ds_color(ds_col_field()), OBJC_ASSOCIATION_RETAIN);
        expect("active: a stored colour of ours stays dark", lum([stored backgroundColor]) < 0.2);
        ds_set_active(0);
        expect("inactive: a colour of ours stored while dark reads native (light)", lum([stored backgroundColor]) > 0.9);
        { NSTextField *gl = black_label(@"MMMM");   /* Contacts' group label: the selection's colour, stored while dark */
          [gl setDrawsBackground:YES]; [gl setBackgroundColor:ds_color(ds_col_control())];
          expect("inactive: a label's colour of ours stored while dark draws none",
                 [[[gl cell] backgroundColor] alphaComponent] == 0); }
        /* Calendar's own title: "March" in a colour, "2025" in none (on 10.9 neither has one) */
        NSMutableAttributedString *mt = [[NSMutableAttributedString alloc] initWithString:@"March" attributes:@{
            NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.15 green:0.15 blue:0.15 alpha:1] }];
        [mt appendAttributedString:[[NSAttributedString alloc] initWithString:@"2025"]];
        g_title = mt;
        Class tl = objc_allocateClassPair([CALayer class], "ITTextLayer", 0);
        class_addMethod(tl, @selector(attrTitle), (IMP)attr_title, "@16@0:8");
        class_addMethod(tl, @selector(drawInContext:), (IMP)draw_title, "v24@0:8^{CGContext=}16");
        objc_registerClassPair(tl);
        NSWindow *tw = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                   styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:YES];
        [tw setReleasedWhenClosed:NO];
        /* as in Calendar: the content view is not layer-backed, a view inside it is */
        NSView *host = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        [host setWantsLayer:YES];
        [[tw contentView] addSubview:host];
        CALayer *title = [tl layer];
        title.frame = CGRectMake(0, 0, 50, 20);
        [[host layer] addSublayer:title];
        ds_appviews_install();
        [title display];
        expect("inactive: the title draws in its own dark", lum(g_drawn_title) < 0.3 && lum(g_drawn_year) < 0.3);
        ds_set_active(1);
        expect("active: outside drawing, its title is the app's own", [title performSelector:@selector(attrTitle)] == g_title);
        [title display];
        expect("active: the title draws light", lum(g_drawn_title) > 0.7);
        expect("active: ... its run with no colour too", lum(g_drawn_year) > 0.7);
        ds_set_active(0);
        ds_appviews_apply();
        expect("a switch redisplays it", [title needsDisplay]);
        [title display];
        expect("inactive again: dark", lum(g_drawn_title) < 0.3);
        Class tc = objc_allocateClassPair([NSSegmentedCell class], "ITDateCell", 0);
        class_addIvar(tc, "_today", sizeof(id), 3, "@\"NSAttributedString\"");
        class_addMethod(tc, @selector(drawWithFrame:inView:), (IMP)draw_today, "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48");
        objc_registerClassPair(tc);
        Class tv = objc_allocateClassPair([NSSegmentedControl class], "ITDateControl", 0);
        class_addMethod(tv, @selector(setNeedsDisplay:), (IMP)nav_mark, "v20@0:8c16");
        objc_registerClassPair(tv);
        NSSegmentedControl *nav = [[tv alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
        id navcell = [[tc alloc] init];
        [nav setCell:navcell];
        NSAttributedString *today = [[NSAttributedString alloc] initWithString:@"Today" attributes:@{
            NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.3 alpha:1] }];
        object_setIvar(navcell, class_getInstanceVariable(tc, "_today"), today);
        [[tw contentView] addSubview:nav];
        ds_appviews_install();
        [navcell drawWithFrame:[nav bounds] inView:nav];
        expect("inactive: \"Today\" draws in its own dark", lum(g_drawn_today) < 0.4);
        ds_set_active(1);
        [navcell drawWithFrame:[nav bounds] inView:nav];
        expect("active: \"Today\" draws light", lum(g_drawn_today) > 0.6);
        expect("active: ... and its ivar is the app's own again after", object_getIvar(navcell, class_getInstanceVariable(tc, "_today")) == today);
        ds_set_active(0);
        g_nav_marked = 0;
        ds_appviews_apply();
        expect("a switch redisplays the control", g_nav_marked > 0);
        [navcell drawWithFrame:[nav bounds] inView:nav];
        expect("inactive again: \"Today\" dark", g_today_seen == today);
        {   /* a cell drawing from its own attributes dictionary (dm.appviews.attr-ivar.v1) */
            Class ac = attr_cell_class("ITAttrCell"), uc = attr_cell_class("ITUnlistedAttrCell");
            ds_appviews_install();
            NSView *host = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
            id cell = [[ac alloc] init], other = [[uc alloc] init];
            NSMutableDictionary *attrs = [NSMutableDictionary dictionaryWithObject:[NSColor blackColor] forKey:NSForegroundColorAttributeName];
            NSMutableDictionary *light = [NSMutableDictionary dictionaryWithObject:[NSColor colorWithCalibratedWhite:0.9 alpha:1] forKey:NSForegroundColorAttributeName];
            object_setIvar(cell, class_getInstanceVariable(ac, "_textAttributes"), attrs);
            object_setIvar(other, class_getInstanceVariable(uc, "_textAttributes"), attrs);
            [cell drawInteriorWithFrame:[host bounds] inView:host];
            expect("attr-ivar, inactive: its black draws black", lum(g_drawn_attr) < 0.05 && g_attr_seen == attrs);
            ds_set_active(1);
            [cell drawInteriorWithFrame:[host bounds] inView:host];
            expect("attr-ivar, active: its black draws light", lum(g_drawn_attr) > 0.8);
            expect("attr-ivar, active: its ivar is the app's own again after", object_getIvar(cell, class_getInstanceVariable(ac, "_textAttributes")) == attrs);
            expect("attr-ivar, active: the app's dictionary is unchanged", lum([attrs objectForKey:NSForegroundColorAttributeName]) < 0.05);
            [other drawInteriorWithFrame:[host bounds] inView:host];
            expect("attr-ivar, active: an unlisted cell's black stays", lum(g_drawn_attr) < 0.05);
            object_setIvar(cell, class_getInstanceVariable(ac, "_textAttributes"), light);
            [cell drawInteriorWithFrame:[host bounds] inView:host];
            expect("attr-ivar, active: a light foreground is drawn as it is", g_attr_seen == light);
            ds_set_active(0);
        }
        g_date_dark = [NSColor colorWithSRGBRed:0.15 green:0.15 blue:0.15 alpha:1];
        Class dv = objc_allocateClassPair([NSView class], "ITMonthDayView", 0);
        class_addMethod(dv, @selector(backgroundColor), (IMP)bg_white, "@16@0:8");
        class_addMethod(dv, @selector(dateStringColor), (IMP)date_dark, "@16@0:8");
        class_addMethod(dv, @selector(updateDateFieldAnimated:), (IMP)make_date, "v20@0:8c16");
        objc_registerClassPair(dv);
        NSWindow *cal = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                    styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:YES];
        [cal setReleasedWhenClosed:NO];
        NSView *day = [[dv alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
        [[cal contentView] addSubview:day];
        ds_appviews_install();
        expect("inactive: a day's date colours native",
               [day performSelector:@selector(dateStringColor)] == g_date_dark && [day performSelector:@selector(backgroundColor)] == g_white);
        ds_set_active(1);
        ds_appviews_apply();
        expect("active: a day's date image remade, not animated", g_made_animated == 0);
        expect("active: ... on a dark background", lum(g_made_bg) >= 0 && lum(g_made_bg) < 0.2);
        expect("active: ... in light text", lum(g_made_text) > 0.7);
        [day setWantsLayer:YES];
        CGColorRef cell = CGColorCreateGenericRGB(0.11, 0.12, 0.13, 1);
        [[day layer] setBackgroundColor:cell];
        ds_appviews_apply();
        NSColor *mb = [g_made_bg colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
        NSColor *want = [[NSColor colorWithCGColor:cell] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
        expect("active: ... on exactly its layer's background",
               mb && fabs(mb.redComponent - want.redComponent) < 0.004 && fabs(mb.blueComponent - want.blueComponent) < 0.004);
        CGColorRelease(cell);
        ds_set_active(0);
        g_made_animated = -1;
        ds_appviews_apply();
        expect("inactive again: remade in its own colours",
               g_made_animated == 0 && g_made_text == g_date_dark && g_made_bg == g_white);
        ds_set_active(1);
        ds_set_active(0);
        expect("inactive again: native colour, same object", [v backgroundColor] == g_white);
        [v updateLayer];
        expect("inactive again: layer native", layer_lum(v) > 0.95);
        [header updateLayer];
        expect("inactive again: the header bar's layer native", layer_lum(header) > 0.95);
        expect("inactive again: drawn native", drawn_lum(drawn) > 0.95);
        expect("inactive again: literal white drawn white", drawn_lum(preview) > 0.95);
        expect("inactive again: a listed method's sRGB fill drawn light", drawn_lum_corner(fillv) > 0.95);
        expect("inactive again: a dark one it stored reads native", [(id)pgv backgroundColor] == pg_own);
        g_pg_stored = pg_own;
        expect("inactive again: its text is its own",
               [[(id)pgv attributedTitle] attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] == nil);
        expect("inactive again: painted getters draw light", drawn_lum_at(pgv, 4) > 0.85 && drawn_lum_at(pgv, 36) > 0.75);
        expect("inactive again: the box's white drawn white", drawn_lum(box) > 0.95);
        expect("inactive again: Font Book's preview white", drawn_lum(fberr) > 0.95);
        expect("inactive again: the ruler's background is its own",
               [NSRulerView performSelector:@selector(backgroundColor)] == ruler_bg);
        expect("inactive again: the ruler's label cell draws its own (no apply needed)",
               [[[NSRulerView performSelector:@selector(_labelCell)] textColor] isEqual:[NSRulerView performSelector:@selector(labelColor)]]);
        expect("inactive again: the ruler's numbers are dark",
               lum([NSRulerView performSelector:@selector(labelColor)]) < 0.4);
        { NSBitmapImageRep *rep = [card bitmapImageRepForCachingDisplayInRect:card.bounds];
          [card cacheDisplayInRect:card.bounds toBitmapImageRep:rep];
          CGFloat mn = 1;
          for (NSInteger y = 0; y < rep.pixelsHigh; y++) for (NSInteger x = 0; x < rep.pixelsWide; x++) {
              CGFloat l = lum([rep colorAtX:x y:y]); if (l < mn) mn = l; }
          expect("inactive again: text black on white", mn < 0.2); }
    }
    puts(g_fail ? "APPVIEWS FAIL" : "APPVIEWS OK");
    return g_fail;
}
