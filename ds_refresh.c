#include "ds_refresh.h"
#include "ds_textcolor.h"
#include <objc/runtime.h>
#include <objc/message.h>

#define MSG0(o, s)       ((id (*)(id, SEL))objc_msgSend)((o), sel_registerName(s))
#define COUNT(a)         ((a) ? ((unsigned long (*)(id, SEL))objc_msgSend)((a), sel_registerName("count")) : 0)
#define AT(a, i)         ((id (*)(id, SEL, unsigned long))objc_msgSend)((a), sel_registerName("objectAtIndex:"), (i))

static int kind_of(id o, Class k) {
    if (!o || !k) return 0;
    for (Class c = object_getClass(o); c; c = class_getSuperclass(c)) if (c == k) return 1;
    return 0;
}

/* Every view, not just the content view: in a layer-backed tree each view
   keeps its own layer's contents, drawn in the other mode, until it is
   itself told to redraw (it_redraw). So does a layer-backed text field's
   NSTextLayer, a sublayer AppKit adds with the text and background as an
   image (it_textlayer). Only those, chosen by class: another sublayer may
   hold an image the app set (redisplay would blank it), and its delegate
   is not retained (messaging it may crash). */
static void invalidate_tree(id v, Class textlayer) {
    if (!v) return;
    ((void (*)(id, SEL, char))objc_msgSend)(v, sel_registerName("setNeedsDisplay:"), (char)1);
    id layer = textlayer ? MSG0(v, "layer") : (id)0;
    id subl = layer ? MSG0(layer, "sublayers") : (id)0;
    for (unsigned long i = 0, n = COUNT(subl); i < n; i++) {
        id l = AT(subl, i);
        if (kind_of(l, textlayer)) MSG0(l, "setNeedsDisplay");
    }
    id subs = MSG0(v, "subviews");
    for (unsigned long i = 0, n = COUNT(subs); i < n; i++) invalidate_tree(AT(subs, i), textlayer);
}

static void refresh_window(id w, Class textlayer, Class toolbarview) {
    id cv = MSG0(w, "contentView");
    invalidate_tree(cv, textlayer);
    /* and the toolbar's: it lives in the frame view, beside the content
       view, and a layer-backed one keeps its cached drawing. Only the
       toolbar: invalidating all of Finder's frame view leaves its window
       unrepainted after the switch back. */
    id fv = cv ? MSG0(cv, "superview") : (id)0;
    id fsubs = fv ? MSG0(fv, "subviews") : (id)0;
    for (unsigned long j = 0, nf = COUNT(fsubs); toolbarview && j < nf; j++) {
        id sv = AT(fsubs, j);
        if (kind_of(sv, toolbarview)) invalidate_tree(sv, textlayer);
    }
    /* marked only: the run loop draws each window once, with what every
       fix's apply marked too (a display here and another in an apply drew
       each window twice: it_switch "20 windows"); a window that cannot draw
       now draws when it is shown */
}

void ds_refresh_all(void) {
    Class appc = objc_getClass("NSApplication");
    id app = appc ? ((id (*)(Class, SEL))objc_msgSend)(appc, sel_registerName("sharedApplication")) : (id)0;
    id wins = app ? MSG0(app, "windows") : (id)0;
    if (!wins) return;
    ds_window_backgrounds_apply();
    Class textlayer = objc_getClass("NSTextLayer"), toolbarview = objc_getClass("NSToolbarView");
    for (unsigned long i = 0, n = COUNT(wins); i < n; i++) {
        id w = AT(wins, i);
        if (w) refresh_window(w, textlayer, toolbarview);
    }
}
