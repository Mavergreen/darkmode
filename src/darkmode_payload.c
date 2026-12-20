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
#include "ds_refresh.h"
#include "ds_prefpane.h"
#include "ds_sysevents.h"
#include "ds_appearance.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>
#include <notify.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <CoreFoundation/CoreFoundation.h>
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
static int ds_is_sysprefs(void) {
    CFBundleRef main = CFBundleGetMainBundle();
    CFStringRef id = main ? CFBundleGetIdentifier(main) : NULL;
    return id && CFEqual(id, CFSTR("com.apple.systempreferences"));
}
static int ds_is_sysevents(void) {
    CFBundleRef main = CFBundleGetMainBundle();
    CFStringRef id = main ? CFBundleGetIdentifier(main) : NULL;
    return id && CFEqual(id, CFSTR("com.apple.systemevents"));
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
   user's global preferences (AppleInterfaceStyle, via dm_mode_is_dark) plus a Darwin
   notification (DM_NOTIFY_KEY): on that notification we re-read the setting and
   activate/deactivate accordingly. */

static ds_cuidraw_fn g_real = NULL;   /* real CUIDraw (raw addr; bypasses rebind) */

/* Our replacement, installed in place of CUIDraw across all images. */
static int paint_cuidraw(void *renderer, CGRect frame, CGContextRef ctx,
                         CFDictionaryRef options, CFDictionaryRef *result) {
    return ds_paint_cuidraw(g_real, renderer, frame, ctx, options, result);
}
/* the menu bar's widgets go through dm.menubar.v2 too (ds_menubar_cuidraw) */
int CUIDraw_ours(void *renderer, CGRect frame, CGContextRef ctx,
                 CFDictionaryRef options, CFDictionaryRef *result) {
    return ds_menubar_cuidraw(paint_cuidraw, __builtin_return_address(0), renderer, frame, ctx, options, result);
}

static void app_activate(void) {
    ds_set_active(1);
    ds_textcolor_install();
    ds_occurrence_install();     /* Calendar's event tiles (CalendarDraw) */
    ds_refresh_all();            /* the base: every window, view and layer */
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
    ds_refresh_all();            /* the base: every window, view and layer */
    ds_titlebar_apply();
    ds_iconview_apply();
    ds_layerbg_apply();
    ds_appviews_apply();
    ds_occurrence_apply();
    ds_webview_apply();
}

/* A bundle loaded later (a System Preferences pane: the Sound pane's
   speakers) brings classes an app's record lists: its rows' hooks go in
   then. Both installs skip what is already hooked. */
static void install_late(void *unused) {
    (void)unused;
    ds_appviews_install();
    ds_occurrence_install();
}
static void bundle_loaded(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef info) {
    (void)c; (void)o; (void)n; (void)obj; (void)info;
    /* posted on whatever thread loaded the bundle; the installs swizzle with
       unlocked "already hooked?" checks, so they run on the main thread */
    if (pthread_main_np()) install_late(NULL);
    else dispatch_async_f(dispatch_get_main_queue(), NULL, install_late);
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
    CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), NULL, bundle_loaded,
                                    CFSTR("NSBundleDidLoadNotification"), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
}

/* The app fixes go to a proven app (or every app, until Stage 1's switch
   writes the list, or with the knob on) that does not paint itself. */
static int painted(void) { return ds_params_proven() && ds_params_paints(); }

/* The system fixes (proof/CONTRACT.md, scope "system"): every process the
   payload loads into gets them, proven or not. */
static void ds_system_install(void) {
    /* the Dock has no menu bar of its own */
    if (!ds_is_dock()) ds_menubar_install(!painted());   /* an app without the app fixes has no CUIDraw replacement of its own */
    ds_statusitems_install();
    ds_dock_install(dm_mode_is_dark());
}
static void ds_system_apply(int dark) {
    ds_menubar_apply(dark);
    ds_statusitems_apply(dark);
    ds_dock_apply(dark);
}

/* A painted app gets the app fixes too; any other app the system fixes
   only, with none of the app fixes' hooks installed. */
static int g_applied = -1;   /* the mode last applied: 1 dark, 0 light, -1 none yet */
void dm_activate(void) {
    g_applied = 1;
    ds_system_apply(1);
    if (painted()) app_activate();
    ds_appearance_set_dark(1);   /* announces only where installed; elsewhere it records the mode */
}
void dm_deactivate(void) {
    g_applied = 0;
    ds_system_apply(0);
    if (painted()) app_deactivate();
    ds_appearance_set_dark(0);
}

/* The switch's notification arrives on a Mach port whose run-loop source
   is in the main run loop's common modes, not on the main queue: an app
   can hold the main queue for as long as a modal loop runs inside one of
   its blocks (NSDocumentController presents "could not be opened" so),
   and the switch would wait for the alert's dismissal; the modal loop
   still runs the common modes' sources. Every setter posts it, the mode changed or not (the menu
   checkbox, Auto turned on while the mode already matches the sun): only a change is applied, so
   nothing else redraws every window. */
static void mode_changed(CFMachPortRef port, void *msg, CFIndex size, void *info) {
    (void)port; (void)msg; (void)size; (void)info;
    int dark = dm_mode_is_dark();
    if (dark == g_applied) return;
    if (dark) dm_activate(); else dm_deactivate();
}
static void mode_listen(void) {
    mach_port_t mp = MACH_PORT_NULL;
    int token;
    if (notify_register_mach_port(DM_NOTIFY_KEY, &mp, 0, &token) != NOTIFY_STATUS_OK) return;
    CFMachPortRef port = CFMachPortCreateWithPort(NULL, mp, mode_changed, NULL, NULL);
    if (!port) return;
    CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(NULL, port, 0);
    if (src) { CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes); CFRelease(src); }
}

static void darkspike_start(void);

/* MIP loads bundles inside -[NSApplication init] in most apps, but in some
   (iTunes 11) from its own initializer as the app's images load, before
   NSApp exists: ds_target_process() says no and the payload would stay
   inert, the app wholly light. There it waits instead: -[NSApplication
   init] is hooked (C runtime, GC-neutral) and the payload starts as the
   original returns, NSApp set: MIP's usual load point. Only where AppKit
   is loaded and on the main thread; a process that never makes an
   NSApplication stays inert, as before. */
static IMP g_app_init_orig;
static int g_started;
static id app_init_then_start(id self, SEL cmd) {
    id r = ((id (*)(id, SEL))g_app_init_orig)(self, cmd);
    if (!g_started && pthread_main_np() && ds_target_process()) darkspike_start();
    return r;
}
static void start_after_app_init(void) {
    if (!dlsym(RTLD_DEFAULT, "NSApp") || !pthread_main_np()) return;
    Class c = (Class)objc_getClass("NSApplication");
    Method m = c ? class_getInstanceMethod(c, sel_registerName("init")) : NULL;
    if (m) g_app_init_orig = method_setImplementation(m, (IMP)app_init_then_start);
}

__attribute__((constructor))
static void darkspike_init(void) {
    if (ds_target_process()) darkspike_start();
    else start_after_app_init();   /* inert in every other process */
}

static void darkspike_start(void) {
    g_started = 1;
    ds_params_load();   /* this app's fix parameters, before any hook reads them */
    ds_system_install();
    if (painted()) app_install();
    /* Mojave's appearance answer, where the record lists it or the knob is on,
       answering the current mode from the first frame: elsewhere nothing is
       added, so 10.9 stays as it is. The gate and the dark-at-launch order are
       it_params' (unlisted_app_unchanged, dark_at_launch_answers_dark); this
       call's wiring has no automated test: it was verified end to end with
       Paseo (docs/surveys/2026-12-appearance.md) */
    ds_appearance_start(dm_mode_is_dark());
    /* the Dark Mode row in its General pane, proven or not: a control, not a fix */
    if (ds_is_sysprefs()) ds_prefpane_install();
    /* Mojave's `dark mode` in System Events' dictionary: a control too */
    if (ds_is_sysevents()) ds_sysevents_install();

    /* Loaded early (MIP: on the main thread inside -[NSApplication init],
       before any window exists), the app's first frame must already be
       dark, so turn the hooks on now rather than after a run-loop turn.
       The rest of dm_activate (refreshing windows that already exist)
       still runs from the main queue below. */
    if (dm_mode_is_dark() && painted()) ds_set_active(1);

    /* apply current mode, and re-apply whenever it changes */
    mode_listen();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (dm_mode_is_dark()) dm_activate(); else dm_deactivate();
    });
}
