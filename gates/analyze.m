#import <Cocoa/Cocoa.h>
#include <math.h>

/* gates/analyze <results-dir> [allow.txt] — fault scores for corpus window
   captures (host). For every <app>/<state>/windows.txt line "<key>\t<x> <y>
   <w> <h>" it reads <key>.{light0,dark,light1}.png and prints, sorted:
     <app> <state> <key> light_area=<f> low_contrast_text=<f> restore=<f> switch=<f> crash=<0|1>
   light_area         dark capture pixels with L > 0.75 that belong to a light
                      surface, not a stroke: within 2 pixels of a pixel whose
                      whole 5x5 neighbourhood is light (a morphological
                      opening). Light text, and other lines under 5 pixels
                      wide, are not light area.
   low_contrast_text  text tiles whose strongest ink is within 0.35 of their
                      background (see text_score)
   restore            pixels with any channel > 2/255 apart, light0 vs light1
   switch             the same rule, a switched capture against the same mode's
                      launched one, the worst of dark and dark2 against dark0,
                      light1 and light2 against light0; -1 when the state has no
                      launched-dark pass (no pass2.txt: a run from before it)
   crash              <state>/crash.txt is not empty
   Fractions are of pixels (tiles) outside allow.txt's regions: lines
   "<app> <state> <key> <x> <y> <w> <h> <reason...>", window-relative points.
   gates/analyze --synth <case> <out.png> writes the test's synthetic images.
   gates/analyze --mark <dark.png> <out.png> outlines a capture's faults.
   gates/analyze --probe <png> <x> <y> prints one pixel's luminance.
   gates/analyze --diff <a.png> <b.png> prints restore's fraction between
   two captures (1.0000 when either is missing): the switching run's score.
   gates/analyze --score <png> prints one capture's light_area and
   low_contrast_text: an awkward moment's window with its sheet still open. */

typedef struct { int w, h; unsigned char *px; } image;   /* RGBA, 8 bit, device RGB, row 0 at top */

/* A capture's samples as the VM wrote them: no colour matching, whatever
   profile the PNG is tagged with (drawing it would convert it into this
   Mac's colour space, and move scores with the host's display). */
static image load(NSString *path) {
    image im = { 0, 0, NULL };
    NSBitmapImageRep *r = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:path]];
    if (!r || ([r bitsPerSample] != 8 && [r bitsPerSample] != 16)) return im;
    NSInteger spp = [r samplesPerPixel], shift = [r bitsPerSample] == 16 ? 8 : 0;
    BOOL alpha = [r hasAlpha], grey = spp - (alpha ? 1 : 0) == 1;
    im.w = (int)[r pixelsWide]; im.h = (int)[r pixelsHigh];
    im.px = malloc((size_t)im.w * im.h * 4);
    NSUInteger v[5];
    for (int y = 0; y < im.h; y++) for (int x = 0; x < im.w; x++) {
        [r getPixel:v atX:x y:y];
        unsigned char *p = im.px + ((size_t)y * im.w + x) * 4;
        p[0] = (unsigned char)(v[0] >> shift);
        p[1] = (unsigned char)(v[grey ? 0 : 1] >> shift);
        p[2] = (unsigned char)(v[grey ? 0 : 2] >> shift);
        p[3] = alpha ? (unsigned char)(v[spp - 1] >> shift) : 255;
    }
    return im;
}

static double lum(const image *im, int x, int y) {
    const unsigned char *p = im->px + ((size_t)y * im->w + x) * 4;
    return (p[0] + p[1] + p[2]) / (3 * 255.0);
}

/* allowances for one window, in pixels */
#define MAXALLOW 32
typedef struct { int n; NSRect r[MAXALLOW]; } allowed;
static int is_allowed(const allowed *a, int x, int y) {
    for (int i = 0; i < a->n; i++) if (NSPointInRect(NSMakePoint(x + 0.5, y + 0.5), a->r[i])) return 1;
    return 0;
}

/* one window's regions of allow.txt ("<app> <state> <key> <x> <y> <w> <h>
   <reason>", window points from the top left), in pixels at k a point */
static allowed allowed_for(NSArray *allow, NSString *app, NSString *state, NSString *key, double k) {
    allowed al = { 0 };
    for (NSString *a in allow) {
        NSArray *t = [a componentsSeparatedByString:@" "];
        if ([t count] < 8 || ![t[0] isEqual:app] || ![t[1] isEqual:state] || ![t[2] isEqual:key] || al.n >= MAXALLOW) continue;
        al.r[al.n++] = NSMakeRect([t[3] doubleValue] * k, [t[4] doubleValue] * k, [t[5] doubleValue] * k, [t[6] doubleValue] * k);
    }
    return al;
}

/* The light surfaces of a capture, one byte a pixel: light (L > 0.75) and
   within R of a core pixel, one whose (2R+1)^2 neighbourhood is all light
   (outside the image counts as light). Strokes narrower than 2R+1 drop out;
   a surface keeps its edges. Caller frees. */
#define R 2
static unsigned char *light_surface(const image *d) {
    size_t n = (size_t)d->w * d->h;
    unsigned char *l = malloc(n), *core = calloc(n, 1), *out = calloc(n, 1);
    for (int y = 0; y < d->h; y++) for (int x = 0; x < d->w; x++) l[(size_t)y * d->w + x] = lum(d, x, y) > 0.75;
    for (int y = 0; y < d->h; y++) for (int x = 0; x < d->w; x++) {
        int all = 1;
        for (int j = -R; j <= R && all; j++) for (int i = -R; i <= R && all; i++) {
            int u = x + i, v = y + j;
            if (u >= 0 && v >= 0 && u < d->w && v < d->h && !l[(size_t)v * d->w + u]) all = 0;
        }
        core[(size_t)y * d->w + x] = (unsigned char)all;
    }
    for (int y = 0; y < d->h; y++) for (int x = 0; x < d->w; x++) {
        if (!l[(size_t)y * d->w + x]) continue;
        for (int j = -R; j <= R; j++) for (int i = -R; i <= R; i++) {
            int u = x + i, v = y + j;
            if (u >= 0 && v >= 0 && u < d->w && v < d->h && core[(size_t)v * d->w + u]) { out[(size_t)y * d->w + x] = 1; goto next; }
        }
        next: ;
    }
    free(l); free(core);
    return out;
}

static double light_area(const image *d, const allowed *a) {
    long light = 0, all = 0;
    unsigned char *s = light_surface(d);
    for (int y = 0; y < d->h; y++) for (int x = 0; x < d->w; x++) {
        if (is_allowed(a, x, y)) continue;
        all++; if (s[(size_t)y * d->w + x]) light++;
    }
    free(s);
    return all ? (double)light / all : 0;
}

static double restore(const image *a0, const image *a1, const allowed *a) {
    if (a0->w != a1->w || a0->h != a1->h) return 1;
    long diff = 0, all = 0;
    for (int y = 0; y < a0->h; y++) for (int x = 0; x < a0->w; x++) {
        if (is_allowed(a, x, y)) continue;
        all++;
        const unsigned char *p = a0->px + ((size_t)y * a0->w + x) * 4, *q = a1->px + ((size_t)y * a1->w + x) * 4;
        for (int c = 0; c < 4; c++) if (abs(p[c] - q[c]) > 2) { diff++; break; }
    }
    return all ? (double)diff / all : 0;
}

/* Text, found as small high-frequency marks: the capture in 12x12-pixel
   tiles; a tile's background is its commonest luminance (32 bins); its ink
   is pixels more than 0.04 from that. A tile with 5-60% ink, spread over at
   least 3 rows and 3 columns with no row or column holding over 40% of it
   (control edges, separators and corners pile into a line), and switching
   between ink and background at least 8 times along its rows and 8 times
   along its columns (a bezel's blurred edge does not), is text-like.
   Tuned on the first corpus run (2026-11-28): windows legible by eye (the
   crash dialog, Keychain Access, System Preferences > General) score under
   0.03, the rest being their dim titles; the 8-switch rule took them from
   0.13-0.23. 0.35 is legibility: native's secondary labels (55% white over the window, ~0.48 above it) clear it.
   It is low contrast when even its strongest ink is within 0.35 of the
   background, so anti-aliased edges don't count against legible text. */
#define TILE 12
static double text_score(const image *d, const allowed *a, NSMutableArray *marks) {
    long text = 0, low = 0;
    for (int ty = 0; ty + TILE <= d->h; ty += TILE) for (int tx = 0; tx + TILE <= d->w; tx += TILE) {
        if (is_allowed(a, tx + TILE / 2, ty + TILE / 2)) continue;
        int hist[32] = { 0 };
        for (int y = ty; y < ty + TILE; y++) for (int x = tx; x < tx + TILE; x++) {
            int b = (int)(lum(d, x, y) * 31.999); hist[b]++;
        }
        int mode = 0; for (int b = 1; b < 32; b++) if (hist[b] > hist[mode]) mode = b;
        double bg = 0; int nbg = 0;   /* the background's mean, within its bin */
        for (int y = ty; y < ty + TILE; y++) for (int x = tx; x < tx + TILE; x++)
            if ((int)(lum(d, x, y) * 31.999) == mode) { bg += lum(d, x, y); nbg++; }
        bg /= nbg;
        int ink = 0, row[TILE] = { 0 }, col[TILE] = { 0 }; double strongest = 0;
        for (int y = ty; y < ty + TILE; y++) for (int x = tx; x < tx + TILE; x++) {
            double c = fabs(lum(d, x, y) - bg);
            if (c > 0.04) { ink++; row[y - ty]++; col[x - tx]++; if (c > strongest) strongest = c; }
        }
        double f = (double)ink / (TILE * TILE);
        if (f < 0.05 || f > 0.6) continue;
        int rows = 0, cols = 0, maxline = 0;   /* strokes spread; edges and rules pile into a line */
        for (int i = 0; i < TILE; i++) {
            if (row[i]) rows++;
            if (col[i]) cols++;
            if (row[i] > maxline) maxline = row[i];
            if (col[i] > maxline) maxline = col[i];
        }
        if (rows < 3 || cols < 3 || maxline > 0.4 * ink) continue;
        int hx = 0, vx = 0;   /* ink/background switches along rows and along columns */
        for (int y = ty; y < ty + TILE; y++) for (int x = tx + 1; x < tx + TILE; x++)
            if ((fabs(lum(d, x, y) - bg) > 0.04) != (fabs(lum(d, x - 1, y) - bg) > 0.04)) hx++;
        for (int x = tx; x < tx + TILE; x++) for (int y = ty + 1; y < ty + TILE; y++)
            if ((fabs(lum(d, x, y) - bg) > 0.04) != (fabs(lum(d, x, y - 1) - bg) > 0.04)) vx++;
        if (hx < 8 || vx < 8) continue;
        text++;
        if (strongest < 0.35) { low++; [marks addObject:[NSValue valueWithRect:NSMakeRect(tx, ty, TILE, TILE)]]; }
    }
    return text ? (double)low / text : 0;
}

static NSArray *lines(NSString *path) {
    NSString *s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *l in [s componentsSeparatedByString:@"\n"])
        if ([[l stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length] && ![l hasPrefix:@"#"]) [out addObject:l];
    return out;
}

static int analyze(NSString *root, NSString *allowPath) {
    NSArray *allow = allowPath ? lines(allowPath) : [NSArray array];
    NSMutableArray *out = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    int bad = 0;
    for (NSString *app in [fm contentsOfDirectoryAtPath:root error:NULL]) {
        NSString *ad = [root stringByAppendingPathComponent:app];
        for (NSString *state in [fm contentsOfDirectoryAtPath:ad error:NULL]) {
            NSString *sd = [ad stringByAppendingPathComponent:state];
            if (![fm fileExistsAtPath:[sd stringByAppendingPathComponent:@"windows.txt"]]) continue;
            NSDictionary *ca = [fm attributesOfItemAtPath:[sd stringByAppendingPathComponent:@"crash.txt"] error:NULL];
            int crash = ca && [ca fileSize] > 0;
            NSArray *wins = lines([sd stringByAppendingPathComponent:@"windows.txt"]);
            if (![wins count] && crash) [out addObject:[NSString stringWithFormat:@"%@ %@ - light_area=0.0000 low_contrast_text=0.0000 restore=0.0000 switch=0.0000 crash=1", app, state]];
            for (NSString *w in wins) {
                NSArray *f = [w componentsSeparatedByString:@"\t"];
                NSString *key = f[0];
                NSArray *g = [f count] > 1 ? [f[1] componentsSeparatedByString:@" "] : nil;
                double ww = [g count] == 4 ? [g[2] doubleValue] : 0;
                NSString *base = [sd stringByAppendingPathComponent:key];
                image l0 = load([base stringByAppendingString:@".light0.png"]), l1 = load([base stringByAppendingString:@".light1.png"]),
                      dk = load([base stringByAppendingString:@".dark.png"]);
                if (!l0.px || !l1.px || !dk.px) {   /* generic-*: a guessed window may come and go */
                    fprintf(stderr, "analyze: %s: missing capture\n", [base UTF8String]);
                    if (![app hasPrefix:@"generic-"]) bad = 1;
                    continue;
                }
                /* the launched-dark pass: all three, or none (an older run) */
                image d0 = load([base stringByAppendingString:@".dark0.png"]), l2 = load([base stringByAppendingString:@".light2.png"]),
                      d2 = load([base stringByAppendingString:@".dark2.png"]);
                int pass2 = (d0.px != NULL) + (l2.px != NULL) + (d2.px != NULL);
                /* a state that had the pass (pass2.txt) owes every window all three */
                if (pass2 < 3 && (pass2 || [fm fileExistsAtPath:[sd stringByAppendingPathComponent:@"pass2.txt"]])) {
                    fprintf(stderr, "analyze: %s: missing capture (launched dark)\n", [base UTF8String]);
                    if (![app hasPrefix:@"generic-"]) bad = 1;
                    free(l0.px); free(l1.px); free(dk.px); free(d0.px); free(l2.px); free(d2.px);
                    continue;
                }
                double k = ww > 0 ? dk.w / ww : 1;   /* capture pixels per window point */
                allowed al = allowed_for(allow, app, state, key, k);
                double rs = restore(&l0, &l1, &al), sw = -1;
                if (pass2 == 3) {
                    sw = rs;
                    double v[3] = { restore(&d0, &dk, &al), restore(&d0, &d2, &al), restore(&l0, &l2, &al) };
                    for (int i = 0; i < 3; i++) if (v[i] > sw) sw = v[i];
                }
                [out addObject:[NSString stringWithFormat:@"%@ %@ %@ light_area=%.4f low_contrast_text=%.4f restore=%.4f switch=%@ crash=%d",
                    app, state, key, light_area(&dk, &al), text_score(&dk, &al, nil), rs,
                    sw < 0 ? @"-1" : [NSString stringWithFormat:@"%.4f", sw], crash]];
                free(l0.px); free(l1.px); free(dk.px); free(d0.px); free(l2.px); free(d2.px);
            }
        }
    }
    for (NSString *l in [out sortedArrayUsingSelector:@selector(compare:)]) printf("%s\n", [l UTF8String]);
    return bad;
}

/* --synth: dark (0.16), dark2 (2/255 lighter), dot2x (dark2x with one white pixel), half (right half white), dark2x / half2x (the same
   at 200x200, a 2x capture of a 100pt window), block (dark with a 10x10
   white block), text30 / text90 (lines of 11pt text, grey 0.30 / 0.90, on 0.16) */
static int synth(const char *kind, const char *out) {
    int text = !strncmp(kind, "text", 4), x2 = strstr(kind, "2x") != NULL;   /* dot2x too */
    int w = text || x2 ? 200 : 100, h = x2 ? 200 : 100;
    NSBitmapImageRep *r = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0] autorelease];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:r]];
    [[NSColor colorWithDeviceWhite:(!strcmp(kind, "dark2") ? 0.16 + 2 / 255.0 : 0.16) alpha:1] set]; NSRectFill(NSMakeRect(0, 0, w, h));
    [[NSColor colorWithDeviceWhite:1 alpha:1] set];
    if (!strcmp(kind, "half")) NSRectFill(NSMakeRect(50, 0, 50, 100));
    else if (!strcmp(kind, "half2x")) NSRectFill(NSMakeRect(100, 0, 100, 200));
    else if (!strcmp(kind, "block")) NSRectFill(NSMakeRect(40, 40, 10, 10));
    else if (!strcmp(kind, "dot2x")) NSRectFill(NSMakeRect(100, 100, 1, 1));
    else if (text) {
        NSDictionary *at = @{ NSFontAttributeName: [NSFont systemFontOfSize:11],
                              NSForegroundColorAttributeName: [NSColor colorWithDeviceWhite:(!strcmp(kind, "text30") ? 0.30 : 0.90) alpha:1] };
        for (int y = 4; y < h - 12; y += 16)
            [@"The quick brown fox jumps over" drawAtPoint:NSMakePoint(4, y) withAttributes:at];
    } else if (strcmp(kind, "dark") && strcmp(kind, "dark2") && strcmp(kind, "dark2x") && strcmp(kind, "dot2x")) { [NSGraphicsContext restoreGraphicsState]; fprintf(stderr, "unknown synth case %s\n", kind); return 2; }
    [NSGraphicsContext restoreGraphicsState];
    return [[r representationUsingType:NSPNGFileType properties:@{}] writeToFile:[NSString stringWithUTF8String:out] atomically:YES] ? 0 : 1;
}

/* --mark <dark.png> <out.png>: the capture with each low-contrast text tile
   outlined red and each light-surface pixel (light_area's) tinted yellow: where the
   window's faults are */
static int mark(const char *in, const char *out) {
    image d = load([NSString stringWithUTF8String:in]);
    if (!d.px) { fprintf(stderr, "cannot read %s\n", in); return 1; }
    allowed none = { 0 };
    NSMutableArray *m = [NSMutableArray array];
    text_score(&d, &none, m);
    unsigned char *surf = light_surface(&d);
    for (int y = 0; y < d.h; y++) for (int x = 0; x < d.w; x++)
        if (surf[(size_t)y * d.w + x]) { unsigned char *p = d.px + ((size_t)y * d.w + x) * 4; p[2] = p[2] / 3; }
    free(surf);
    for (NSValue *v in m) {
        NSRect r = [v rectValue];
        for (int y = (int)NSMinY(r); y < (int)NSMaxY(r); y++) for (int x = (int)NSMinX(r); x < (int)NSMaxX(r); x++) {
            if (y != (int)NSMinY(r) && y != (int)NSMaxY(r) - 1 && x != (int)NSMinX(r) && x != (int)NSMaxX(r) - 1) continue;
            unsigned char *p = d.px + ((size_t)y * d.w + x) * 4; p[0] = 255; p[1] = p[2] = 0; p[3] = 255;
        }
    }
    unsigned char *planes[1] = { d.px };
    NSBitmapImageRep *r = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:planes pixelsWide:d.w pixelsHigh:d.h
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:d.w * 4 bitsPerPixel:32] autorelease];
    int ok = [[r representationUsingType:NSPNGFileType properties:@{}] writeToFile:[NSString stringWithUTF8String:out] atomically:YES];
    free(d.px);
    return ok ? 0 : 1;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 4 && !strcmp(argv[1], "--mark")) return mark(argv[2], argv[3]);
        if (argc == 3 && !strcmp(argv[1], "--score")) {   /* one capture's dark scores (an awkward moment, open) */
            image d = load([NSString stringWithUTF8String:argv[2]]);
            if (!d.px) { fprintf(stderr, "cannot read %s\n", argv[2]); return 1; }
            allowed none = { 0 };
            printf("light_area=%.4f low_contrast_text=%.4f\n", light_area(&d, &none), text_score(&d, &none, nil));
            free(d.px);
            return 0;
        }
        if ((argc == 4 || argc == 9) && !strcmp(argv[1], "--diff")) {   /* restore's rule between two captures; 1 if either is missing */
            image x = load([NSString stringWithUTF8String:argv[2]]), y = load([NSString stringWithUTF8String:argv[3]]);
            allowed al = { 0 };   /* with allow.txt <app> <state> <key> <window width, points>: its regions not scored */
            if (argc == 9 && x.px && atof(argv[8]) > 0)
                al = allowed_for(lines([NSString stringWithUTF8String:argv[4]]), [NSString stringWithUTF8String:argv[5]],
                                 [NSString stringWithUTF8String:argv[6]], [NSString stringWithUTF8String:argv[7]], x.w / atof(argv[8]));
            printf("%.4f\n", x.px && y.px ? restore(&x, &y, &al) : 1.0);
            free(x.px); free(y.px);
            return 0;
        }
        if (argc == 5 && !strcmp(argv[1], "--probe")) {   /* one pixel's luminance, as the scores read it */
            image d = load([NSString stringWithUTF8String:argv[2]]);
            int x = atoi(argv[3]), y = atoi(argv[4]);
            if (!d.px || x < 0 || y < 0 || x >= d.w || y >= d.h) { fprintf(stderr, "cannot probe %s at %d,%d\n", argv[2], x, y); return 1; }
            printf("%.4f\n", lum(&d, x, y)); free(d.px); return 0;
        }
        if (argc == 4 && !strcmp(argv[1], "--synth")) return synth(argv[2], argv[3]);
        if (argc < 2 || argc > 3) { fprintf(stderr, "usage: %s <results-dir> [allow.txt] | --synth <case> <out.png> | --mark <dark.png> <out.png> | --probe <png> <x> <y> | --diff <a.png> <b.png> [<allow.txt> <app> <state> <key> <width-pt>] | --score <png>\n", argv[0]); return 2; }
        return analyze([NSString stringWithUTF8String:argv[1]], argc == 3 ? [NSString stringWithUTF8String:argv[2]] : nil);
    }
}
