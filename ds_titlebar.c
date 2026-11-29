#include "ds_titlebar.h"
#include "ds_palette.h"
#include "ds_paint.h"     /* ds_is_active */
#include <objc/runtime.h>
#include <string.h>
#include <objc/message.h>
#include <ApplicationServices/ApplicationServices.h>   /* CGColor */

/* NSRect on x86_64 = four doubles by value. We call the original IMP directly
   (not objc_msgSend), so a matching struct type carries the ABI correctly. */
typedef struct { CGFloat x, y, w, h; } DSRect;

static IMP g_orig_title;

/* A key (or main) window's title: the light text colour. Any other
   window's: dim, as native's (tertiary label: white at 25% over the window,
   gates/catalogue.m window.*), not the light colour. */
static int window_active(id frame){
    id w = ((id(*)(id,SEL))objc_msgSend)(frame, sel_registerName("window"));
    if (!w) return 1;
    SEL a = sel_registerName("_hasActiveAppearance");
    if (((char(*)(id,SEL,SEL))objc_msgSend)(w, sel_registerName("respondsToSelector:"), a))
        return ((char(*)(id,SEL))objc_msgSend)(w, a) != 0;
    return ((char(*)(id,SEL))objc_msgSend)(w, sel_registerName("isMainWindow")) != 0;
}
static id title_color(id frame){
    ds_rgba c = ds_col_text();
    if (!window_active(frame)){
        ds_rgba w = ds_col_window();
        c.r = w.r + 0.25f * (1 - w.r); c.g = w.g + 0.25f * (1 - w.g); c.b = w.b + 0.25f * (1 - w.b); c.a = 1;
    }
    return ((id(*)(Class,SEL,CGFloat,CGFloat,CGFloat,CGFloat))objc_msgSend)(
        objc_getClass("NSColor"), sel_registerName("colorWithDeviceRed:green:blue:alpha:"),
        c.r, c.g, c.b, c.a);
}

/* Replacement for -[NSThemeFrame _drawTitleStringIn:withColor:]. A
   textured window (Mail, Keychain Access) draws its title with its title
   cell's attributes, and that cell is "raised" (NSBackgroundStyleRaised):
   CoreUI's embossed text, which washes the light colour out to a grey barely
   off the dark bar. While active the cell draws plain (NSBackgroundStyleLight),
   then gets its own style back. */
static void imp_draw_title(id self, SEL _cmd, DSRect r, id color){
    if (!g_orig_title) return;
    if (!ds_is_active()){ ((void(*)(id,SEL,DSRect,id))g_orig_title)(self, _cmd, r, color); return; }
    SEL tc = sel_registerName("titleCell"), bs = sel_registerName("backgroundStyle"),
        sbs = sel_registerName("setBackgroundStyle:");
    id cell = ((char(*)(id,SEL,SEL))objc_msgSend)(self, sel_registerName("respondsToSelector:"), tc)
            ? ((id(*)(id,SEL))objc_msgSend)(self, tc) : 0;
    long own = cell ? ((long(*)(id,SEL))objc_msgSend)(cell, bs) : 0;
    int raised = cell && own == 2;   /* NSBackgroundStyleRaised */
    if (raised) ((void(*)(id,SEL,long))objc_msgSend)(cell, sbs, 0);   /* NSBackgroundStyleLight */
    ((void(*)(id,SEL,DSRect,id))g_orig_title)(self, _cmd, r, title_color(self));
    if (raised) ((void(*)(id,SEL,long))objc_msgSend)(cell, sbs, own);
}

/* Layer-backed windows (Preview, Calendar) never reach CUIDraw for their
   frame: -[NSThemeFrame _cuiMakeOrUpdateBackgroundLayer:(CALayer **)]
   asks CoreUI to build or update a frame layer whose sublayers hold the
   title bar and toolbar gradient images. While active, hide those images
   over a flat window-coloured background; CoreUI's own background (a
   placeholder the images cover) is put back when inactive. */
static IMP g_orig_bg_layer;
static CGColorRef dark_window_cg(void){
    static CGColorRef c;
    if (!c){   /* immortal; in device RGB, as ds_paint fills other windows' bars:
                  in Generic RGB the same numbers show lighter */
        ds_rgba w = ds_col_window();
        CGColorSpaceRef dev = CGColorSpaceCreateDeviceRGB();
        CGFloat comp[] = { w.r, w.g, w.b, w.a };
        c = CGColorCreate(dev, comp);
        CGColorSpaceRelease(dev);
    }
    return c;
}
static char g_native_bg;   /* associated-object key: CoreUI's own background */
static void imp_bg_layer(id self, SEL _cmd, id *lp){
    ((void(*)(id,SEL,id*))g_orig_bg_layer)(self, _cmd, lp);
    id layer = lp ? *lp : (id)0;
    if (!layer) return;
    SEL getbg = sel_registerName("backgroundColor"), setbg = sel_registerName("setBackgroundColor:");
    int active = ds_is_active();
    CGColorRef cur = ((CGColorRef(*)(id,SEL))objc_msgSend)(layer, getbg);
    if (active){
        if (cur != dark_window_cg())   /* remember CoreUI's, once per update */
            objc_setAssociatedObject(layer, &g_native_bg, (id)cur, OBJC_ASSOCIATION_RETAIN);
        ((void(*)(id,SEL,CGColorRef))objc_msgSend)(layer, setbg, dark_window_cg());
    } else if (cur == dark_window_cg()){
        id native = objc_getAssociatedObject(layer, &g_native_bg);
        ((void(*)(id,SEL,CGColorRef))objc_msgSend)(layer, setbg, (CGColorRef)native);
    }
    id subs = ((id(*)(id,SEL))objc_msgSend)(layer, sel_registerName("sublayers"));
    unsigned long n = subs ? ((unsigned long(*)(id,SEL))objc_msgSend)(subs, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++){
        id sl = ((id(*)(id,SEL,unsigned long))objc_msgSend)(subs, sel_registerName("objectAtIndex:"), i);
        ((void(*)(id,SEL,char))objc_msgSend)(sl, sel_registerName("setHidden:"), (char)active);
    }
}

void ds_titlebar_install(void){
    Class c = objc_getClass("NSThemeFrame");
    if (!c) return;
    SEL sel = sel_registerName("_drawTitleStringIn:withColor:");
    Method m = class_getInstanceMethod(c, sel);
    if (!m) return;
    if (!g_orig_title) g_orig_title = method_getImplementation(m);
    method_setImplementation(m, (IMP)imp_draw_title);

    Method bg = class_getInstanceMethod(c, sel_registerName("_cuiMakeOrUpdateBackgroundLayer:"));
    if (bg && strcmp(method_getTypeEncoding(bg), "v24@0:8^@16") == 0){
        if (!g_orig_bg_layer) g_orig_bg_layer = method_getImplementation(bg);
        method_setImplementation(bg, (IMP)imp_bg_layer);
    }
}

void ds_titlebar_apply(void){
    Class appc = objc_getClass("NSApplication");
    if (!appc) return;
    id app = ((id(*)(Class,SEL))objc_msgSend)(appc, sel_registerName("sharedApplication"));
    if (!app) return;
    id wins = ((id(*)(id,SEL))objc_msgSend)(app, sel_registerName("windows"));
    if (!wins) return;
    unsigned long n = ((unsigned long(*)(id,SEL))objc_msgSend)(wins, sel_registerName("count"));
    SEL at = sel_registerName("objectAtIndex:"), cvSel = sel_registerName("contentView"),
        svSel = sel_registerName("superview"), snd = sel_registerName("setNeedsDisplay:"),
        disp = sel_registerName("display");
    for (unsigned long i = 0; i < n; i++){
        id w = ((id(*)(id,SEL,unsigned long))objc_msgSend)(wins, at, i);
        if (!w) continue;
        id content = ((id(*)(id,SEL))objc_msgSend)(w, cvSel);
        id frame = content ? ((id(*)(id,SEL))objc_msgSend)(content, svSel) : (id)0;  /* the NSThemeFrame */
        if (frame){
            ((void(*)(id,SEL,char))objc_msgSend)(frame, snd, (char)1);
            if (ds_window_drawable(w))
                ((void(*)(id,SEL))objc_msgSend)(frame, disp);
        }
    }
}
