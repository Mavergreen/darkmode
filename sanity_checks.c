#include "ds_core.h"
#include "ds_paint.h"
#include "ds_palette.h"
#include "ds_remap.h"
#include "ds_coverage.h"
#include "ds_role.h"
#include <pthread.h>
#include <unistd.h>
#include <math.h>
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* coverage artwork recorded from many threads at once (apps draw off the
   main thread): each widget+state saved once, never more than the table holds */
static CGImageRef g_px;
static void *art_hammer(void *arg) {
    (void)arg; char w[32];
    for (int round = 0; round < 3; round++)
        for (int i = 0; i < 300; i++) { snprintf(w, sizeof w, "w%03d", i); ds_coverage_widget_art(w, "normal", g_px); }
    return NULL;
}
static int coverage_art_threads(void) {
    char dir[] = "/tmp/dmsanity.XXXXXX", log[200], cmd[300];
    if (!mkdtemp(dir)) return 0;
    setenv("TMPDIR", dir, 1);
    snprintf(log, sizeof log, "%s/cov.log", dir);
    ds_coverage_open(log);
    unsigned char px[4] = { 0, 0, 0, 255 };
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef bc = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
    g_px = CGBitmapContextCreateImage(bc);
    pthread_t t[8];
    for (int i = 0; i < 8; i++) pthread_create(&t[i], NULL, art_hammer, NULL);
    for (int i = 0; i < 8; i++) pthread_join(t[i], NULL);
    snprintf(cmd, sizeof cmd, "n=$(grep -c '^WIDGETART' %s/cov.log); u=$(grep '^WIDGETART' %s/cov.log | sort -u | wc -l);"
             " ls %s/dm-widgets | wc -l | tr -d ' ' > %s/files; [ $n -eq 256 ] && [ $u -eq 256 ]", dir, dir, dir, dir);
    int ok = system(cmd) == 0 && !ds_coverage_wants_art("w299", "normal") && !ds_coverage_wants_art("fresh", "normal");
    if (!ok) { snprintf(cmd, sizeof cmd, "echo coverage art: $(grep -c ^WIDGETART %s/cov.log) records, $(grep ^WIDGETART %s/cov.log | sort -u | wc -l) unique", dir, dir); system(cmd); }
    snprintf(cmd, sizeof cmd, "rm -rf %s", dir); system(cmd);
    CGImageRelease(g_px); CGContextRelease(bc); CGColorSpaceRelease(cs);
    return ok;
}

static int near(CGFloat a, CGFloat b, CGFloat tol) { return fabs(a - b) < tol; }

/* stands in for CoreUI's CUIDraw: a status callers rely on (HIToolbox's menu bar) */
static int g_real_calls;
static int fake_cuidraw(void *r, CGRect f, CGContextRef c, CFDictionaryRef o, CFDictionaryRef *res) {
    (void)r; (void)f; (void)c; (void)o; (void)res; g_real_calls++; return 0x5eed;
}
static int cuidraw_status(const char *widget, int active) {
    CFStringRef k[] = { CFSTR("widget") };
    CFStringRef w = CFStringCreateWithCString(NULL, widget, kCFStringEncodingUTF8);
    CFDictionaryRef o = CFDictionaryCreate(NULL, (const void **)k, (const void **)&w, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, 40, 30, 8, 160, cs, kCGImageAlphaPremultipliedLast);
    ds_set_active(active);
    int st = ds_paint_cuidraw(fake_cuidraw, NULL, CGRectMake(2, 2, 30, 22), c, o, NULL);
    ds_set_active(0);
    CGContextRelease(c); CGColorSpaceRelease(cs); CFRelease(o); CFRelease(w);
    return st;
}

/* a textured square button's artwork: a grey face (normal 0.85, pressed
   0.70, 10.9's), opaque, with a dark grey outline (0.35) round it; relit,
   the face's lightness at the middle and the outline's at the edge */
static double g_face_grey;
static int fake_textured(void *r, CGRect f, CGContextRef c, CFDictionaryRef o, CFDictionaryRef *res) {
    (void)r; (void)o; (void)res;
    CGContextSetRGBFillColor(c, 0.35, 0.35, 0.35, 1); CGContextFillRect(c, f);
    CGContextSetRGBFillColor(c, g_face_grey, g_face_grey, g_face_grey, 1); CGContextFillRect(c, CGRectInset(f, 2, 2));
    return 0;
}
static void relit_textured(const char *state, double grey, double *face, double *edge) {
    CFStringRef k[] = { CFSTR("widget"), CFSTR("state") };
    CFStringRef st = CFStringCreateWithCString(NULL, state, kCFStringEncodingUTF8);
    const void *v[] = { CFSTR("kCUIWidgetButtonPushTextured"), st };
    CFDictionaryRef o = CFDictionaryCreate(NULL, (const void **)k, v, 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    unsigned char px[40 * 30 * 4] = { 0 };
    CGContextRef c = CGBitmapContextCreate(px, 40, 30, 8, 160, cs, kCGImageAlphaPremultipliedLast);
    g_face_grey = grey;
    ds_set_active(1);
    ds_paint_cuidraw(fake_textured, NULL, CGRectMake(0, 0, 40, 30), c, o, NULL);
    ds_set_active(0);
    *face = px[(15 * 40 + 20) * 4] / 255.0; *edge = px[(15 * 40 + 0) * 4] / 255.0;
    CGContextRelease(c); CGColorSpaceRelease(cs); CFRelease(o); CFRelease(st);
}

/* a window button's artwork: a disc, near-white (a window that is not key)
   or red (a key window's close); relit, the disc's middle */
static double g_disc[3];
static int fake_disc(void *r, CGRect f, CGContextRef c, CFDictionaryRef o, CFDictionaryRef *res) {
    (void)r; (void)o; (void)res;
    CGContextSetRGBFillColor(c, g_disc[0], g_disc[1], g_disc[2], 1); CGContextFillEllipseInRect(c, f);
    return 0;
}
static void relit_disc(double r, double g, double b, double out[3]) {
    CFStringRef k[] = { CFSTR("widget") };
    const void *v[] = { CFSTR("titlebarclose") };
    CFDictionaryRef o = CFDictionaryCreate(NULL, (const void **)k, v, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    unsigned char px[14 * 14 * 4] = { 0 };
    CGContextRef c = CGBitmapContextCreate(px, 14, 14, 8, 56, cs, kCGImageAlphaPremultipliedLast);
    g_disc[0] = r; g_disc[1] = g; g_disc[2] = b;
    ds_set_active(1);
    ds_paint_cuidraw(fake_disc, NULL, CGRectMake(0, 0, 14, 14), c, o, NULL);
    ds_set_active(0);
    for (int i = 0; i < 3; i++) out[i] = px[(7 * 14 + 7) * 4 + i] / 255.0;
    CGContextRelease(c); CGColorSpaceRelease(cs); CFRelease(o);
}

/* a source list's selection (CoreUI's "gradient"): a gradient bar, blue in a
   focused list (0.25 0.56 0.84, VoiceOver Utility's panes) or blue-grey
   where the list is not focused (0.64 0.70 0.84, Safari's Open panel);
   painted, the bar's middle */
static int fake_gradient(void *r, CGRect f, CGContextRef c, CFDictionaryRef o, CFDictionaryRef *res) {
    (void)r; (void)o; (void)res;
    CGContextSetRGBFillColor(c, g_disc[0], g_disc[1], g_disc[2], 1); CGContextFillRect(c, f);
    return 0;
}
static void painted_gradient(int active, double r, double g, double b, double out[3]) {
    CFStringRef k[] = { CFSTR("widget") };
    const void *v[] = { CFSTR("gradient") };
    CFDictionaryRef o = CFDictionaryCreate(NULL, (const void **)k, v, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    unsigned char px[60 * 20 * 4] = { 0 };
    CGContextRef c = CGBitmapContextCreate(px, 60, 20, 8, 240, cs, kCGImageAlphaPremultipliedLast);
    g_disc[0] = r; g_disc[1] = g; g_disc[2] = b;
    ds_set_active(active);
    ds_paint_cuidraw(fake_gradient, NULL, CGRectMake(0, 0, 60, 20), c, o, NULL);
    ds_set_active(0);
    for (int i = 0; i < 3; i++) out[i] = px[(10 * 60 + 30) * 4 + i] / 255.0;
    CGContextRelease(c); CGColorSpaceRelease(cs); CFRelease(o);
}

/* A textured window's frame: CoreUI draws its background first, then, once
   the title and content are drawn over it, again with "borders only". What
   the window drew in between stays: the red middle pixel's red, after. */
static double red_after_frame(int borders_only) {
    CFStringRef k[] = { CFSTR("widget"), CFSTR("windowtype"), CFSTR("borders only") };
    const void *v[] = { CFSTR("kCUIWidgetWindowFrame"), CFSTR("kCUIWindowTypeTextured"), kCFBooleanTrue };
    CFDictionaryRef o = CFDictionaryCreate(NULL, (const void **)k, v, borders_only ? 3 : 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    unsigned char px[40 * 30 * 4];
    CGContextRef c = CGBitmapContextCreate(px, 40, 30, 8, 160, cs, kCGImageAlphaPremultipliedLast);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1); CGContextFillRect(c, CGRectMake(0, 0, 40, 30));
    ds_set_active(1);
    ds_paint_cuidraw(fake_cuidraw, NULL, CGRectMake(0, 0, 40, 30), c, o, NULL);
    ds_set_active(0);
    double r = px[(15 * 40 + 20) * 4] / 255.0;
    CGContextRelease(c); CGColorSpaceRelease(cs); CFRelease(o);
    return r;
}

/* a content border's draw for the window's mask alone (kCUIMaskOnlyKey),
   with the whole window as its frame: what the window drew stays */
static double red_after_mask(void) {
    CFStringRef k[] = { CFSTR("widget"), CFSTR("kCUIMaskOnlyKey") };
    const void *v[] = { CFSTR("kCUIWidgetWindowBottomBar"), kCFBooleanTrue };
    CFDictionaryRef o = CFDictionaryCreate(NULL, (const void **)k, v, 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    unsigned char px[40 * 30 * 4];
    CGContextRef c = CGBitmapContextCreate(px, 40, 30, 8, 160, cs, kCGImageAlphaPremultipliedLast);
    CGContextSetRGBFillColor(c, 1, 0, 0, 1); CGContextFillRect(c, CGRectMake(0, 0, 40, 30));
    ds_set_active(1);
    ds_paint_cuidraw(fake_cuidraw, NULL, CGRectMake(0, 0, 40, 30), c, o, NULL);
    ds_set_active(0);
    double r = px[(15 * 40 + 20) * 4] / 255.0;
    CGContextRelease(c); CGColorSpaceRelease(cs); CFRelease(o);
    return r;
}

int main(void) {
    /* mode parsing (one free line) */
    setenv("DARKSPIKE_MODE", "paint", 1); assert(ds_mode_from_env() == DS_MODE_PAINT);
    unsetenv("DARKSPIKE_MODE");           assert(ds_mode_from_env() == DS_MODE_LOG);

    /* serializer: stays one line, carries rect + dict contents */
    CFStringRef k[] = { CFSTR("widget"), CFSTR("state") };
    CFStringRef v[] = { CFSTR("kCUIWidgetWindowFrame"), CFSTR("normal") };
    CFDictionaryRef d = CFDictionaryCreate(NULL, (const void**)k, (const void**)v, 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    char *s = ds_serialize_options(d, CGRectMake(1,2,3,4));
    assert(s && strstr(s, "kCUIWidgetWindowFrame") && strstr(s, "widget"));
    assert(strstr(s, "rect=[1.0 2.0 3.0 4.0]") && !strchr(s, '\n'));
    free(s); CFRelease(d);

    /* wash blend math: black@0.55 over opaque white ~= 114 */
    size_t w=4,h=4; unsigned char *px=calloc(w*h,4);
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(px,w,h,8,w*4,cs,kCGImageAlphaPremultipliedLast);
    CGContextSetRGBFillColor(ctx,1,1,1,1); CGContextFillRect(ctx,CGRectMake(0,0,w,h));
    ds_paint_wash(ctx, CGRectMake(0,0,2,2));            /* CG bottom-left quadrant */
    /* buffer row 0 = TOP; CG origin = bottom-left, so CG(0,0) maps to LAST rows */
    unsigned char in  = px[((h-1)*w + 0)*4];            /* inside wash  */
    unsigned char out = px[(0*w + (w-1))*4];            /* outside wash */
    assert(in >= 100 && in <= 125);
    assert(out == 255);
    CGContextRelease(ctx); CGColorSpaceRelease(cs); free(px);

    /* widget -> treatment mapping */
    assert(ds_treatment_for_widget("kCUIWidgetWindowFrame") == DS_TREAT_SURFACE);
    assert(ds_treatment_for_widget("kCUIWidgetWindowBottomBar") == DS_TREAT_SURFACE);
    assert(ds_treatment_for_widget("tabpane") == DS_TREAT_SURFACE);
    /* push and help buttons keep CoreUI's shape and glyph, lightness mapped */
    assert(ds_treatment_for_widget("pushbutton") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("kCUIWidgetButtonRoundHelp") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("popupbutton") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("combobox") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("segmentedbutton") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("kCUIWidgetFrameColorWell") == DS_TREAT_RELIGHT);
    /* the textured variants TextEdit's format bar draws */
    assert(ds_treatment_for_widget("kCUIWidgetButtonSegmentedSCurve") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("kCUIWidgetButtonComboBoxTextured") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("kCUIWidgetButtonPopUpTextured") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("kCUIWidgetButtonPopDownTextured") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("tab") == DS_TREAT_CONTROL);
    assert(ds_treatment_for_widget("textfieldround") == DS_TREAT_FIELD);
    /* the search field magnifier is a glyph: native look, never a painted box */
    assert(ds_treatment_for_widget("buttonsearchfieldfind") == DS_TREAT_PASS);
    /* table header bar: dark with thin dividers, as native (one widget per column) */
    assert(ds_treatment_for_widget("listheader") == DS_TREAT_HEADER);
    assert(ds_treatment_for_widget("textfield") == DS_TREAT_TEXTFIELD);
    assert(ds_treatment_for_widget("well") == DS_TREAT_FIELD);
    /* checkboxes and radio buttons: a face a step above the window, a light mark */
    assert(ds_treatment_for_widget("checkbox") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("slider") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("kCUIWidgetButtonSegmentedTextured") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("kCUIWidgetScrollBarTrackCorner") == DS_TREAT_CORNER);
    assert(ds_treatment_for_widget("gradient") == DS_TREAT_SELECTION);   /* a source list's selection */
    assert(ds_treatment_for_widget("radiobutton") == DS_TREAT_RELIGHT);
    assert(ds_treatment_for_widget("splitter") == DS_TREAT_PASS);
    assert(ds_treatment_for_widget(NULL) == DS_TREAT_PASS);

    /* palette sanity: dark surfaces, light text, opaque */
    ds_rgba win = ds_col_window(), txt = ds_col_text();
    assert(win.r < 0.30f && win.g < 0.30f && win.b < 0.30f && win.a == 1.0f);
    assert(txt.r > 0.70f && txt.g > 0.70f && txt.b > 0.70f);

    /* adaptive remap: white page -> dark text background */
    { ds_rgba w = {1,1,1,1}, o = ds_adaptive_remap(w);
      assert(near(o.r,0.118,0.01) && near(o.g,0.118,0.01) && near(o.b,0.118,0.01) && o.a == 1.0f); }
    /* black text -> light text colour */
    { ds_rgba k = {0,0,0,1}, o = ds_adaptive_remap(k), t = ds_col_text();
      assert(near(o.r,t.r,0.01) && near(o.g,t.g,0.01) && near(o.b,t.b,0.02)); }
    /* pure red stays clearly red */
    { ds_rgba r = {1,0,0,1}, o = ds_adaptive_remap(r);
      assert(o.r > o.g + 0.3f && o.r > o.b + 0.3f); }
    /* dark red becomes lighter, hue kept */
    { ds_rgba r = {0.5f,0,0,1}, o = ds_adaptive_remap(r);
      assert(o.r > 0.6f && o.r > o.g && o.r > o.b); }
    /* perceptual: bright yellow (L* ~97) darkens to an olive, hue kept */
    { ds_rgba y = {1,1,0,1}, o = ds_adaptive_remap(y);
      assert((o.r + o.g + o.b) / 3 < 0.35f && o.r > o.b + 0.05f && o.g > o.b + 0.05f); }
    /* perceptual: saturated blue (L* ~32) gets lighter, stays blue */
    { ds_rgba bl = {0,0,1,1}, o = ds_adaptive_remap(bl);
      assert(o.b > 0.7f && o.b > o.r + 0.2f && o.b > o.g + 0.1f); }
    /* alpha kept */
    { ds_rgba k = {0,0,0,0.4f}, o = ds_adaptive_remap(k); assert(near(o.a,0.4,0.001)); }
    /* monotonic (inverting): dark grey remaps lighter than light grey */
    { ds_rgba d = {0.2f,0.2f,0.2f,1}, l = {0.8f,0.8f,0.8f,1};
      assert(ds_adaptive_remap(d).r > ds_adaptive_remap(l).r); }
    /* new palette entries */
    { ds_rgba tb = ds_col_text_bg(), sel = ds_col_selection();
      assert(near(tb.r,0.118,0.001) && tb.a == 1.0f);
      assert(near(sel.r,0.247,0.001) && near(sel.g,0.388,0.001) && near(sel.b,0.545,0.001)); }

    /* CUIDraw's status passes through whatever we paint: passed-through,
       painted-over and relit widgets, dark and light */
    const char *widgets[] = { "kCUIWidgetMenuTitle", "kCUIWidgetWindowFrame", "pushbutton" };
    for (int i = 0; i < 3; i++) for (int a = 0; a <= 1; a++) {
        g_real_calls = 0;
        if (cuidraw_status(widgets[i], a) != 0x5eed || g_real_calls != 1) {
            printf("CUIDraw status lost: %s active=%d calls=%d\n", widgets[i], a, g_real_calls); return 1; }
    }

    if (red_after_frame(0) > 0.5) { printf("a window frame's background is not dark\n"); return 1; }
    if (red_after_frame(1) < 0.9) { printf("a frame's \"borders only\" pass paints over the title and content\n"); return 1; }
    if (red_after_mask() < 0.9) { printf("a draw for the window's mask alone paints over the window\n"); return 1; }

    {   /* a textured square button (Calculator's keys): a face a step above
           the window, its dark outline not turned into a bright ring, and a
           press that shows (light's step is 0.15) */
        double nf, ne, pf, pe;
        relit_textured("normal", 0.85, &nf, &ne);
        relit_textured("pressed", 0.70, &pf, &pe);
        if (!(nf > 0.35 && nf < 0.5)) { printf("textured face %.3f: not a step above the window\n", nf); return 1; }
        if (ne > nf + 0.2) { printf("textured outline %.3f over a %.3f face: a bright ring\n", ne, nf); return 1; }
        if (pf < nf + 0.1) { printf("textured press %.3f -> %.3f: does not show\n", nf, pf); return 1; }
    }

    {   /* a window's buttons: grey (not key) flat at Mojave's 0.31, red kept */
        double g[3], r[3];
        relit_disc(0.93, 0.93, 0.93, g);
        relit_disc(0.99, 0.33, 0.30, r);
        if (!(g[0] > 0.26 && g[0] < 0.36)) { printf("a grey window button %.3f: not Mojave's 0.31\n", g[0]); return 1; }
        if (!(r[0] > 0.9 && r[1] < 0.45)) { printf("a red window button %.3f %.3f: not kept\n", r[0], r[1]); return 1; }
    }
    {   /* a source list's selection: Mojave's selection blue focused, the control grey not; light: CoreUI's own */
        double f[3], u[3], l[3];
        painted_gradient(1, 0.25, 0.56, 0.84, f);
        painted_gradient(1, 0.64, 0.70, 0.84, u);
        painted_gradient(0, 0.25, 0.56, 0.84, l);
        printf("  selection gradient: focused %.3f %.3f %.3f, not focused %.3f %.3f %.3f, light %.3f\n", f[0], f[1], f[2], u[0], u[1], u[2], l[2]);
        if (fabs(f[0] - ds_col_selection().r) > 0.02 || fabs(f[2] - ds_col_selection().b) > 0.02) { printf("a focused selection is not the selection colour\n"); return 1; }
        if (fabs(u[0] - ds_col_control().r) > 0.02 || fabs(u[2] - ds_col_control().b) > 0.02) { printf("a selection not focused is not the control grey\n"); return 1; }
        if (fabs(l[2] - 0.84) > 0.02) { printf("light: a selection is not CoreUI's own\n"); return 1; }
    }

    if (!coverage_art_threads()) { printf("coverage artwork table not safe across threads\n"); return 1; }

    {   /* roles (proof/CONTRACT.md) */
        ds_rgba white = { 1, 1, 1, 0.5f }, out, want = ds_col_window(), remapped = ds_adaptive_remap(white);
        if (!ds_role_color("window-background", white, &out) || out.r != want.r || out.g != want.g || out.b != want.b || out.a != 0.5f) {
            printf("role window-background is not the window colour with the input's alpha\n"); return 1; }
        if (!ds_role_color("adaptive", white, &out) || out.r != remapped.r || out.b != remapped.b || out.a != remapped.a) {
            printf("role adaptive is not ds_adaptive_remap\n"); return 1; }
        if (ds_role_color("purple", white, &out)) { printf("an unknown role answered\n"); return 1; }
        if (!ds_role_color("text", white, &out) || out.r != ds_col_text().r) { printf("role text is not the text colour\n"); return 1; }
        if (!ds_role_color("separator", white, &out) || out.r != ds_col_grid().r) { printf("role separator is not the grid colour\n"); return 1; }
    }

    printf("SANITY OK\n");
    return 0;
}
