#include "ds_refresh.h"
#include "ds_textcolor.h"
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>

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
    /* a scroll view with legacy scrollers keeps the corner between them on
       a layer of its own, its art drawn once, and an update keeps a layer it
       has: removed and made again (it_switch "scroll corner", to-dark) */
    SEL rm = sel_registerName("_removeCornerViewForLayer"), up = sel_registerName("_updateCornerViewForLayer");
    Class vc = object_getClass(v);
    if (class_respondsToSelector(vc, rm) && class_respondsToSelector(vc, up)) { MSG0(v, "_removeCornerViewForLayer"); MSG0(v, "_updateCornerViewForLayer"); }
    /* a view-based table gives each row view its background when it makes
       it, and keeps it: given again, from the table's background as it is
       now (ds_listbg; Contacts' lists, it_switch "plain view-based rows") */
    if (class_respondsToSelector(vc, sel_registerName("rowData"))) {
        id rd = MSG0(v, "rowData");
        if (rd && class_respondsToSelector(object_getClass(rd), sel_registerName("updateRowViewBackgroundColors")))
            MSG0(rd, "updateRowViewBackgroundColors");
    }
    /* a table's background view is made opaque when the table's background
       is set opaque, and not otherwise: launched dark (ds_listbg's opaque
       dark) and switched light, a table whose own background is clear left it
       opaque, drawing clear, so black (Notes' list below its rows). Its
       opacity is given again from the table's background as it is now. */
    if (class_respondsToSelector(vc, sel_registerName("tableView")) && class_respondsToSelector(vc, sel_registerName("setOpaque:"))
        && strcmp(class_getName(vc), "NSTableBackgroundView") == 0) {
        id t = MSG0(v, "tableView");
        id bg = t ? MSG0(t, "backgroundColor") : (id)0;
        double a = bg ? ((double (*)(id, SEL))objc_msgSend)(bg, sel_registerName("alphaComponent")) : 0;
        ((void (*)(id, SEL, char))objc_msgSend)(v, sel_registerName("setOpaque:"), (char)(a >= 1));
    }
    id layer = textlayer ? MSG0(v, "layer") : (id)0;
    id subl = layer ? MSG0(layer, "sublayers") : (id)0;
    for (unsigned long i = 0, n = COUNT(subl); i < n; i++) {
        id l = AT(subl, i);
        if (kind_of(l, textlayer)) MSG0(l, "setNeedsDisplay");
    }
    id subs = MSG0(v, "subviews");
    for (unsigned long i = 0, n = COUNT(subs); i < n; i++) invalidate_tree(AT(subs, i), textlayer);
}

/* A layer-backed frame's document title (Preview's): its own text field
   and the "Locked"/"Edited" button beside it, each with its layer's
   contents. Launched dark and switched light, they kept their dark drawing
   (the title light in a dark box, "Locked" white on the light bar). */
static int frame_title_part(id v) {
    const char *n = class_getName(object_getClass(v));
    return strcmp(n, "NSThemeFrameTitleTextField") == 0 || strcmp(n, "NSThemeAutosaveButton") == 0
        || strcmp(n, "NSThemeDocumentButton") == 0;
}

static void refresh_window(id w, Class textlayer, Class toolbarview) {
    id cv = MSG0(w, "contentView");
    invalidate_tree(cv, textlayer);
    /* and the toolbar's: it lives in the frame view, beside the content
       view, and a layer-backed one keeps its cached drawing. Only the
       toolbar, and a document title's parts (frame_title_part):
       invalidating all of Finder's frame view leaves its window
       unrepainted after the switch back. */
    id fv = cv ? MSG0(cv, "superview") : (id)0;
    id fsubs = fv ? MSG0(fv, "subviews") : (id)0;
    for (unsigned long j = 0, nf = COUNT(fsubs); j < nf; j++) {
        id sv = AT(fsubs, j);
        if ((toolbarview && kind_of(sv, toolbarview)) || frame_title_part(sv)) invalidate_tree(sv, textlayer);
    }
    /* marked only: the run loop draws each window once, with what every
       fix's apply marked too (a display here and another in an apply drew
       each window twice: it_switch "20 windows"); a window that cannot draw
       now draws when it is shown */
}

/* Controls in a layer-backed view draw their bezels as layer contents
   AppKit makes once and keeps for the whole process, keyed by how the
   control looks but not by our mode (Messages' sign-in, Calendar's
   toolbar): dropped, so the redraw below makes them again
   (it_switch "layer-backed controls"). */
static void reset_layer_contents(void) {
    Class k = objc_getClass("NSLayerContentsProvider");
    SEL s = sel_registerName("resetCache");
    if (k && class_getClassMethod(k, s)) ((void (*)(Class, SEL))objc_msgSend)(k, s);
}

void ds_refresh_all(void) {
    reset_layer_contents();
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
