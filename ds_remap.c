#include "ds_remap.h"
#include <math.h>

/* Perceptual remap: invert CIE Lab lightness into the dark range, keep the
   Lab a and b axes (hue + chroma), gamut-clip back to RGB. Perceptual rather
   than HSL lightness because saturated light colours (yellow, L ~97) must go
   dark while saturated dark ones (blue, L ~32) go light, as native Dark Mode's
   adaptive colour mapping does. Colours are treated as sRGB. */

static CGFloat clamp01(CGFloat v) { return v < 0 ? 0 : (v > 1 ? 1 : v); }

static double to_lin(double c)   { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }
static double from_lin(double c) { return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055; }
static double f_lab(double t)    { return t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116; }
static double f_inv(double t)    { double t3 = t * t * t; return t3 > 0.008856 ? t3 : (t - 16.0 / 116) / 7.787; }

static const double XN = 0.95047, ZN = 1.08883;   /* D65 white */

static void rgb_to_lab(ds_rgba c, double *L, double *a, double *b) {
    double r = to_lin(clamp01(c.r)), g = to_lin(clamp01(c.g)), bl = to_lin(clamp01(c.b));
    double X = 0.4124 * r + 0.3576 * g + 0.1805 * bl;
    double Y = 0.2126 * r + 0.7152 * g + 0.0722 * bl;
    double Z = 0.0193 * r + 0.1192 * g + 0.9505 * bl;
    double fx = f_lab(X / XN), fy = f_lab(Y), fz = f_lab(Z / ZN);
    *L = 116 * fy - 16;
    *a = 500 * (fx - fy);
    *b = 200 * (fy - fz);
}

static ds_rgba lab_to_rgb(double L, double a, double b, CGFloat alpha) {
    double fy = (L + 16) / 116, fx = fy + a / 500, fz = fy - b / 200;
    double X = XN * f_inv(fx), Y = f_inv(fy), Z = ZN * f_inv(fz);
    double r  =  3.2406 * X - 1.5372 * Y - 0.4986 * Z;
    double g  = -0.9689 * X + 1.8758 * Y + 0.0415 * Z;
    double bl =  0.0557 * X - 0.2040 * Y + 1.0570 * Z;
    ds_rgba out = { clamp01(from_lin(r < 0 ? 0 : r)), clamp01(from_lin(g < 0 ? 0 : g)),
                    clamp01(from_lin(bl < 0 ? 0 : bl)), alpha };
    return out;
}

ds_rgba ds_adaptive_remap(ds_rgba in) {
    ds_rgba lo = ds_col_text_bg(), hi = ds_col_text(), out;
    CGFloat r = clamp01(in.r), g = clamp01(in.g), b = clamp01(in.b);
    CGFloat mx = r > g ? (r > b ? r : b) : (g > b ? g : b);
    CGFloat mn = r < g ? (r < b ? r : b) : (g < b ? g : b);

    double L, A, B, Llo, Lhi, ign1, ign2;
    rgb_to_lab(in, &L, &A, &B);
    double inv = (100 - L) / 100;

    if (mx - mn < 1e-4) {
        /* Greys: interpolate between the palette endpoints so black lands
           exactly on the text colour and white exactly on the text background. */
        out.r = lo.r + (hi.r - lo.r) * inv;
        out.g = lo.g + (hi.g - lo.g) * inv;
        out.b = lo.b + (hi.b - lo.b) * inv;
        out.a = in.a;
        return out;
    }

    rgb_to_lab(lo, &Llo, &ign1, &ign2);
    rgb_to_lab(hi, &Lhi, &ign1, &ign2);
    return lab_to_rgb(Llo + (Lhi - Llo) * inv, A, B, in.a);
}
