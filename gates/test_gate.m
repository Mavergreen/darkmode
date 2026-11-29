#import <Cocoa/Cocoa.h>
#include <assert.h>
#include <math.h>
#include "gate.h"

/* The gate core on its own: the rule language and the measurements.
   Runs on the host and on the 10.9 VM. Last line: GATE OK. */

static int ev(const char *rule, const gate_value *v, int n) {
    double l, r; char err[128] = "";
    int res = gate_eval(rule, v, n, &l, &r, err, sizeof err);
    printf("  %-40s -> %d  (lhs %.3f rhs %.3f) %s\n", rule, res, l, r, err);
    return res;
}
static int near(double a, double b) { return fabs(a - b) < 0.01; }

@interface GateGrey : NSView @end
@implementation GateGrey
- (void)drawRect:(NSRect)r { [[NSColor colorWithDeviceWhite:0.5 alpha:1] set]; NSRectFill(r); }
@end

int main(void) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    gate_value v[] = { {"surface", 0.16}, {"face", 0.219}, {"glyph", 0.9}, {"corner", 0.161} };
    assert(ev("face ~ over(surface, 0.07) +- 0.05", v, 4) == 1);
    assert(ev("glyph > face + 0.4", v, 4) == 1);
    assert(ev("corner ~ surface +- 0.03", v, 4) == 1);
    assert(ev("face < surface - 0.01", v, 4) == 0);
    assert(ev("glyph > 0.75", v, 4) == 1);
    assert(ev("face < 0.3 - 0.1 + 0.05", v, 4) == 1);   /* 0.219 < 0.25: chained arithmetic */
    assert(ev("nope > 0.5", v, 4) == -1);            /* unknown name */
    assert(ev("face ~ surface", v, 4) == -1);        /* ~ needs a tolerance */
    assert(ev("face >", v, 4) == -1);                /* incomplete */
    assert(ev("face > 0.1 junk", v, 4) == -1);       /* trailing text */

    /* a 20x10 device-RGB bitmap: left half 0.2 grey, right half white */
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:20 pixelsHigh:10 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    unsigned char *p = [r bitmapData];
    for (int y = 0; y < 10; y++) for (int x = 0; x < 20; x++) {
        unsigned char *q = p + y * [r bytesPerRow] + x * 4;
        q[0] = q[1] = q[2] = x < 10 ? 51 : 255; q[3] = 255;
    }
    double m;
    assert(gate_measure_rect(r, NSMakeRect(5, 5, 0, 0), GATE_AT, &m) && near(m, 0.2));
    assert(gate_measure_rect(r, NSMakeRect(0, 0, 20, 10), GATE_BRIGHTEST, &m) && near(m, 1.0));
    assert(gate_measure_rect(r, NSMakeRect(0, 0, 20, 10), GATE_DARKEST, &m) && near(m, 0.2));
    assert(gate_measure_rect(r, NSMakeRect(0, 0, 20, 10), GATE_MEAN, &m) && near(m, 0.6));
    assert(!gate_measure_rect(r, NSMakeRect(15, 5, 10, 2), GATE_MEAN, &m));   /* past the right edge */
    assert(!gate_measure_rect(r, NSMakeRect(25, 5, 0, 0), GATE_AT, &m));

    /* gate_render: a view filled 0.5 grey reads back 0.5 */
    NSView *gv = [[GateGrey alloc] initWithFrame:NSMakeRect(0, 0, 8, 8)];
    NSBitmapImageRep *gr = gate_render(gv);
    assert(gr && [gr pixelsWide] == 8 && [gr pixelsHigh] == 8);
    assert(gate_measure_rect(gr, NSMakeRect(4, 4, 0, 0), GATE_AT, &m) && near(m, 0.5));

    puts("GATE OK");
    [pool drain];
    return 0;
}
