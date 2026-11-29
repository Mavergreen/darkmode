#ifndef GATE_H
#define GATE_H
/* Fidelity gates: the shared core. Measuring a rendered control at probes,
   and a small rule language over those measurements. Compiles on the 10.9
   VM and on the modern host (MRC, 10.9 APIs). Spec:
   docs/superpowers/specs/2026-11-28-dark-fidelity-gates-design.md */
#import <Cocoa/Cocoa.h>
#include <stddef.h>

typedef enum { GATE_AT, GATE_BRIGHTEST, GATE_DARKEST, GATE_MEAN } gate_measure;

/* A probe, relative to the control's own bounds (flipped, top-left origin):
   origin = (fx*W + dx, fy*H + dy), size = (fw*W + dw, fh*H + dh);
   a 0x0 size is the single pixel at the origin. */
typedef struct { const char *name; gate_measure m;
                 double fx, fy, dx, dy;
                 double fw, fh, dw, dh; } gate_probe;

/* A rule in the rule language; ours_only = why we differ from native on
   purpose (the host skips it), or NULL. */
typedef struct { const char *text; const char *ours_only; } gate_rule;

typedef struct { const char *name; double value; } gate_value;

/* Lightness (r+g+b)/3 of the raw device-RGB pixels in `rect` (pixels,
   top-left origin), reduced by `m`. Returns 0 if the rect leaves the image. */
int gate_measure_rect(NSBitmapImageRep *r, NSRect rect, gate_measure m, double *out);

/* Rule language:
     rule := expr OP expr [ "+-" NUM ]      OP := "~" | ">" | "<"
     expr := term { ("+" | "-") NUM }
     term := NAME | NUM | "over(" term "," NUM ")"
   over(t, a) = t + a*(1 - t): a layer of white at alpha a over t.
   "a ~ b +- tol" holds when |a - b| <= tol, and needs the tolerance.
   Returns 1 holds, 0 fails, -1 error (message in err). */
int gate_eval(const char *rule, const gate_value *vals, int n,
              double *lhs, double *rhs, char *err, size_t errn);

/* The view drawn into a device-RGB bitmap the size of its bounds. */
NSBitmapImageRep *gate_render(NSView *v);
#endif
