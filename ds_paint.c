#include <stdlib.h>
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
        "kCUIWidgetToolbarBaselineSeparator", "group", (void *)0 };
    static const char *control[] = {
        "bevelbuttoninset", "tab", (void *)0 };
    static const char *relight[] = { "pushbutton", "kCUIWidgetButtonRoundHelp", "popupbutton",
        "combobox", "segmentedbutton", "kCUIWidgetFrameColorWell", "kCUIWidgetButtonSegmentedSCurve",
        "kCUIWidgetButtonComboBoxTextured", "kCUIWidgetButtonPopUpTextured",
        "kCUIWidgetButtonPopDownTextured", "kCUIWidgetButtonSegmentedTextured", "checkbox", "radiobutton",
        "slider", "kCUIWidgetButtonPushTextured", (void *)0 };
    static const char *field[] = {
        "textfieldround", "well", (void *)0 };   /* buttonsearchfieldfind: native glyph */
    for (const char **p = surface; *p; ++p) if (strcmp(widget, *p) == 0) return DS_TREAT_SURFACE;
    for (const char **p = control; *p; ++p) if (strcmp(widget, *p) == 0) return DS_TREAT_CONTROL;
    for (const char **p = field;   *p; ++p) if (strcmp(widget, *p) == 0) return DS_TREAT_FIELD;
    if (strcmp(widget, "listheader") == 0) return DS_TREAT_HEADER;
    if (strcmp(widget, "textfield") == 0) return DS_TREAT_TEXTFIELD;
    for (const char **p = relight; *p; ++p) if (strcmp(widget, *p) == 0) return DS_TREAT_RELIGHT;
    if (strcmp(widget, "kCUIWidgetScrollBarTrackCorner") == 0) return DS_TREAT_CORNER;
    if (strcmp(widget, "gradient") == 0) return DS_TREAT_SELECTION;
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
    /* a draw for the window's shape alone (its mask: a content border's
       rounded bottom corners), with the whole window as its frame: nothing
       is painted (a fill there covered Dictionary's title, toolbar and scope
       bar, launched dark, until anything redrew them) */
    if (options && CFDictionaryGetValue(options, CFSTR("kCUIMaskOnlyKey")) == kCFBooleanTrue) return;
    CGContextSaveGState(ctx);
    switch (t) {
        case DS_TREAT_SURFACE: ds_fill(ctx, frame, ds_col_window()); break;
        case DS_TREAT_CONTROL: ds_fill_border(ctx, frame, ds_col_control(), ds_col_border()); break;
        case DS_TREAT_FIELD:   ds_fill_border(ctx, frame, ds_col_well(),    ds_col_border()); break;
        case DS_TREAT_HEADER:  ds_fill_border(ctx, frame, ds_col_field(),   ds_col_border()); break;
        case DS_TREAT_TEXTFIELD: ds_fill_border(ctx, frame, ds_col_window(), ds_col_border()); break;
        case DS_TREAT_CORNER:  ds_fill(ctx, frame, ds_col_scroll_corner()); break;
        default: break;
    }
    CGContextRestoreGState(ctx);
}

/* Native Dark Mode (Mojave): a push button's face is 25% white over the
   window (0.396 over 0.196), as are pop-ups', combo boxes' and segments';
   its help glyph is light. Grey lightness L maps 1 -> FACE (the face),
   with 10.9's light outline staying near it, and dark (a glyph) -> GLYPH. */
/* selected: a selected segment, which Mojave draws grey in a window that is
   not key (0.600 on a 0.196 window, half white over it): its colour dropped. */
/* Mojave's other faces, white over the window the same way: a checkbox's or
   radio button's box 21% (0.369), checked or not; a colour well's frame 10%
   (0.278); a textured combo box's field 8% (0.259); a slider's groove 14%
   (System Preferences' Sound pane). */
/* pressed: a textured square button held down (Calculator's keys), 40%:
   its art's own press (0.85 -> 0.70) through the face rule moves it 0.03;
   this is light's step, 0.15. */
static double face_alpha(const char *widget, int selected, int mark, int pressed) {
    if (mark) return 0.21;
    if (pressed && strcmp(widget, "kCUIWidgetButtonPushTextured") == 0) return 0.40;
    if (strcmp(widget, "kCUIWidgetFrameColorWell") == 0) return 0.10;
    if (strcmp(widget, "kCUIWidgetButtonComboBoxTextured") == 0) return 0.08;
    if (strcmp(widget, "slider") == 0) return 0.14;   /* a slider's groove: 0.33 over 0.22 */
    return selected ? 0.5 : 0.25;
}
/* selected (not a mark): a selected segment's artwork has no glyph in it
   (its label is drawn apart), and a textured one's is a dark translucent
   face, which the drop-shadow rule below would erase: every pixel of it is
   the selected face. */
/* mark: a checkbox's or radio button's. Its dark-grey core (about 0.2 at
   10.9's 2x), like a pop-up's arrows' (about 0.25), maps to the full glyph,
   native's near-white, not only pure black. */
/* Textured controls' artwork (pop-ups, S-curve segments) is a translucent
   face, white at 32%, over the textured window's gradient: relit as it is, the
   window shows through and the face comes out barely over it. Where the
   face's most common alpha is well short of opaque, its alpha is scaled up by
   that much: covered like an opaque face, its edges in proportion. */
static double face_cover(const unsigned char *px, size_t n, double knee) {
    size_t count[256] = { 0 };
    for (size_t i = 0; i < n; i++, px += 4) {
        if (px[3] < 3) continue;
        if (knee < 0 || (px[0] + px[1] + px[2]) / 3.0 / px[3] >= knee) count[px[3]]++;
    }
    int mode = 0;
    for (int k = 1; k < 256; k++) if (count[k] > count[mode]) mode = k;
    double a = mode / 255.0;
    return count[mode] && a > 0.05 && a < 0.7 ? 1 / a : 1;
}
/* A combo box's artwork is its field and its button in one: the field pure
   white, the button a grey gradient under it. The field is the well (Mojave's
   0.235, as a search field's), where the cell's own background, drawn inside
   it, does not reach. well < 0: no field. */
/* glyphless: artwork with no glyph in it, only a face and its outline (a
   textured square button, Calculator's keys: its title and image are drawn
   apart). Its outline is a dark grey at full alpha (L 0.3-0.4), which the
   glyph rule would turn into a bright ring: here it is outline, a little
   lighter than the face. */
/* ramp: textured rounded art (a button, a pop-up, a pull-down) is white
   whose alpha ramps from 0.02 at one edge to 0.79 at the other; Mojave's
   face is flat. Each row's face alpha is scaled by that row's most common
   (the interior's: the rounded ends' rims are stronger), so the face comes
   out opaque top to bottom and the ends' edges keep their proportion. Only
   between the art's dark outlines: the white emboss line outside them stays
   as faint as it was. */
static int outline_row(const unsigned char *px, size_t w, size_t y) {
    size_t dark = 0;
    for (size_t x = 0; x < w; x++) {
        const unsigned char *q = px + (y * w + x) * 4;
        if (q[3] >= 51 && (q[0] + q[1] + q[2]) / 3.0 / q[3] < 0.35) dark++;
    }
    return dark * 2 > w;
}
static void row_cover(const unsigned char *px, size_t w, size_t h, double knee, double *rc) {
    size_t first = 0, last = h ? h - 1 : 0, found = h;
    for (size_t y = 0; y < h; y++) if (outline_row(px, w, y)) { found = y; break; }
    if (found < h) {
        size_t end = found;
        for (size_t y = h; y-- > 0; ) if (outline_row(px, w, y)) { end = y; break; }
        if (end > found + 1) first = found, last = end;   /* both outlines */
        else if (found < h / 2) first = found;            /* one, on its own side */
        else last = found;
    }
    for (size_t y = 0; y < h; y++) {
        if (y < first || y > last) { rc[y] = 1; continue; }
        size_t count[256] = { 0 };
        for (size_t x = 0; x < w; x++) {
            const unsigned char *q = px + (y * w + x) * 4;
            if (q[3] >= 1 && (q[0] + q[1] + q[2]) / 3.0 / q[3] >= knee) count[q[3]]++;
        }
        int mode = 0;
        for (int k = 1; k < 256; k++) if (count[k] > count[mode]) mode = k;
        rc[y] = count[mode] && mode ? 255.0 / mode : 1;
    }
}
static void relight_pixels(unsigned char *px, size_t w, size_t h, double alpha, double well, int selected, int mark, int glyphless, int ramp) {
    const size_t n = w * h;
    const double face = ds_col_window().r + alpha * (1 - ds_col_window().r),
                 glyph = mark ? 0.92 : 0.85, knee = 0.5, full = 0.25;
    const int flat = selected && !mark;
    double *rc = ramp && !flat ? malloc(h * sizeof *rc) : 0;
    if (rc) row_cover(px, w, h, knee, rc);
    const double global = face_cover(px, n, flat ? -1 : knee);
    for (size_t i = 0; i < n; i++, px += 4) {
        double a = px[3] / 255.0, cover = rc ? rc[i / w] : global;
        if (a < 0.01) continue;
        double r = px[0] / 255.0 / a, g = px[1] / 255.0 / a, b = px[2] / 255.0 / a;   /* unpremultiply */
        double mx = r > g ? (r > b ? r : b) : (g > b ? g : b), mn = r < g ? (r < b ? r : b) : (g < b ? g : b);
        if (mx - mn > 0.15 && !selected) continue;                  /* coloured: the default button's blue */
        double L = (r + g + b) / 3;
        if (flat) {   /* a selected segment: all face */
            if (cover > 1) { a = a * cover > 1 ? 1 : a * cover; px[3] = (unsigned char)(a * 255 + 0.5); }
            px[0] = px[1] = px[2] = (unsigned char)(face * a * 255 + 0.5);
            continue;
        }
        if (L < 0.35 && a < 0.7) { px[0] = px[1] = px[2] = px[3] = 0; continue; }   /* 10.9's drop shadow */
        double o = well >= 0 && L >= 0.995 ? well                   /* a combo box's field */
                 : L >= knee || glyphless ? face + (1 - L) * 0.2     /* face and outline */
                             : face + 0.1 + (L <= full ? 1 : (knee - L) / (knee - full)) * (glyph - face - 0.1);   /* glyph */
        if (L >= knee && cover > 1) { a = a * cover > 1 ? 1 : a * cover; px[3] = (unsigned char)(a * 255 + 0.5); }
        unsigned char v = (unsigned char)(o * a * 255 + 0.5);
        px[0] = px[1] = px[2] = v;
    }
    free(rc);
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

/* A window's close, minimise and zoom buttons where they are colourless (a
   window that is not key, a disabled zoom): 10.9's are glossy near-white
   balls (0.93), Mojave's flat grey dots, white at 15% over the bar (0.312 on
   0.180, TextEdit's back window). Coloured art (a key window's red, yellow
   and green, a hovered glyph) is drawn as it is. */
static int is_traffic_light(const char *w) {
    return strcmp(w, "titlebarclose") == 0 || strcmp(w, "titlebarcollapse") == 0 || strcmp(w, "titlebarzoom") == 0;
}
static int flatten_grey_button(unsigned char *px, size_t n) {
    size_t opaque = 0, coloured = 0;
    unsigned char *p = px;
    for (size_t i = 0; i < n; i++, p += 4) {
        if (p[3] < 26) continue;
        opaque++;
        int mx = p[0] > p[1] ? (p[0] > p[2] ? p[0] : p[2]) : (p[1] > p[2] ? p[1] : p[2]),
            mn = p[0] < p[1] ? (p[0] < p[2] ? p[0] : p[2]) : (p[1] < p[2] ? p[1] : p[2]);
        if ((mx - mn) / (double)p[3] > 0.15) coloured++;
    }
    if (!opaque || coloured * 50 > opaque) return 0;   /* over 2% coloured: a live button */
    const double face = ds_col_window().r + 0.15 * (1 - ds_col_window().r);
    for (size_t i = 0; i < n; i++, px += 4)
        px[0] = px[1] = px[2] = (unsigned char)(face * px[3] + 0.5);
    return 1;
}

/* A source list's selection (CoreUI's "gradient", 10.9's blue bar): blue in
   a focused list (0.25 0.56 0.84), blue-grey in one that is not (0.64 0.70
   0.84). Painted as a plain table's selection resolves dark (ds_syscolor):
   Mojave's selection blue focused, the control grey not; the window colour
   it had before hid it (VoiceOver Utility's panes). Focused: its opaque
   pixels' mean chroma over 0.35. */
static int saturated(const unsigned char *p, size_t n) {
    double sum = 0; size_t opaque = 0;
    for (size_t i = 0; i < n; i++, p += 4) {
        if (p[3] < 128) continue;
        int mx = p[0] > p[1] ? (p[0] > p[2] ? p[0] : p[2]) : (p[1] > p[2] ? p[1] : p[2]),
            mn = p[0] < p[1] ? (p[0] < p[2] ? p[0] : p[2]) : (p[1] < p[2] ? p[1] : p[2]);
        sum += (mx - mn) / (double)p[3]; opaque++;
    }
    return opaque && sum / opaque > 0.35;
}

int ds_paint_relight(ds_cuidraw_fn real, void *renderer, CGRect frame, CGContextRef ctx,
                     CFDictionaryRef options, CFDictionaryRef *result, int *status) {
    if (!real || !ctx || !g_ds_active) return 0;
    char widget[128];
    if (!ds_widget_name(options, widget, sizeof widget)) return 0;
    if (is_traffic_light(widget)) {
        CGRect dr; CGAffineTransform t;
        CGContextRef off = offscreen_for(ctx, frame, &dr, &t);
        if (!off) return 0;
        int st = real(renderer, frame, off, options, result);
        flatten_grey_button((unsigned char *)CGBitmapContextGetData(off), (size_t)dr.size.width * (size_t)dr.size.height);
        CGImageRef img = CGBitmapContextCreateImage(off);
        CGContextRelease(off);
        if (status) *status = st;
        if (!img) return 1;
        CGContextSaveGState(ctx);
        CGContextConcatCTM(ctx, CGAffineTransformInvert(t));
        CGContextDrawImage(ctx, dr, img);
        CGContextRestoreGState(ctx);
        CGImageRelease(img);
        return 1;
    }
    if (ds_treatment_for_widget(widget) == DS_TREAT_SELECTION) {
        CGRect dr; CGAffineTransform t;
        CGContextRef off = offscreen_for(ctx, frame, &dr, &t);
        if (!off) return 0;
        int st = real(renderer, frame, off, options, result);
        int sat = saturated((unsigned char *)CGBitmapContextGetData(off), (size_t)dr.size.width * (size_t)dr.size.height);
        CGContextRelease(off);
        if (status) *status = st;
        CGContextSaveGState(ctx);
        ds_fill(ctx, frame, sat ? ds_col_selection() : ds_col_control());
        CGContextRestoreGState(ctx);
        return 1;
    }
    if (ds_treatment_for_widget(widget) != DS_TREAT_RELIGHT) return 0;
    CGRect dr; CGAffineTransform t;
    CGContextRef off = offscreen_for(ctx, frame, &dr, &t);
    if (!off) return 0;
    int st = real(renderer, frame, off, options, result);
    int selected = 0, mark = strcmp(widget, "checkbox") == 0 || strcmp(widget, "radiobutton") == 0;
    if (strcmp(widget, "segmentedbutton") == 0 || strcmp(widget, "kCUIWidgetButtonSegmentedSCurve") == 0
        || strcmp(widget, "kCUIWidgetButtonSegmentedTextured") == 0 || mark) {   /* a selected segment, a checked box */
        CFNumberRef v = (CFNumberRef)CFDictionaryGetValue(options, CFSTR("value"));
        long on = 0;
        if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue(v, kCFNumberLongType, &on);
        selected = on != 0;
    }
    char state[32] = "";
    CFStringRef sv = (CFStringRef)CFDictionaryGetValue(options, CFSTR("state"));
    if (sv && CFGetTypeID(sv) == CFStringGetTypeID()) CFStringGetCString(sv, state, sizeof state, kCFStringEncodingUTF8);
    int ramp = strcmp(widget, "kCUIWidgetButtonSegmentedSCurve") == 0 || strcmp(widget, "kCUIWidgetButtonPopUpTextured") == 0
               || strcmp(widget, "kCUIWidgetButtonPopDownTextured") == 0;
    relight_pixels((unsigned char *)CGBitmapContextGetData(off), (size_t)dr.size.width, (size_t)dr.size.height,
                   face_alpha(widget, selected, mark, strcmp(state, "pressed") == 0), strcmp(widget, "combobox") == 0 ? ds_col_well().r : -1, selected, mark,
                   strcmp(widget, "kCUIWidgetButtonPushTextured") == 0, ramp);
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
