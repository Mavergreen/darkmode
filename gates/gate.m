#include "gate.h"
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int gate_measure_rect(NSBitmapImageRep *r, NSRect rect, gate_measure m, double *out) {
    NSInteger W = [r pixelsWide], H = [r pixelsHigh];
    NSInteger x0 = (NSInteger)floor(NSMinX(rect)), y0 = (NSInteger)floor(NSMinY(rect));
    NSInteger w = (NSInteger)floor(NSWidth(rect)), h = (NSInteger)floor(NSHeight(rect));
    if (w < 1) w = 1;
    if (h < 1) h = 1;
    if (x0 < 0 || y0 < 0 || x0 + w > W || y0 + h > H) return 0;
    const unsigned char *p = [r bitmapData];
    NSInteger bpr = [r bytesPerRow], spp = [r samplesPerPixel];
    double best = m == GATE_DARKEST ? 1e9 : -1e9, sum = 0;
    for (NSInteger y = y0; y < y0 + h; y++)
        for (NSInteger x = x0; x < x0 + w; x++) {
            const unsigned char *q = p + y * bpr + x * spp;
            double l = (q[0] + q[1] + q[2]) / (3 * 255.0);
            sum += l;
            if (m == GATE_BRIGHTEST && l > best) best = l;
            if (m == GATE_DARKEST && l < best) best = l;
        }
    *out = (m == GATE_MEAN || m == GATE_AT) ? sum / (double)(w * h) : best;
    return 1;
}

/* ---- rule language: recursive descent over a string ---- */
typedef struct { const char *s; const gate_value *v; int n; char *err; size_t errn; int bad; } P;

static void fail(P *p, const char *what) {
    if (!p->bad) snprintf(p->err, p->errn, "%s at \"%.20s\"", what, p->s);
    p->bad = 1;
}
static void ws(P *p) { while (isspace((unsigned char)*p->s)) p->s++; }
static int lit(P *p, const char *t) {
    ws(p);
    size_t k = strlen(t);
    if (strncmp(p->s, t, k) != 0) return 0;
    p->s += k; return 1;
}
static int num(P *p, double *out) {
    ws(p);
    char *end;
    if (!(isdigit((unsigned char)*p->s) || *p->s == '.')) return 0;
    *out = strtod(p->s, &end);
    if (end == p->s) return 0;
    p->s = end; return 1;
}
static double term(P *p) {
    double x;
    ws(p);
    if (lit(p, "over(")) {
        double t = term(p), a;
        if (!lit(p, ",")) { fail(p, "expected ,"); return 0; }
        if (!num(p, &a)) { fail(p, "expected alpha"); return 0; }
        if (!lit(p, ")")) { fail(p, "expected )"); return 0; }
        return t + a * (1 - t);
    }
    if (num(p, &x)) return x;
    if (isalpha((unsigned char)*p->s) || *p->s == '_') {
        const char *b = p->s;
        while (isalnum((unsigned char)*p->s) || *p->s == '_' || *p->s == '.') p->s++;
        size_t k = (size_t)(p->s - b);
        for (int i = 0; i < p->n; i++)
            if (strlen(p->v[i].name) == k && strncmp(p->v[i].name, b, k) == 0) return p->v[i].value;
        p->s = b; fail(p, "unknown name"); return 0;
    }
    fail(p, "expected a value"); return 0;
}
static double expr(P *p) {
    double x = term(p), k;
    for (;;) {
        if (p->bad) return x;
        if (lit(p, "+-")) { p->s -= 2; return x; }   /* the tolerance, not an addition */
        if (lit(p, "+")) { if (!num(p, &k)) { fail(p, "expected number"); return x; } x += k; }
        else if (lit(p, "-")) { if (!num(p, &k)) { fail(p, "expected number"); return x; } x -= k; }
        else return x;
    }
}

int gate_eval(const char *rule, const gate_value *vals, int n,
              double *lhs, double *rhs, char *err, size_t errn) {
    P p = { rule, vals, n, err, errn, 0 };
    if (errn) err[0] = 0;
    *lhs = *rhs = 0;
    *lhs = expr(&p);
    char op = 0;
    if (!p.bad) { if (lit(&p, "~")) op = '~'; else if (lit(&p, ">")) op = '>'; else if (lit(&p, "<")) op = '<'; else fail(&p, "expected ~ > <"); }
    if (!p.bad) *rhs = expr(&p);
    double tol = -1;
    if (!p.bad && lit(&p, "+-") && !num(&p, &tol)) fail(&p, "expected tolerance");
    if (!p.bad) { ws(&p); if (*p.s) fail(&p, "unexpected text"); }
    if (!p.bad && op == '~' && tol < 0) fail(&p, "~ needs +- tolerance");
    if (!p.bad && op != '~' && tol >= 0) fail(&p, "+- only with ~");
    if (p.bad) return -1;
    if (op == '~') return fabs(*lhs - *rhs) <= tol;
    return op == '>' ? *lhs > *rhs : *lhs < *rhs;
}

NSBitmapImageRep *gate_render(NSView *v) {
    NSRect b = [v bounds];
    NSBitmapImageRep *r = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:(NSInteger)NSWidth(b) pixelsHigh:(NSInteger)NSHeight(b)
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0] autorelease];
    [r setSize:b.size];
    /* not cacheDisplayInRect:toBitmapImageRep: — on 10.14 it writes a rep made
       this way with its bytes out of order (0.5 grey reads 128 128 255 128) */
    NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep:r];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:g];
    [v displayRectIgnoringOpacity:b inContext:g];
    [g flushGraphics];
    [NSGraphicsContext restoreGraphicsState];
    return r;
}
