#import <Cocoa/Cocoa.h>
#include <dlfcn.h>

/* Helper for it_dock.sh (dm.dock.v1 in the real Dock): measures what the
   Dock draws. No payload.
   Usage: it_dock --mirror   "mirror <id> <x> <y> <w> <h> mean <grey> lights <brightest> pid <dock pid>":
                             the shelf (the Dock's "Magic Mirror" window) as the display shows it.
                             At the bottom: its colourless pixels' mean grey below the icons. On the
                             left or right: the median grey of the strip between the screen's edge and
                             the icons (the side shelf is tinted by the blurred wallpaper behind it).
                             lights: the brightest point in the 5 pt along the screen's edge (the
                             running lights). "mirror none" when there is none.
          it_dock --screen   "screen mean <grey>": the whole screen's mean grey.
          it_dock --orient bottom|left|right
                             moves the Dock there, as System Preferences does (no restart). */

typedef struct { double mean, bright, median; } measure;
static int by_value(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
/* r (points, top-left) as the display shows it; with greys_only, the mean of
   its colourless pixels only; the median of all of them. The window
   server's window grabs leave the shelf out: only the display's image has it. */
static measure grab(CGRect r, int greys_only) {
    measure m = { -1, -1, -1 };
    CGImageRef img = CGDisplayCreateImageForRect(CGMainDisplayID(), r);
    if (!img) return m;
    NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithCGImage:img] autorelease];
    CGImageRelease(img);
    double sum = 0; long n = 0, all = 0; m.bright = 0;
    double *vals = malloc(sizeof(double) * (size_t)((rep.pixelsHigh / 2 + 1) * (rep.pixelsWide / 2 + 1)));
    for (NSInteger y = 0; y < rep.pixelsHigh; y += 2) for (NSInteger x = 0; x < rep.pixelsWide; x += 2) {
        NSColor *c = [[rep colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
        double a = [c alphaComponent];
        if (a < 0.05) continue;   /* the window's clear corners */
        double v = 0.30 * [c redComponent] + 0.59 * [c greenComponent] + 0.11 * [c blueComponent];
        if (v > m.bright) m.bright = v;
        vals[all++] = v;
        double hi = MAX(MAX([c redComponent], [c greenComponent]), [c blueComponent]);
        double lo = MIN(MIN([c redComponent], [c greenComponent]), [c blueComponent]);
        if (greys_only && hi - lo > 0.08) continue;   /* icons, the wallpaper */
        sum += v; n++;
    }
    m.mean = n ? sum / n : -1;
    if (all) { qsort(vals, (size_t)all, sizeof *vals, by_value); m.median = vals[all / 2]; }
    free(vals);
    return m;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc > 1 && !strcmp(argv[1], "--screen")) {
        measure m = grab(CGDisplayBounds(CGMainDisplayID()), 0);
        printf("screen mean %.3f\n", m.mean);
        return 0;
    }
    if (argc > 1 && !strcmp(argv[1], "--mirror")) {
        NSArray *l = [(NSArray *)CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID) autorelease];
        for (NSDictionary *w in l) {
            if (![w[(id)kCGWindowOwnerName] isEqual:@"Dock"] || ![w[(id)kCGWindowName] isEqual:@"Magic Mirror"]) continue;
            CGRect r; CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r);
            CGWindowID wid = [w[(id)kCGWindowNumber] unsignedIntValue];
            CGRect screen = CGDisplayBounds(CGMainDisplayID());
            double shelf, lights;
            if (r.size.width > r.size.height) {
                /* below the icons (13 to 4 pt from the screen edge), clear of the 3D shelf's slanted ends */
                shelf = grab(CGRectMake(r.origin.x + r.size.width * 0.15, CGRectGetMaxY(r) - 13, r.size.width * 0.7, 9), 1).mean;
                lights = grab(CGRectMake(r.origin.x, CGRectGetMaxY(r) - 5, r.size.width, 5), 0).bright;
            } else {
                /* between the screen's edge and the icons (1 to 7 pt from the edge) */
                int left = CGRectGetMidX(r) < CGRectGetMidX(screen);
                CGFloat edge = left ? CGRectGetMinX(screen) : CGRectGetMaxX(screen);
                CGFloat y = r.origin.y + r.size.height * 0.15, h = r.size.height * 0.7;
                shelf = grab(CGRectMake(left ? edge + 1 : edge - 7, y, 6, h), 0).median;
                lights = grab(CGRectMake(left ? edge : edge - 5, r.origin.y, 5, r.size.height), 0).bright;
            }
            printf("mirror %u %.0f %.0f %.0f %.0f mean %.3f lights %.3f pid %d\n", wid, r.origin.x, r.origin.y, r.size.width, r.size.height,
                   shelf, lights, [w[(id)kCGWindowOwnerPID] intValue]);
            return 0;
        }
        puts("mirror none");
        return 0;
    }
    if (argc > 2 && !strcmp(argv[1], "--orient")) {
        /* HIServices, private: what System Preferences' Dock pane calls */
        void (*set)(int, int) = (void (*)(int, int))dlsym(RTLD_DEFAULT, "CoreDockSetOrientationAndPinning");
        int o = !strcmp(argv[2], "left") ? 3 : !strcmp(argv[2], "right") ? 4 : !strcmp(argv[2], "bottom") ? 2 : 0;
        if (!set || !o) { fprintf(stderr, "it_dock: cannot move the Dock to %s\n", argv[2]); return 1; }
        set(o, 0);
        return 0;
    }
    fprintf(stderr, "usage: it_dock --mirror | --screen | --orient bottom|left|right\n");
    return 2;
}
}
