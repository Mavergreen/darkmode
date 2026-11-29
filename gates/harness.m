#include "catalogue.h"
#include <string.h>

@interface GateSurface : NSView { @public int dark; } @end
@implementation GateSurface
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)r {
#if GATE_HOST
    [[NSColor windowBackgroundColor] set];
#else
    if (dark) [[NSColor colorWithDeviceRed:0.16 green:0.16 blue:0.17 alpha:1] set];
    else [[NSColor colorWithDeviceWhite:0.93 alpha:1] set];
#endif
    NSRectFill(r);
}
@end

NSView *gate_stage(NSView *control, int dark) {
    NSRect c = [control frame];
    GateSurface *s = [[GateSurface alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(c) + 20, NSHeight(c) + 20)];
    [control setFrameOrigin:NSMakePoint(10, 10)];
    [s addSubview:control];
    NSWindow *w = [[NSWindow alloc] initWithContentRect:[s frame] styleMask:NSBorderlessWindowMask
                                                backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    [w setContentView:s];
    gate_stage_set_dark(s, dark);
    return s;
}

void gate_stage_set_dark(NSView *stage, int dark) {
    ((GateSurface *)stage)->dark = dark;
#if GATE_HOST
    [[stage window] setAppearance:[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]];
#endif
    [stage setNeedsDisplay:YES];
    for (NSView *v in [stage subviews]) [v setNeedsDisplay:YES];
}

BOOL gate_is_window(NSView *v) { return [v window] && ![v superview] && [[v window] contentView] != v; }
static void set_window_dark(NSView *frame, int dark) {
#if GATE_HOST
    [[frame window] setAppearance:[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]];
#else
    (void)dark;   /* the payload's switch (to_dark/to_light) */
#endif
    [frame setNeedsDisplay:YES];
}

static NSRect probe_rect(const gate_probe *p, NSRect c) {
    double W = NSWidth(c), H = NSHeight(c);
    return NSMakeRect(NSMinX(c) + p->fx * W + p->dx, NSMinY(c) + p->fy * H + p->dy,
                      p->fw * W + p->dw, p->fh * H + p->dh);
}

int gate_probe_values(const gate_entry *e, NSBitmapImageRep *img, NSRect control, double surface,
                      gate_value *out, int max) {
    int n = 0;
    out[n].name = "surface"; out[n].value = surface; n++;
    for (int i = 0; i < GATE_MAX && e->probes[i].name && n < max; i++) {
        double v;
        if (!gate_measure_rect(img, probe_rect(&e->probes[i], control), e->probes[i].m, &v)) continue;   /* off-image: the rule reports it unknown */
        out[n].name = e->probes[i].name; out[n].value = v; n++;
    }
    return n;
}

int gate_check_entry(const gate_entry *e, NSBitmapImageRep *img, NSRect control, double surface,
                     int include_ours_only, gate_tally *t, FILE *report) {
    gate_value vals[GATE_MAX + 1];
    int n = gate_probe_values(e, img, control, surface, vals, GATE_MAX + 1), fails = 0;
    for (int i = 0; i < GATE_MAX && e->rules[i].text; i++) {
        const gate_rule *r = &e->rules[i];
        if (r->ours_only && !include_ours_only) {
            fprintf(report, "skip %s %s (ours only: %s)\n", e->name, r->text, r->ours_only);
            t->skip++; continue;
        }
        double l, rr; char err[160];
        int res = gate_eval(r->text, vals, n, &l, &rr, err, sizeof err);
        if (res == 1) t->pass++; else { t->fail++; fails++; }
        if (res < 0) fprintf(report, "FAIL %s %s (%s)\n", e->name, r->text, err);
        else fprintf(report, "%s %s %s (lhs=%.3f rhs=%.3f)\n", res ? "ok" : "FAIL", e->name, r->text, l, rr);
    }
    return fails;
}

static void dump(const char *dir, const char *entry, const char *which, NSBitmapImageRep *r) {
    if (!dir) return;
    NSString *p = [NSString stringWithFormat:@"%s/%s-%s.png", dir, entry, which];
    [[r representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]] writeToFile:p atomically:YES];
}

static BOOL same(NSBitmapImageRep *a, NSBitmapImageRep *b) {
    return [a pixelsWide] == [b pixelsWide] && [a pixelsHigh] == [b pixelsHigh] &&
           memcmp([a bitmapData], [b bitmapData], (size_t)([a bytesPerRow] * [a pixelsHigh])) == 0;
}

static double surface_of(NSBitmapImageRep *r) { double v = 0; gate_measure_rect(r, NSMakeRect(2, 2, 0, 0), GATE_AT, &v); return v; }

/* <dir>/contact-sheet.png: each entry's light and dark renders, side by side */
void gate_contact_sheet(const char *dir) {
    const gate_entry *cat; int n = gate_catalogue(&cat);
    NSMutableArray *rows = [NSMutableArray array];
    CGFloat W = 0, H = 0;
    for (int i = 0; i < n; i++) {
        NSImage *l = [[[NSImage alloc] initWithContentsOfFile:[NSString stringWithFormat:@"%s/%s-light.png", dir, cat[i].name]] autorelease];
        NSImage *d = [[[NSImage alloc] initWithContentsOfFile:[NSString stringWithFormat:@"%s/%s-dark.png", dir, cat[i].name]] autorelease];
        if (!l || !d) continue;
        [rows addObject:@[[NSString stringWithUTF8String:cat[i].name], l, d]];
        W = MAX(W, 160 + [l size].width + 10 + [d size].width);
        H += MAX([l size].height, [d size].height) + 6;
    }
    if (![rows count]) return;
    NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)W pixelsHigh:(NSInteger)H
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0] autorelease];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [[NSColor grayColor] set]; NSRectFill(NSMakeRect(0, 0, W, H));
    CGFloat y = H;
    for (NSArray *r in rows) {
        NSImage *l = r[1], *d = r[2];
        CGFloat h = MAX([l size].height, [d size].height);
        y -= h + 6;
        [r[0] drawAtPoint:NSMakePoint(4, y + h / 2 - 6) withAttributes:@{ NSForegroundColorAttributeName: [NSColor whiteColor] }];
        [l drawAtPoint:NSMakePoint(160, y) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
        [d drawAtPoint:NSMakePoint(170 + [l size].width, y) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
    }
    [NSGraphicsContext restoreGraphicsState];
    [[rep representationUsingType:NSPNGFileType properties:@{}] writeToFile:[NSString stringWithFormat:@"%s/contact-sheet.png", dir] atomically:YES];
}

gate_tally gate_run_all(const gate_run_opts *o) {
    gate_tally t = { 0, 0, 0 };
    const gate_entry *cat; int n = gate_catalogue(&cat);
    NSMutableArray *skipped = [NSMutableArray array];
    if (o->dump_dir) [[NSFileManager defaultManager] createDirectoryAtPath:@(o->dump_dir) withIntermediateDirectories:YES attributes:nil error:NULL];
    if (o->to_light) o->to_light();
    for (int i = 0; i < n; i++) {
        const gate_entry *e = &cat[i];
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        if (e->fixture && o->skip_pinned) {
            fprintf(o->report, "SKIP %s: pinned artwork (relations from %s)\n", e->name, e->native_from);
            t.skip++; [skipped addObject:@(e->name)]; [pool drain]; continue;
        }
        NSView *c = e->build();
        if (!c && e->fixture) {   /* recorded artwork, never committed: regenerate it as the message says */
            fprintf(o->report, "SKIP %s: pinned artwork absent (gates/widgets/%s.png); regenerate: OUT=<dir> sh gates/corpus.sh textedit, then copy <dir>/textedit/widgets/%s.png into gates/widgets/\n", e->name, e->fixture, e->fixture);
            t.skip++; [skipped addObject:@(e->name)]; [pool drain]; continue;
        }
        if (!c) { fprintf(o->report, "SKIP %s: class absent\n", e->name); t.skip++; [skipped addObject:@(e->name)]; [pool drain]; continue; }
        BOOL whole = gate_is_window(c);   /* a titled window's frame view: staged as it is */
        NSView *stage = whole ? c : gate_stage(c, 0);
        NSRect cf = whole ? [c bounds] : [c frame];
        if (whole) set_window_dark(c, 0);
        NSBitmapImageRep *light0 = gate_render(stage);
        if (o->to_dark) o->to_dark();
        if (whole) set_window_dark(c, 1); else gate_stage_set_dark(stage, 1);
        NSBitmapImageRep *dark = gate_render(stage);
        gate_check_entry(e, dark, cf, surface_of(dark), o->include_ours_only, &t, o->report);
        if (o->to_light) o->to_light();
        if (whole) set_window_dark(c, 0); else gate_stage_set_dark(stage, 0);
        NSBitmapImageRep *light1 = gate_render(stage);
        if (o->require_restore) {
            BOOL ok = same(light0, light1);
            fprintf(o->report, "%s %s light restored\n", ok ? "ok" : "FAIL", e->name);
            if (ok) t.pass++; else t.fail++;
        }
        if (o->values) {
            gate_value dv[GATE_MAX + 1], lv[GATE_MAX + 1];
            int nd = gate_probe_values(e, dark, cf, surface_of(dark), dv, GATE_MAX + 1);
            int nl = gate_probe_values(e, light0, cf, surface_of(light0), lv, GATE_MAX + 1);
            for (int k = 0; k < nd && k < nl; k++)
                fprintf(o->values, "%s %s dark=%.3f light=%.3f\n", e->name, dv[k].name, dv[k].value, lv[k].value);
        }
        dump(o->dump_dir, e->name, "light", light0);
        dump(o->dump_dir, e->name, "dark", dark);
        [[stage window] close];
        [pool drain];
    }
    fprintf(o->report, "pass %d fail %d skip %d%s%s%s\n", t.pass, t.fail, t.skip,
            [skipped count] ? " (skipped entries: " : "", [[skipped componentsJoinedByString:@" "] UTF8String], [skipped count] ? ")" : "");
    if (o->dump_dir) gate_contact_sheet(o->dump_dir);
    return t;
}
