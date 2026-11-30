#include "ds_paint.h"
#include "ds_palette.h"
#include "ds_coverage.h"
#include <string.h>
#include <objc/runtime.h>
#include <objc/message.h>

static int g_ds_active = 0;
void ds_set_active(int a) { g_ds_active = a; }
int  ds_is_active(void)   { return g_ds_active; }

ds_treatment_t ds_treatment_for_widget(const char *widget) {
    if (!widget) return DS_TREAT_PASS;
    static const char *surface[] = {
        "kCUIWidgetWindowFrame", "kCUIWidgetWindowBottomBar", "tabpane",
        "kCUIWidgetToolbarBaselineSeparator", "gradient", "group", (void *)0 };
    static const char *control[] = {
        "bevelbuttoninset", "tab", (void *)0 };
    static const char *relight[] = { "pushbutton", "kCUIWidgetButtonRoundHelp", "popupbutton",
        "combobox", "segmentedbutton", "kCUIWidgetFrameColorWell", "kCUIWidgetButtonSegmentedSCurve",
        "kCUIWidgetButtonComboBoxTextured", "kCUIWidgetButtonPopUpTextured",
        "kCUIWidgetButtonPopDownTextured", "checkbox", "radiobutton", (void *)0 };
    static const char *field[] = {
        "textfieldround", "textfield", "well", "listheader", (void *)0 };   /* buttonsearchfieldfind: native glyph */
    for (const char **p = surface; *p; ++p) if (strcmp(widget, *p) == 0) return DS_TREAT_SURFACE;
    for (const char **p = control; *p; ++p) if (strcmp(widget, *p) == 0) return DS_TREAT_CONTROL;
    for (const char **p = field;   *p; ++p) if (strcmp(widget, *p) == 0) return DS_TREAT_FIELD;
    for (const char **p = relight; *p; ++p) if (strcmp(widget, *p) == 0) return DS_TREAT_RELIGHT;
    if (strcmp(widget, "kCUIWidgetScrollBarTrackCorner") == 0) return DS_TREAT_CORNER;
    return DS_TREAT_PASS;
}

static int ds_widget_name(CFDictionaryRef options, char *buf, size_t n) {
    if (!options) return 0;
    CFStringRef w = (CFStringRef)CFDictionaryGetValue(options, CFSTR("widget"));
    if (!w || CFGetTypeID(w) != CFStringGetTypeID()) return 0;
    return CFStringGetCString(w, buf, n, kCFStringEncodingUTF8) ? 1 : 0;
}

static void ds_fill(CGContextRef ctx, CGRect r, ds_rgba c) {
    CGContextSetRGBFillColor(ctx, c.r, c.g, c.b, c.a);
    CGContextFillRect(ctx, r);
}

static void ds_fill_border(CGContextRef ctx, CGRect r, ds_rgba fill, ds_rgba border) {
    ds_fill(ctx, r, fill);
    CGContextSetRGBStrokeColor(ctx, border.r, border.g, border.b, border.a);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextStrokeRect(ctx, CGRectInset(r, 0.5, 0.5));
}

void ds_paint_widget(CFDictionaryRef options, CGContextRef ctx, CGRect frame) {
    if (!ctx) return;
    if (!g_ds_active && !ds_coverage_active()) return;   /* shipping default: no per-draw work */
    char widget[128];
    int have = ds_widget_name(options, widget, sizeof widget);
    if (ds_coverage_active() && have) {
        ds_treatment_t tc = ds_treatment_for_widget(widget);
        ds_coverage_cuidraw(widget, tc != DS_TREAT_PASS);
    }
    if (!g_ds_active) return;   /* light mode: leave the native CUIDraw result */
    if (!have) return;
    ds_treatment_t t = ds_treatment_for_widget(widget);
    if (t == DS_TREAT_PASS) return;
    /* a textured window's frame again, once its title and content are drawn
       over the background: only the edges, which a fill would paint over */
    if (options && CFDictionaryGetValue(options, CFSTR("borders only")) == kCFBooleanTrue) return;
    CGContextSaveGState(ctx);
    switch (t) {
        case DS_TREAT_SURFACE: ds_fill(ctx, frame, ds_col_window()); break;
        case DS_TREAT_CONTROL: ds_fill_border(ctx, frame, ds_col_control(), ds_col_border()); break;
        case DS_TREAT_FIELD:   ds_fill_border(ctx, frame, ds_col_field(),   ds_col_border()); break;
        case DS_TREAT_CORNER:  ds_fill(ctx, frame, ds_col_scroll_corner()); break;
        default: break;
    }
    CGContextRestoreGState(ctx);
}

/* Native Dark Mode (host DarkAqua): a push button's face is 7% white over the
   window; its help glyph is light. Grey lightness L maps 1 -> FACE (the face),
   with 10.9's light outline staying near it, and dark (a glyph) -> GLYPH. */
/* selected: a selected segment, which native draws grey (0.290 on a 0.118 bar):
   its colour dropped and the face lifted 0.1 above the unselected one. */
/* mark: a checkbox's or radio button's, whose dark-grey core (about 0.2 at
   10.9's 2x) maps to native's near-white mark, not only pure black. */
static void relight_pixels(unsigned char *px, size_t n, int selected, int mark) {
    const double face = ds_col_window().r + 0.07 * (1 - ds_col_window().r) + (selected ? 0.1 : 0),
                 glyph = mark ? 0.92 : 0.85, knee = 0.5, full = mark ? 0.25 : 0;
    for (size_t i = 0; i < n; i++, px += 4) {
        double a = px[3] / 255.0;
        if (a < 0.01) continue;
        double r = px[0] / 255.0 / a, g = px[1] / 255.0 / a, b = px[2] / 255.0 / a;   /* unpremultiply */
        double mx = r > g ? (r > b ? r : b) : (g > b ? g : b), mn = r < g ? (r < b ? r : b) : (g < b ? g : b);
        if (mx - mn > 0.15 && !selected) continue;                  /* coloured: the default button's blue */
        double L = (r + g + b) / 3;
        if (L < 0.35 && a < 0.7) { px[0] = px[1] = px[2] = px[3] = 0; continue; }   /* 10.9's drop shadow */
        double o = L >= knee ? face + (1 - L) * 0.2                  /* face and outline */
                             : face + 0.1 + (L <= full ? 1 : (knee - L) / (knee - full)) * (glyph - face - 0.1);   /* glyph */
        unsigned char v = (unsigned char)(o * a * 255 + 0.5);
        px[0] = px[1] = px[2] = v;
    }
}

/* An offscreen bitmap at the destination's device pixels, same orientation:
   draw with the returned context, then put the image back at *dr in device
   space. NULL if the frame is empty or absurdly large. */
static CGContextRef offscreen_for(CGContextRef ctx, CGRect frame, CGRect *dr, CGAffineTransform *t) {
    *t = CGContextGetUserSpaceToDeviceSpaceTransform(ctx);
    *dr = CGRectIntegral(CGRectApplyAffineTransform(frame, *t));
    size_t w = (size_t)dr->size.width, h = (size_t)dr->size.height;
    if (w == 0 || h == 0 || w > 4096 || h > 4096) return NULL;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef off = CGBitmapContextCreate(0, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!off) return NULL;
    CGContextTranslateCTM(off, -dr->origin.x, -dr->origin.y);
    CGContextConcatCTM(off, *t);
    return off;
}

/* Coverage on: save this widget's untreated artwork once (ds_coverage_widget_art). */
static void record_art(ds_cuidraw_fn real, void *renderer, CGRect frame, CGContextRef ctx,
                       CFDictionaryRef options, const char *widget) {
    char state[64] = "normal";
    CFStringRef s = options ? (CFStringRef)CFDictionaryGetValue(options, CFSTR("state")) : NULL;
    if (s && CFGetTypeID(s) == CFStringGetTypeID()) CFStringGetCString(s, state, sizeof state, kCFStringEncodingUTF8);
    if (!ds_coverage_wants_art(widget, state)) return;
    CGRect dr; CGAffineTransform t;
    CGContextRef off = offscreen_for(ctx, frame, &dr, &t);
    if (!off) return;
    real(renderer, frame, off, options, NULL);
    CGImageRef img = CGBitmapContextCreateImage(off);
    CGContextRelease(off);
    ds_coverage_widget_art(widget, state, img);
    if (img) CGImageRelease(img);
}

int ds_paint_relight(ds_cuidraw_fn real, void *renderer, CGRect frame, CGContextRef ctx,
                     CFDictionaryRef options, CFDictionaryRef *result, int *status) {
    if (!real || !ctx || !g_ds_active) return 0;
    char widget[128];
    if (!ds_widget_name(options, widget, sizeof widget) || ds_treatment_for_widget(widget) != DS_TREAT_RELIGHT) return 0;
    CGRect dr; CGAffineTransform t;
    CGContextRef off = offscreen_for(ctx, frame, &dr, &t);
    if (!off) return 0;
    int st = real(renderer, frame, off, options, result);
    int selected = 0, mark = strcmp(widget, "checkbox") == 0 || strcmp(widget, "radiobutton") == 0;
    if (strcmp(widget, "segmentedbutton") == 0 || mark) {   /* a selected segment, a checked box */
        CFNumberRef v = (CFNumberRef)CFDictionaryGetValue(options, CFSTR("value"));
        long on = 0;
        if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue(v, kCFNumberLongType, &on);
        selected = on != 0;
    }
    relight_pixels((unsigned char *)CGBitmapContextGetData(off), (size_t)dr.size.width * (size_t)dr.size.height, selected, mark);
    CGImageRef img = CGBitmapContextCreateImage(off);
    CGContextRelease(off);
    if (status) *status = st;
    if (!img) return 1;   /* drawn offscreen already: don't draw it twice */
    /* back in device space, where the image's rows are where they were drawn */
    CGContextSaveGState(ctx);
    CGContextConcatCTM(ctx, CGAffineTransformInvert(t));
    CGContextDrawImage(ctx, dr, img);
    CGContextRestoreGState(ctx);
    CGImageRelease(img);
    return 1;
}

int ds_paint_cuidraw(ds_cuidraw_fn real, void *renderer, CGRect frame, CGContextRef ctx,
                     CFDictionaryRef options, CFDictionaryRef *result) {
    int st = 0;
    if (real && ctx && ds_coverage_active()) {
        char widget[128];
        if (ds_widget_name(options, widget, sizeof widget)) record_art(real, renderer, frame, ctx, options, widget);
    }
    if (ds_paint_relight(real, renderer, frame, ctx, options, result, &st)) return st;
    if (real) st = real(renderer, frame, ctx, options, result);
    ds_paint_widget(options, ctx, frame);
    return st;
}

int ds_window_drawable(void *window) {
    id w = (id)window;
    if (!w || !((signed char (*)(id, SEL))objc_msgSend)(w, sel_registerName("isVisible"))) return 0;
    return ((id (*)(id, SEL))objc_msgSend)(w, sel_registerName("graphicsContext")) != (id)0;
}
