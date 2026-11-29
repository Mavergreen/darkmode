#import <Cocoa/Cocoa.h>
#include "ds_textview.h"
#include "ds_paint.h"
#include "ds_color.h"
#include "ds_syscolor.h"

/* Headless integration test for ds_textview (standalone; may use ObjC — it is
   not the injected payload). Renders a real NSTextView offscreen and checks the
   draw-time remap: dark page + light text when active, hue kept, nothing stored
   changes, printing/PDF and non-text-view string drawing untouched, exact light
   restore. Last line: TEXTVIEW OK / TEXTVIEW FAIL. */

/* draws one text-field cell, as NSRulerView draws its numbers: no text view */
@interface DSCellView : NSView @property (strong) NSTextFieldCell *cell; @end
@implementation DSCellView
- (void)drawRect:(NSRect)r { [[NSColor colorWithDeviceWhite:0.24 alpha:1] set]; NSRectFill(r); [self.cell drawWithFrame:self.bounds inView:self]; }
@end
@interface DSWhiteView : NSView @end
@implementation DSWhiteView
- (void)drawRect:(NSRect)r { [[NSColor whiteColor] set]; NSRectFill(r); }
@end

static NSTextView *make_tv(NSRect frame, NSString *text, NSColor *fg) {
    NSTextView *v = [[NSTextView alloc] initWithFrame:frame];
    NSMutableDictionary *a = [@{NSFontAttributeName: [NSFont systemFontOfSize:24]} mutableCopy];
    if (fg) a[NSForegroundColorAttributeName] = fg;
    [v.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:text attributes:a]];
    return v;
}
static NSWindow *host(NSRect frame, NSView *content) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                                backing:NSBackingStoreBuffered defer:NO];
    [w setContentView:content];
    return w;
}
static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-52s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}

static NSColor *px(NSBitmapImageRep *r, NSInteger x, NSInteger y) {
    return [[r colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
}
static CGFloat lum(NSColor *c) { return (c.redComponent + c.greenComponent + c.blueComponent) / 3; }

static NSBitmapImageRep *render(NSView *v) {
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
    return r;
}

/* Rects are given in view points (flipped, top-left origin); the cached bitmap
   may be at 2x backing scale, so scale to pixels per rep. */
static CGFloat g_points_wide = 1;
static NSRect to_px(NSBitmapImageRep *r, NSRect rc) {
    CGFloat k = r.pixelsWide / g_points_wide;
    return NSMakeRect(NSMinX(rc) * k, NSMinY(rc) * k, NSWidth(rc) * k, NSHeight(rc) * k);
}
static NSColor *pxp(NSBitmapImageRep *r, CGFloat x, CGFloat y) {   /* sample at a point */
    CGFloat k = r.pixelsWide / g_points_wide;
    return px(r, (NSInteger)(x * k), (NSInteger)(y * k));
}

/* min / max luminance over a rect (points) */
static void scan(NSBitmapImageRep *r, NSRect rc, CGFloat *mn, CGFloat *mx) {
    *mn = 1; *mx = 0; rc = to_px(r, rc);
    for (NSInteger y = (NSInteger)NSMinY(rc); y < (NSInteger)NSMaxY(rc); y++)
        for (NSInteger x = (NSInteger)NSMinX(rc); x < (NSInteger)NSMaxX(rc); x++) {
            CGFloat l = lum(px(r, x, y));
            if (l < *mn) *mn = l;
            if (l > *mx) *mx = l;
        }
}
static int has_reddish(NSBitmapImageRep *r, NSRect rc) {
    rc = to_px(r, rc);
    for (NSInteger y = (NSInteger)NSMinY(rc); y < (NSInteger)NSMaxY(rc); y++)
        for (NSInteger x = (NSInteger)NSMinX(rc); x < (NSInteger)NSMaxX(rc); x++) {
            NSColor *c = px(r, x, y);
            if (c.redComponent > c.greenComponent + 0.2 && c.redComponent > c.blueComponent + 0.2) return 1;
        }
    return 0;
}
/* count pixels in rc: bright yellow, and dark-but-yellowish */
static void yellows(NSBitmapImageRep *r, NSRect rc, int *bright, int *darkish) {
    *bright = *darkish = 0; rc = to_px(r, rc);
    for (NSInteger y = (NSInteger)NSMinY(rc); y < (NSInteger)NSMaxY(rc); y++)
        for (NSInteger x = (NSInteger)NSMinX(rc); x < (NSInteger)NSMaxX(rc); x++) {
            NSColor *c = px(r, x, y);
            if (c.redComponent > 0.8 && c.greenComponent > 0.8 && c.blueComponent < 0.3) (*bright)++;
            else if (lum(c) < 0.5 && c.redComponent > c.blueComponent + 0.1 &&
                     c.greenComponent > c.blueComponent + 0.1) (*darkish)++;
        }
}

static int same(NSBitmapImageRep *a, NSBitmapImageRep *b) {
    if (a.pixelsWide != b.pixelsWide || a.pixelsHigh != b.pixelsHigh) return 0;
    for (NSInteger y = 0; y < a.pixelsHigh; y++)
        for (NSInteger x = 0; x < a.pixelsWide; x++) {
            NSColor *p = px(a, x, y), *q = px(b, x, y);
            if (fabs(p.redComponent - q.redComponent) > 1.5 / 255 ||
                fabs(p.greenComponent - q.greenComponent) > 1.5 / 255 ||
                fabs(p.blueComponent - q.blueComponent) > 1.5 / 255) return 0;
        }
    return 1;
}

/* max brightness over clearly-blue pixels in rc (points) */
static CGFloat max_blue(NSBitmapImageRep *r, NSRect rc) {
    CGFloat m = 0; rc = to_px(r, rc);
    for (NSInteger y = (NSInteger)NSMinY(rc); y < (NSInteger)NSMaxY(rc); y++)
        for (NSInteger x = (NSInteger)NSMinX(rc); x < (NSInteger)NSMaxX(rc); x++) {
            NSColor *c = px(r, x, y);
            if (c.blueComponent > c.redComponent + 0.15 && lum(c) > m) m = lum(c);   /* brightness, not the saturating blue channel */
        }
    return m;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];

        NSRect frame = NSMakeRect(0, 0, 800, 60);
        g_points_wide = frame.size.width;
        NSWindow *win = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                                      backing:NSBackingStoreBuffered defer:NO];
        NSTextView *tv = [[NSTextView alloc] initWithFrame:frame];
        [win setContentView:tv];
        tv.backgroundColor = [NSColor whiteColor];
        tv.drawsBackground = YES;
        NSFont *font = [NSFont systemFontOfSize:24];
        NSMutableAttributedString *s = [[NSMutableAttributedString alloc]
            initWithString:@"Hello red hilite system ours calib grey temp" attributes:@{NSFontAttributeName: font}];
        NSRange redRange = NSMakeRange(6, 3), hiRange = NSMakeRange(10, 6),
                sysRange = NSMakeRange(17, 6), oursRange = NSMakeRange(24, 4),
                calRange = NSMakeRange(29, 5), greyRange = NSMakeRange(35, 4),
                tmpRange = NSMakeRange(40, 4);
        [s addAttribute:NSForegroundColorAttributeName value:[NSColor redColor] range:redRange];
        [s addAttribute:NSBackgroundColorAttributeName value:[NSColor yellowColor] range:hiRange];
        /* a catalog colour obtained BEFORE activation (resolves natively = black) */
        [s addAttribute:NSForegroundColorAttributeName value:[NSColor textColor] range:sysRange];
        /* an exact palette colour, as our class-method swaps hand out while dark */
        [s addAttribute:NSForegroundColorAttributeName
                  value:[NSColor colorWithDeviceRed:0.90 green:0.90 blue:0.92 alpha:1] range:oursRange];
        /* the same palette colour after an app converts it to calibrated RGB */
        [s addAttribute:NSForegroundColorAttributeName
                  value:[[NSColor colorWithDeviceRed:0.90 green:0.90 blue:0.92 alpha:1]
                            colorUsingColorSpaceName:NSCalibratedRGBColorSpace] range:calRange];
        /* ...and after an app converts it to greyscale (calibrated white) */
        [s addAttribute:NSForegroundColorAttributeName
                  value:[[NSColor colorWithDeviceRed:0.90 green:0.90 blue:0.92 alpha:1]
                            colorUsingColorSpaceName:NSCalibratedWhiteColorSpace] range:greyRange];
        /* storage colour = our light palette text, but a temporary (display-only)
           black overrides it at draw time -- how selectedTextColor reaches the
           glyphs of selected text (Finder's rename field) */
        [s addAttribute:NSForegroundColorAttributeName
                  value:[NSColor colorWithDeviceRed:0.90 green:0.90 blue:0.92 alpha:1] range:tmpRange];
        [tv.textStorage setAttributedString:s];
        [tv.layoutManager addTemporaryAttribute:NSForegroundColorAttributeName value:[NSColor blackColor]
                              forCharacterRange:tmpRange];
        [tv.layoutManager ensureLayoutForTextContainer:tv.textContainer];

        /* glyph rects in view (flipped == bitmap) coords */
        NSPoint o = tv.textContainerOrigin;
        NSRect helloR = NSOffsetRect([tv.layoutManager boundingRectForGlyphRange:NSMakeRange(0, 5)
                                                                inTextContainer:tv.textContainer], o.x, o.y);
        NSRect redR = NSOffsetRect([tv.layoutManager boundingRectForGlyphRange:redRange
                                                              inTextContainer:tv.textContainer], o.x, o.y);
        NSRect hiR = NSOffsetRect([tv.layoutManager boundingRectForGlyphRange:hiRange
                                                             inTextContainer:tv.textContainer], o.x, o.y);
        NSRect sysR = NSOffsetRect([tv.layoutManager boundingRectForGlyphRange:sysRange
                                                              inTextContainer:tv.textContainer], o.x, o.y);
        NSRect oursR = NSOffsetRect([tv.layoutManager boundingRectForGlyphRange:oursRange
                                                               inTextContainer:tv.textContainer], o.x, o.y);
        NSRect calR = NSOffsetRect([tv.layoutManager boundingRectForGlyphRange:calRange
                                                              inTextContainer:tv.textContainer], o.x, o.y);
        NSRect greyR = NSOffsetRect([tv.layoutManager boundingRectForGlyphRange:greyRange
                                                               inTextContainer:tv.textContainer], o.x, o.y);
        NSRect tmpR = NSOffsetRect([tv.layoutManager boundingRectForGlyphRange:tmpRange
                                                              inTextContainer:tv.textContainer], o.x, o.y);
        NSInteger bgx = 792, bgy = 52;   /* bottom-right corner: page only */
        CGFloat mn, mx;

        /* inactive baseline */
        NSBitmapImageRep *light0 = render(tv);
        expect("inactive: page is white", lum(pxp(light0, bgx, bgy)) > 0.95);
        scan(light0, helloR, &mn, &mx);
        expect("inactive: black text is dark", mn < 0.2);
        int yb, yd;
        yellows(light0, hiR, &yb, &yd);
        expect("inactive: highlight is bright yellow", yb > 20);

        /* active */
        ds_syscolor_install();   /* as the payload constructor does */
        ds_textview_install();
        ds_textview_install();   /* idempotent */
        ds_set_active(1);
        NSBitmapImageRep *dark = render(tv);
        if (getenv("IT_DUMP")) {
            [[light0 representationUsingType:NSPNGFileType properties:@{}] writeToFile:@"/tmp/itv-light.png" atomically:YES];
            [[dark representationUsingType:NSPNGFileType properties:@{}] writeToFile:@"/tmp/itv-dark.png" atomically:YES];
        }
        CGFloat bg = lum(pxp(dark, bgx, bgy));
        /* The offscreen rep is colour-managed, so compare against a reference
           render of a literal device-RGB 0.118 page, not the raw number. */
        NSTextView *ref = [[NSTextView alloc] initWithFrame:frame];
        [[[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                       backing:NSBackingStoreBuffered defer:NO] setContentView:ref];
        ref.backgroundColor = [NSColor colorWithDeviceRed:0.118 green:0.118 blue:0.118 alpha:1];
        ds_set_active(0);
        CGFloat want = lum(pxp(render(ref), bgx, bgy));
        ds_set_active(1);
        printf("  active page luminance = %.3f (reference 0.118 page = %.3f)\n", bg, want);
        expect("active: page is dark text background (0.118)", fabs(bg - want) < 0.01);
        scan(dark, helloR, &mn, &mx);
        printf("  active black-run max luminance = %.3f\n", mx);
        expect("active: black text renders light", mx > 0.7);
        expect("active: red run still red", has_reddish(dark, redR));
        yellows(dark, hiR, &yb, &yd);
        printf("  active highlight: bright-yellow px=%d dark-yellowish px=%d\n", yb, yd);
        expect("active: no bright-yellow highlight left", yb == 0);
        expect("active: highlight is a dark yellowish fill", yd > 20);
        scan(dark, sysR, &mn, &mx);
        expect("active: pre-activation catalog textColor renders light", mx > 0.7);
        scan(dark, oursR, &mn, &mx);
        expect("active: exact palette colour passes through (stays light)", mx > 0.7);
        scan(dark, calR, &mn, &mx);
        printf("  calibrated-converted palette text max luminance = %.3f\n", mx);
        expect("active: palette colour converted to calibrated stays light", mx > 0.7);
        scan(dark, greyR, &mn, &mx);
        printf("  greyscale-converted palette text max luminance = %.3f\n", mx);
        expect("active: palette colour converted to greyscale stays light", mx > 0.7);
        scan(dark, tmpR, &mn, &mx);
        printf("  temporary-black-over-palette text max luminance = %.3f\n", mx);
        expect("active: colour actually set for drawing (temp attr) is remapped", mx > 0.7);

        /* system colours resolve dark only while drawing (ds_syscolor); outside
           drawing they stay native, so saves and archives are unaffected */
        NSColor *tbg = [[NSColor textBackgroundColor] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
        expect("active, outside drawing: +textBackgroundColor stays native", tbg && tbg.redComponent > 0.9);
        { NSTextView *sv = make_tv(frame, @"Hello", nil);
          NSWindow *sw = host(frame, sv); (void)sw;
          [sv setSelectedRange:NSMakeRange(0, 5)];
          [sw makeFirstResponder:sv];
          /* the offscreen window isn't key, so AppKit draws the inactive
             selection (secondarySelectedControlColor): dark grey, as native */
          NSBitmapImageRep *sr2 = render(sv); NSRect hr = to_px(sr2, helloR);
          /* ...or, if the window became key, the active one: dark blue. Both
             are native; either way a dark fill under light text. */
          int sel = 0, tot = 0, light = 0;
          for (NSInteger y = (NSInteger)NSMinY(hr); y < (NSInteger)NSMaxY(hr); y++)
              for (NSInteger x = (NSInteger)NSMinX(hr); x < (NSInteger)NSMaxX(hr); x++) {
                  CGFloat l = lum(px(sr2, x, y)); tot++;
                  if (l > 0.2 && l < 0.55) sel++;
                  if (l > 0.95) light++;
              }
          printf("  selection (window key=%d): %d/%d px dark selection fill, %d px near-white\n",
                 sw.isKeyWindow, sel, tot, light);
          expect("active: selection renders a dark fill under light text",
                 sel * 2 > tot && light == 0); }

        /* a page colour fetched while dark (new document opened in dark mode):
           already a display colour, must stay dark, not flip to light */
        NSTextView *nv = [[NSTextView alloc] initWithFrame:frame];
        {
          [[[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask
                                         backing:NSBackingStoreBuffered defer:NO] setContentView:nv];
          nv.backgroundColor = [NSColor textBackgroundColor];   /* swapped: dark palette */
          CGFloat nb = lum(pxp(render(nv), bgx, bgy));
          printf("  page from +textBackgroundColor while dark = %.3f\n", nb);
          expect("active: page colour fetched while dark stays dark", nb < 0.3); }

        /* a coloured run wrapping onto a second line renders the same on both
           lines (a remapped fill must not leak into the next run and be
           remapped again) */
        { NSTextView *wv = make_tv(frame, @"blue blue blue blue blue blue blue blue blue", [NSColor blueColor]);
          wv.textContainer.containerSize = NSMakeSize(300, 1e6);
          wv.textContainer.widthTracksTextView = NO;
          NSWindow *ww = host(frame, wv); (void)ww;
          [wv.layoutManager ensureLayoutForTextContainer:wv.textContainer];
          NSBitmapImageRep *wr = render(wv);
          CGFloat b1 = max_blue(wr, NSMakeRect(0, 2, 300, 26)), b2 = max_blue(wr, NSMakeRect(0, 32, 300, 26));
          printf("  wrapped blue run: line1 brightest blue %.2f, line2 brightest blue %.2f\n", b1, b2);
          expect("active: wrapped coloured run renders the same on both lines", b1 > 0.5 && fabs(b1 - b2) < 0.05); }

        /* a text view that paints no background over a light view (a search
           field's field editor, a transparent text view) keeps dark text */
        { DSWhiteView *wbox = [[DSWhiteView alloc] initWithFrame:frame];
          NSTextView *cv = make_tv(frame, @"Hello", nil);
          cv.drawsBackground = NO;
          [wbox addSubview:cv];
          NSWindow *cw = host(frame, wbox); (void)cw;
          NSBitmapImageRep *crr = render(wbox);
          scan(crr, helloR, &mn, &mx);
          printf("  no-background text view over white: darkest text %.2f\n", mn);
          expect("active: text over an un-darkened light background stays dark", mn < 0.2); }

        /* an already-dark text view (black page, white text) is left as is */
        { NSTextView *dv = make_tv(frame, @"Hello", [NSColor whiteColor]);
          dv.backgroundColor = [NSColor blackColor];
          NSWindow *dw = host(frame, dv); (void)dw;
          NSBitmapImageRep *drr = render(dv);
          scan(drr, helloR, &mn, &mx);
          CGFloat dpage = lum(pxp(drr, bgx, bgy));
          printf("  already-dark view: page %.2f, brightest text %.2f\n", dpage, mx);
          expect("active: already-dark page stays dark", dpage < 0.1);
          expect("active: already-dark view's white text stays white", mx > 0.7); }

        /* views built from our colours while dark (fetched for a new document) */
        /* (system colours are AppKit's own dynamic ones since ds_syscolor, so
           what an app fetches while dark is that, not one of our colours) */
        NSTextView *pv = make_tv(frame, @"Hello hilite", [NSColor textColor]);
        [pv.textStorage addAttribute:NSBackgroundColorAttributeName value:[NSColor selectedTextBackgroundColor]
                               range:NSMakeRange(6, 6)];
        NSWindow *pw = host(frame, pv); (void)pw;
        NSRect pvHi = NSOffsetRect([pv.layoutManager boundingRectForGlyphRange:NSMakeRange(6, 6)
                                                                inTextContainer:pv.textContainer],
                                   pv.textContainerOrigin.x, pv.textContainerOrigin.y);

        /* data safety: nothing stored changed */
        NSColor *storedBg = [tv.backgroundColor colorUsingColorSpaceName:NSDeviceRGBColorSpace];
        expect("data: stored backgroundColor still white", storedBg && lum(storedBg) > 0.99);
        id fg0 = [tv.textStorage attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
        expect("data: char 0 still has no foreground attribute", fg0 == nil);
        id fgR = [tv.textStorage attribute:NSForegroundColorAttributeName atIndex:redRange.location effectiveRange:NULL];
        expect("data: red run still redColor", [fgR isEqual:[NSColor redColor]]);

        /* print path: PDF is generated with a non-screen context -> not remapped */
        NSData *pdf = [tv dataWithPDFInsideRect:tv.bounds];
        NSPDFImageRep *pdfRep = [NSPDFImageRep imageRepWithData:pdf];
        NSBitmapImageRep *pr = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:(NSInteger)frame.size.width pixelsHigh:(NSInteger)frame.size.height
            bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:pr]];
        [[NSColor magentaColor] set]; NSRectFill(frame);
        [pdfRep drawInRect:frame];
        [NSGraphicsContext restoreGraphicsState];
        /* A text view's PDF carries no page fill (even in light mode), so judge by
           the text: black glyphs must stay dark in print output. */
        scan(pr, helloR, &mn, &mx);
        expect("print: PDF text stays black (not remapped)", mn < 0.2);
        /* ...and no dark page is painted into print output (native prints no
           page fill here; a dark fill would mean the screen-only gate failed). */
        expect("print: PDF has no dark page fill", lum(pxp(pr, bgx, bgy)) > 0.5);

        /* scope: plain string drawing (no text view) is not remapped */
        NSBitmapImageRep *sr = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:240 pixelsHigh:60 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:sr]];
        [[NSColor whiteColor] set]; NSRectFill(frame);
        [[[NSAttributedString alloc] initWithString:@"Hello" attributes:@{NSFontAttributeName: font}]
            drawInRect:frame];
        [NSGraphicsContext restoreGraphicsState];
        scan(sr, NSMakeRect(0, 0, 80, 40), &mn, &mx);
        expect("scope: string drawing outside text view stays dark", mn < 0.2);

        /* scope: a cell's light text in a plain view (TextEdit's ruler numbers)
           is its own colour, not remapped as a light page's text */
        { DSCellView *cv = [[DSCellView alloc] initWithFrame:NSMakeRect(0, 0, 120, 40)];
          cv.cell = [[NSTextFieldCell alloc] initTextCell:@"MMM"];
          [cv.cell setFont:font]; [cv.cell setDrawsBackground:NO]; [cv.cell setBordered:NO];
          [cv.cell setTextColor:[NSColor colorWithDeviceRed:0.9 green:0.9 blue:0.92 alpha:1]];
          NSWindow *cw = host(cv.frame, cv); (void)cw;
          NSBitmapImageRep *cr = render(cv);
          CGFloat cmn, cmx, save = g_points_wide; g_points_wide = 120;
          scan(cr, NSMakeRect(0, 0, 120, 40), &cmn, &cmx);
          g_points_wide = save;
          printf("  cell text: brightest %.3f\n", cmx);
          expect("scope: a cell's light text outside a text view stays light", cmx > 0.8); }

        /* restore */
        ds_set_active(0);
        NSBitmapImageRep *light1 = render(tv);
        expect("restore: light render identical to baseline", same(light0, light1));

        /* back in light, colours fetched while dark render natively again */
        CGFloat lpage = lum(pxp(render(nv), bgx, bgy));
        printf("  light: page from dark-fetched +textBackgroundColor = %.2f\n", lpage);
        expect("light: page fetched while dark renders light again", lpage > 0.95);
        NSBitmapImageRep *pr2 = render(pv);
        scan(pr2, helloR, &mn, &mx);
        printf("  light: text in dark-fetched text colour, darkest %.2f\n", mn);
        expect("light: text in dark-fetched text colour renders dark again", mn < 0.2);
        NSColor *hc = pxp(pr2, NSMinX(pvHi) + 1, NSMidY(pvHi));
        printf("  light: dark-fetched selection colour fill = %.2f %.2f %.2f\n", hc.redComponent, hc.greenComponent, hc.blueComponent);
        expect("light: selection colour fetched while dark renders light again", lum(hc) > 0.6);

        printf("%s\n", g_fail ? "TEXTVIEW FAIL" : "TEXTVIEW OK");
        return g_fail;
    }
}
