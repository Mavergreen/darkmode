#include "ds_core.h"
#include "ds_rebind.h"
#include "ds_paint.h"
#include "ds_textcolor.h"
#include "ds_toggle.h"
#include "ds_listbg.h"
#include "ds_titlebar.h"
#include "ds_coverage.h"
#include "ds_textview.h"
#include "ds_syscolor.h"
#include "ds_fieldcell.h"
#include "ds_iconview.h"
#include "ds_appviews.h"
#include "ds_occurrence.h"
#include "ds_layerbg.h"
#include "ds_scroller.h"
#include "ds_segment.h"
#include "ds_webview.h"
#include "ds_params.h"
#include "ds_menubar.h"
#include "ds_statusitems.h"
#include "ds_dock.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>
#include <notify.h>
#include <dispatch/dispatch.h>
#include <mach-o/dyld.h>   /* _dyld_get_image_name(0) = main executable path */
#include <objc/runtime.h>  /* objc_getClass / sel_registerName (GC-neutral runtime) */
#include <objc/message.h>  /* objc_msgSend */

/* SELF-GATE: gate the payload to REGULAR GUI apps only. MIP already picks
   the apps (the bundle's filter keys, from targets.conf), so the payload just needs to
   confirm it landed in a running AppKit app and bail out otherwise.
   We OBSERVE the global NSApp rather than call +[NSApplication sharedApplication]:
   sharedApplication CREATES and installs an NSApplication on demand (a side
   effect that could perturb a mis-injected faceless process, possibly off the
   main thread). NSApp is non-nil only once the app itself created its NSApp, so
   reading it never allocates. Pure C — GC-neutral. */
static int ds_is_dock(void) {
    CFBundleRef main = CFBundleGetMainBundle();
    CFStringRef id = main ? CFBundleGetIdentifier(main) : NULL;
    return id && CFEqual(id, CFSTR("com.apple.dock"));
}
static int ds_target_process(void) {
    id *nsapp = (id *)dlsym(RTLD_DEFAULT, "NSApp");   /* AppKit's global; NULL if no AppKit */
    if (nsapp && *nsapp != 0) return 1;
    /* The Dock has no AppKit: admitted for the system fixes only (ds_params_system_process) */
    if (ds_is_dock()) return 1;
    /* Out-of-process prefpane XPC host (NSRemoteView): themed since Sub-project 1,
       but may not expose a conventional NSApp — accept it by exe path so the
       System Preferences path keeps working. */
    const char *exe = _dyld_get_image_name(0);
    return exe && strstr(exe, "remoteservice") != 0;
}

/* darkspike payload — GC-NEUTRAL: pure C, no Cocoa/ObjC, so it loads into
   10.9's garbage-collected System Preferences. Delivered as a SIMBL bundle
   (dlopen'd after launch), so we hook CUIDraw by symbol rebinding (ds_rebind),
   NOT __DATA,__interpose (which only applies to insert-time libraries).

   It draws widget-keyed dark artwork (ds_paint_widget) AND swizzles NSColor for
   light text/dark backgrounds. Live dark/light state is driven by the shared
   mode file (DM_MODE_FILE) plus a Darwin notification (DM_NOTIFY_KEY): on that
   notification we re-read the file and activate/deactivate accordingly. */

static ds_cuidraw_fn g_real = NULL;   /* real CUIDraw (raw addr; bypasses rebind) */

/* Our replacement, installed in place of CUIDraw across all images. */
static int paint_cuidraw(void *renderer, CGRect frame, CGContextRef ctx,
                         CFDictionaryRef options, CFDictionaryRef *result) {
    return ds_paint_cuidraw(g_real, renderer, frame, ctx, options, result);
}
/* the menu bar's widgets go through dm.menubar.v1 too (ds_menubar_cuidraw) */
int CUIDraw_ours(void *renderer, CGRect frame, CGContextRef ctx,
                 CFDictionaryRef options, CFDictionaryRef *result) {
    return ds_menubar_cuidraw(paint_cuidraw, __builtin_return_address(0), renderer, frame, ctx, options, result);
}

/* Force every window in this process to repaint in the current mode. */
/* Every view, not just the content view: in a layer-backed tree each view
   keeps its own layer's contents, drawn in the other mode, until it is
   itself told to redraw (it_redraw). So does a layer-backed text field's
   NSTextLayer, a sublayer AppKit adds with the text and background as an
   image (it_textlayer). Only those, chosen by class: another sublayer may
   hold an image the app set (redisplay would blank it), and its delegate
   is not retained (messaging it may crash). */
static void dm_invalidate_tree(id v) {
    if (!v) return;
    ((void(*)(id,SEL,char))objc_msgSend)(v, sel_registerName("setNeedsDisplay:"), (char)1);
    Class textlayer = objc_getClass("NSTextLayer");
    id layer = textlayer ? ((id(*)(id,SEL))objc_msgSend)(v, sel_registerName("layer")) : (id)0;
    id subl = layer ? ((id(*)(id,SEL))objc_msgSend)(layer, sel_registerName("sublayers")) : (id)0;
    unsigned long nl = subl ? ((unsigned long(*)(id,SEL))objc_msgSend)(subl, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < nl; i++) {
        id l = ((id(*)(id,SEL,unsigned long))objc_msgSend)(subl, sel_registerName("objectAtIndex:"), i);
        for (Class k = object_getClass(l); k; k = class_getSuperclass(k))
            if (k == textlayer) { ((void(*)(id,SEL))objc_msgSend)(l, sel_registerName("setNeedsDisplay")); break; }
    }
    id subs = ((id(*)(id,SEL))objc_msgSend)(v, sel_registerName("subviews"));
    unsigned long n = subs ? ((unsigned long(*)(id,SEL))objc_msgSend)(subs, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++)
        dm_invalidate_tree(((id(*)(id,SEL,unsigned long))objc_msgSend)(subs, sel_registerName("objectAtIndex:"), i));
}

static void dm_redraw_all_windows(void) {
    Class appc = objc_getClass("NSApplication");
    if (!appc) return;
    id app = ((id(*)(Class,SEL))objc_msgSend)(appc, sel_registerName("sharedApplication"));
    if (!app) return;
    id wins = ((id(*)(id,SEL))objc_msgSend)(app, sel_registerName("windows"));
    if (!wins) return;
    unsigned long n = ((unsigned long(*)(id,SEL))objc_msgSend)(wins, sel_registerName("count"));
    SEL at = sel_registerName("objectAtIndex:"), cvSel = sel_registerName("contentView"),
        disp = sel_registerName("display");
    for (unsigned long i = 0; i < n; i++) {
        id w = ((id(*)(id,SEL,unsigned long))objc_msgSend)(wins, at, i);
        if (!w) continue;
        id cv = ((id(*)(id,SEL))objc_msgSend)(w, cvSel);
        /* and the toolbar's: it lives in the frame view, beside the content
           view, and a layer-backed one keeps its cached drawing. Only the
           toolbar: invalidating all of Finder's frame view leaves its
           window unrepainted after the switch back. */
        dm_invalidate_tree(cv);
        id fv = cv ? ((id(*)(id,SEL))objc_msgSend)(cv, sel_registerName("superview")) : (id)0;
        id fsubs = fv ? ((id(*)(id,SEL))objc_msgSend)(fv, sel_registerName("subviews")) : (id)0;
        unsigned long nf = fsubs ? ((unsigned long(*)(id,SEL))objc_msgSend)(fsubs, sel_registerName("count")) : 0;
        Class tbv = objc_getClass("NSToolbarView");
        for (unsigned long j = 0; tbv && j < nf; j++) {
            id sv = ((id(*)(id,SEL,unsigned long))objc_msgSend)(fsubs, at, j);
            for (Class k = object_getClass(sv); k; k = class_getSuperclass(k))
                if (k == tbv) { dm_invalidate_tree(sv); break; }
        }
        /* only a window that can draw (ds_window_drawable); marked for
           display above, another draws when it is shown */
        if (cv && ds_window_drawable(w))
            ((void(*)(id,SEL))objc_msgSend)(cv, disp);
    }
}

static void app_activate(void) {
    ds_set_active(1);
    ds_textcolor_install();
    ds_occurrence_install();     /* Calendar's event tiles (CalendarDraw) */
    ds_refresh_windows();
    dm_redraw_all_windows();
    ds_listbg_apply();           /* dark list backgrounds + redraw the pane (XPC host too) */
    ds_titlebar_apply();
    ds_iconview_apply();         /* Finder icon view (ImageKit) */
    ds_layerbg_apply();          /* apps' fixed light layer backgrounds (Calendar) */
    ds_appviews_apply();         /* apps' own light background views; after
                                    layerbg: a day's date image is remade on its layer */
    ds_occurrence_apply();       /* Calendar's hour lines ask for their pattern again */
    ds_webview_apply();          /* listed apps' web pages (Dictionary) */
    ds_coverage_walk_views();
}
static void app_deactivate(void) {
    ds_set_active(0);
    ds_refresh_windows();
    dm_redraw_all_windows();
    ds_listbg_apply();           /* restore native list backgrounds + repaint the pane */
    ds_titlebar_apply();
    ds_iconview_apply();
    ds_layerbg_apply();
    ds_appviews_apply();
    ds_occurrence_apply();
    ds_webview_apply();
}

/* the app fixes' hooks, installed once (inert until activated) */
static void app_install(void) {
    ds_coverage_init();

    g_real = (ds_cuidraw_fn)dlsym(RTLD_DEFAULT, "CUIDraw");
    ds_rebind_symbol("CUIDraw", (void *)CUIDraw_ours);
    ds_textcolor_install();
    ds_listbg_install();
    ds_syscolor_install();
    ds_fieldcell_install();
    ds_textview_install();
    ds_titlebar_install();
    ds_iconview_install();
    ds_appviews_install();
    ds_occurrence_install();
    ds_layerbg_install();
    ds_scroller_install();
    ds_segment_install();
    ds_coverage_install();
}

/* The system fixes (proof/CONTRACT.md, scope "system"): every process the
   payload loads into gets them, proven or not. */
static void ds_system_install(void) {
    /* the Dock has no menu bar of its own */
    if (!ds_is_dock()) ds_menubar_install(!ds_params_proven());   /* an unproven app has no CUIDraw replacement of its own */
    ds_statusitems_install();
    ds_dock_install(dm_mode_is_dark());
}
static void ds_system_apply(int dark) {
    ds_menubar_apply(dark);
    ds_statusitems_apply(dark);
    ds_dock_apply(dark);
}

/* An app the bundle's parameters list as proven (or every app, until
   Stage 1's switch writes the list) gets the app fixes too; any other app
   the system fixes only, with none of the app fixes' hooks installed. */
void dm_activate(void) {
    ds_system_apply(1);
    if (ds_params_proven()) app_activate();
}
void dm_deactivate(void) {
    ds_system_apply(0);
    if (ds_params_proven()) app_deactivate();
}

__attribute__((constructor))
static void darkspike_init(void) {
    if (!ds_target_process()) return;   /* inert in every non-target process */
    ds_params_load();   /* this app's fix parameters, before any hook reads them */
    ds_system_install();
    if (ds_params_proven()) app_install();

    /* Loaded early (MIP: on the main thread inside -[NSApplication init],
       before any window exists), the app's first frame must already be
       dark, so turn the hooks on now rather than after a run-loop turn.
       The rest of dm_activate (refreshing windows that already exist)
       still runs from the main queue below. */
    if (dm_mode_is_dark() && ds_params_proven()) ds_set_active(1);

    /* apply current mode, and re-apply whenever it changes */
    int token;
    notify_register_dispatch(DM_NOTIFY_KEY, &token, dispatch_get_main_queue(), ^(int t){
        (void)t;
        if (dm_mode_is_dark()) dm_activate(); else dm_deactivate();
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        if (dm_mode_is_dark()) dm_activate(); else dm_deactivate();
    });
}
