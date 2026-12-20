/* platform: macOS-only -- the payload, in System Preferences on 10.9 */
#include "ds_prefpane.h"
#include "ds_toggle.h"
#include <CoreFoundation/CoreFoundation.h>
#include <ApplicationServices/ApplicationServices.h>
#include <dispatch/dispatch.h>
#include <notify.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <pthread.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <syslog.h>

#define MSG(ret, ...) ((ret (*)(__VA_ARGS__))objc_msgSend)
static SEL S(const char *name) { return sel_registerName(name); }

/* The row's views carry these tags: Light's says the row is there. */
enum { TAG_LABEL = 0x444d5001, TAG_LIGHT, TAG_DARK, TAG_AUTO, TAG_NOTE, TAG_PLACE, TAG_MENU };

/* The layout (docs/surveys/2026-12-general-pane.md, its ruling), in points
   down from the two-item pop-up's vertical centre. */
#define ROW_PITCH   32   /* to the radios' centre: 10.9's and Mojave's pop-up rows */
#define RADIO_PITCH 87   /* left to left: Mojave's Light and Dark thumbnails */
#define BUTTON_H    18.0 /* a regular radio or checkbox, as 10.9's own */
#define NOTE_TOP    46   /* Auto's note, its first line's top */
#define NOTE_LINE   14   /* Mojave's note line pitch */
#define MENU_CENTRE 90   /* the checkbox's centre */
#define ROW_HEIGHT  84   /* the pane grows, and Apple's controls below move down, by this (and by
                            as much again as the row itself moves down: ds_prefpane_add_row) */
#define NOTE_TEXT   "Switches at sunset and sunrise"

enum { NSSwitchButton = 3, NSRadioButton = 4, NSLineBreakByTruncatingTail = 4,
       NSViewMinYMargin = 8, NSViewMaxYMargin = 32 };
enum { NSLayoutAttributeTop = 3, NSLayoutAttributeBottom = 4, NSLayoutAttributeCenterY = 10,
       NSLayoutAttributeBaseline = 11 };

static CGRect frame_of(id v) {
    CGRect r;
    ((void (*)(CGRect *, id, SEL))objc_msgSend_stret)(&r, v, S("frame"));
    return r;
}
static void set_frame(id v, CGRect r) { MSG(void, id, SEL, CGRect)(v, S("setFrame:"), r); }
static int is_kind(id o, const char *cls) {
    Class c = (Class)objc_getClass(cls);
    return o && c && MSG(signed char, id, SEL, Class)(o, S("isKindOfClass:"), c);
}
static unsigned long count_of(id a) { return MSG(unsigned long, id, SEL)(a, S("count")); }
static id item_at(id a, unsigned long i) { return MSG(id, id, SEL, unsigned long)(a, S("objectAtIndex:"), i); }
static id new_view(const char *cls) {
    id v = MSG(id, Class, SEL)((Class)objc_getClass(cls), S("alloc"));
    return MSG(id, id, SEL, CGRect)(v, S("initWithFrame:"), CGRectZero);
}

/* One line in the system log, the first time only. */
static int unexpected(const char *why) {
    static int logged;
    if (!logged) {
        logged = 1;
        syslog(LOG_NOTICE, "darkmode: General pane: %s: no Dark Mode row added (the menu bar and the darkmode command still switch)", why);
    }
    return 0;
}

/* the row's views that change, kept (CFRetain: a root under GC) */
static id g_light, g_dark, g_auto, g_place, g_menu;
static id g_target;

static void keep(id *slot, id v) {
    if (*slot) CFRelease((CFTypeRef)*slot);
    *slot = v;
    if (v) CFRetain((CFTypeRef)v);
}

/* The controls refresh() keeps up to date: the row in <main>, the one last added or shown (a row
   added elsewhere, as the probe's test hook does, takes them until the pane is shown again). */
static id tagged(id main, long tag) { return MSG(id, id, SEL, long)(main, S("viewWithTag:"), tag); }
static void keep_row(id main) {
    keep(&g_light, tagged(main, TAG_LIGHT)); keep(&g_dark, tagged(main, TAG_DARK)); keep(&g_auto, tagged(main, TAG_AUTO));
    keep(&g_place, tagged(main, TAG_PLACE)); keep(&g_menu, tagged(main, TAG_MENU));
}

static void set_state(id b, int on) { if (b) MSG(void, id, SEL, long)(b, S("setState:"), on ? 1 : 0); }

/* The row as the settings are: the mode, Auto, ShowInMenuBar and, while Auto is on, the helper's
   place note (with Auto off it says nothing: a place Auto is not using would mislead). */
static void refresh(void) {
    if (!g_light) return;
    int autoon = dm_auto_is_on(), dark = dm_mode_is_dark();
    set_state(g_light, !autoon && !dark);
    set_state(g_dark, !autoon && dark);
    set_state(g_auto, autoon);
    set_state(g_menu, dm_menu_shown());
    CFPreferencesSynchronize(CFSTR(DM_DOMAIN), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPropertyListRef p = autoon ? CFPreferencesCopyValue(CFSTR(DM_PLACE_KEY), CFSTR(DM_DOMAIN), kCFPreferencesCurrentUser, kCFPreferencesAnyHost) : 0;
    CFStringRef s = p && CFGetTypeID(p) == CFStringGetTypeID() ? (CFStringRef)p : CFSTR("");
    MSG(void, id, SEL, id)(g_place, S("setStringValue:"), (id)s);
    MSG(void, id, SEL, id)(g_place, S("setToolTip:"), CFStringGetLength(s) ? (id)s : (id)0);
    if (p) CFRelease(p);
}

/* the radios' and the checkbox's target: a class made at run time (no __objc_imageinfo) */
static void act_choose(id self, SEL _cmd, id sender) {
    (void)self; (void)_cmd;
    long tag = MSG(long, id, SEL)(sender, S("tag"));
    if (tag == TAG_LIGHT) dm_set_mode(0);
    else if (tag == TAG_DARK) dm_set_mode(1);
    else if (tag == TAG_AUTO) dm_set_auto(1);
    refresh();
}
static void act_menu(id self, SEL _cmd, id sender) {
    (void)self; (void)_cmd;
    dm_set_menu_shown(MSG(long, id, SEL)(sender, S("state")) == 1);
    refresh();
}
static id target(void) {
    if (g_target) return g_target;
    Class c = (Class)objc_getClass("DMPrefPaneTarget");
    if (!c && (c = objc_allocateClassPair((Class)objc_getClass("NSObject"), "DMPrefPaneTarget", 0))) {
        class_addMethod(c, S("dmChoose:"), (IMP)act_choose, "v@:@");
        class_addMethod(c, S("dmMenu:"), (IMP)act_menu, "v@:@");
        objc_registerClassPair(c);
    }
    if (!c) return 0;
    id t = MSG(id, id, SEL)(MSG(id, Class, SEL)(c, S("alloc")), S("init"));
    if (t) CFRetain((CFTypeRef)t);   /* for good: a root under GC (a control's target is not one) */
    return g_target = t;
}

/* Changes made elsewhere while the pane is open: the mode, Auto and ShowInMenuBar (the CLI, the menu
   bar, the helper: DM_NOTIFY_KEY) and the helper's place note (DM_PLACE_NOTE), on one port. */
static void changed(CFMachPortRef port, void *msg, CFIndex size, void *info) {
    (void)port; (void)msg; (void)size; (void)info;
    refresh();
}
static void listen(void) {
    static int done;
    if (done) return;
    done = 1;
    mach_port_t mp = MACH_PORT_NULL;
    int setting, place;   /* registered for the process's life: never cancelled */
    if (notify_register_mach_port(DM_NOTIFY_KEY, &mp, 0, &setting) != NOTIFY_STATUS_OK) return;
    /* NOTIFY_REUSE: the place note on the same port, under a token of its own. Without it the place
       line just goes stale while the pane is open (it is read afresh on every other change). */
    if (notify_register_mach_port(DM_PLACE_NOTE, &mp, NOTIFY_REUSE, &place) != NOTIFY_STATUS_OK)
        syslog(LOG_NOTICE, "darkmode: General pane: no place notifications: the place line shows at open only");
    CFMachPortRef port = CFMachPortCreateWithPort(NULL, mp, changed, NULL, NULL);
    if (!port) return;
    CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(NULL, port, 0);
    if (src) { CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes); CFRelease(src); }
}

static id text_field(CFStringRef s, id font, id colour, long tag) {
    id f = new_view("NSTextField");
    MSG(void, id, SEL, id)(f, S("setStringValue:"), (id)s);
    MSG(void, id, SEL, signed char)(f, S("setBezeled:"), 0);
    MSG(void, id, SEL, signed char)(f, S("setBordered:"), 0);
    MSG(void, id, SEL, signed char)(f, S("setDrawsBackground:"), 0);
    MSG(void, id, SEL, signed char)(f, S("setEditable:"), 0);
    MSG(void, id, SEL, signed char)(f, S("setSelectable:"), 0);
    if (font) MSG(void, id, SEL, id)(f, S("setFont:"), font);
    if (colour) MSG(void, id, SEL, id)(f, S("setTextColor:"), colour);
    MSG(void, id, SEL, long)(f, S("setTag:"), tag);
    MSG(void, id, SEL)(f, S("sizeToFit"));
    return f;
}
static id button(CFStringRef title, unsigned long type, const char *action, long tag) {
    id b = new_view("NSButton");
    MSG(void, id, SEL, unsigned long)(b, S("setButtonType:"), type);
    MSG(void, id, SEL, id)(b, S("setTitle:"), (id)title);
    MSG(void, id, SEL, id)(b, S("setTarget:"), target());
    MSG(void, id, SEL, SEL)(b, S("setAction:"), S(action));
    MSG(void, id, SEL, long)(b, S("setTag:"), tag);
    MSG(void, id, SEL)(b, S("sizeToFit"));
    return b;
}

/* main view geometry, in points down from its top */
static CGFloat g_h;
static int g_flipped;
static CGFloat top_of(CGRect r) { return g_flipped ? r.origin.y : g_h - r.origin.y - r.size.height; }
/* on whole points: text on a half point blurs at 1x */
static void place_at(id v, CGFloat x, CGFloat top, CGFloat w, CGFloat h) {
    set_frame(v, CGRectMake(round(x), round(g_flipped ? top : g_h - top - h), w, h));
}
static void add(id main, id v) {
    /* kept at its distance from the top if the pane is resized again */
    MSG(void, id, SEL, unsigned long)(v, S("setAutoresizingMask:"), g_flipped ? NSViewMaxYMargin : NSViewMinYMargin);
    MSG(void, id, SEL, id)(main, S("addSubview:"), v);
    MSG(void, id, SEL)(v, S("release"));   /* the main view holds it (a no-op under GC) */
}

/* Where an item's vertical attribute goes as the row is added: 1 down by the row's height (a view
   below the pop-up's row, the main view's bottom), -1 where it was (a view in that row or above
   it, the main view's top), 0 neither (another attribute, the main view's centre, no view). */
static int side(id main, id item, long attr, CGFloat below) {
    if (attr != NSLayoutAttributeTop && attr != NSLayoutAttributeBottom &&
        attr != NSLayoutAttributeCenterY && attr != NSLayoutAttributeBaseline) return 0;
    if (!item) return 0;
    if (item == main) return attr == NSLayoutAttributeTop ? -1 : attr == NSLayoutAttributeBottom ? 1 : 0;
    if (!is_kind(item, "NSView")) return 0;
    CGRect f = frame_of(item);
    return top_of(f) + f.size.height / 2 > below ? 1 : -1;
}
/* The main view's own vertical constraints between the two sides gain the row's height. */
static void shift_constraints(id main, CGFloat below, CGFloat grow) {
    if (!MSG(signed char, id, SEL, SEL)(main, S("respondsToSelector:"), S("constraints"))) return;
    id cons = MSG(id, id, SEL)(main, S("constraints"));
    unsigned long k = cons ? count_of(cons) : 0;
    for (unsigned long i = 0; i < k; i++) {
        id con = item_at(cons, i);
        if (MSG(CGFloat, id, SEL)(con, S("multiplier")) != 1) continue;
        int a = side(main, MSG(id, id, SEL)(con, S("firstItem")), MSG(long, id, SEL)(con, S("firstAttribute")), below);
        int b = side(main, MSG(id, id, SEL)(con, S("secondItem")), MSG(long, id, SEL)(con, S("secondAttribute")), below);
        if (!a || !b || a == b) continue;
        /* first = second + constant, downward: the lower item's distance from the upper one grows */
        CGFloat k0 = MSG(CGFloat, id, SEL)(con, S("constant"));
        MSG(void, id, SEL, CGFloat)(con, S("setConstant:"), k0 + (a > 0 ? grow : -grow));
    }
}

int ds_prefpane_add_row(id main) {
    if (!main) return unexpected("no main view");
    if (tagged(main, TAG_LIGHT)) { keep_row(main); return 2; }
    id subs = MSG(id, id, SEL)(main, S("subviews"));
    unsigned long n = subs ? count_of(subs) : 0;
    CGRect mf = frame_of(main);
    g_h = mf.size.height;
    g_flipped = MSG(signed char, id, SEL)(main, S("isFlipped"));

    /* the anchor: the topmost pop-up, which must have two items (Blue, Graphite) */
    id anchor = 0;
    CGRect af = CGRectZero;
    for (unsigned long i = 0; i < n; i++) {
        id v = item_at(subs, i);
        if (!is_kind(v, "NSPopUpButton")) continue;
        CGRect f = frame_of(v);
        if (!anchor || top_of(f) < top_of(af)) { anchor = v; af = f; }
    }
    if (!anchor) return unexpected("no pop-up in the pane");
    long items = MSG(long, id, SEL)(anchor, S("numberOfItems"));
    if (items != 2) {
        char why[80];
        snprintf(why, sizeof why, "its topmost pop-up has %ld items, not 2", items);
        return unexpected(why);
    }
    CGFloat atop = top_of(af), c = atop + af.size.height / 2, below = atop + af.size.height;

    /* Every view stays (its centre at the pop-up's row or above it: side()) or moves down whole
       (below it). One that would move down yet begins in that row or above it, a box or a
       separator beside the pop-up running on down, can be neither. One that stays may reach down
       past the pop-up (a caption on two lines, a label a localization made taller): the row then
       begins under the lowest of them (row_top, below). */
    CGFloat reach = below;
    for (unsigned long i = 0; i < n; i++) {
        CGRect f = frame_of(item_at(subs, i));
        CGFloat top = top_of(f), bottom = top + f.size.height;
        if (top + f.size.height / 2 > below) {
            if (top < below) return unexpected("a view runs across its two-item pop-up's row");
        } else if (bottom > reach) reach = bottom;
    }

    /* its label: the nearest text field to its left, on its line */
    id label = 0;
    CGRect lf = CGRectZero;
    for (unsigned long i = 0; i < n; i++) {
        id v = item_at(subs, i);
        if (!is_kind(v, "NSTextField")) continue;
        CGRect f = frame_of(v);
        CGFloat mid = top_of(f) + f.size.height / 2;
        if (CGRectGetMaxX(f) > af.origin.x + 1 || mid < atop || mid > below) continue;
        if (!label || f.origin.x > lf.origin.x) { label = v; lf = f; }
    }

    CGFloat lmid = label ? top_of(lf) + lf.size.height / 2 - c : 0;   /* the label's line, from the pop-up's */

    Class font_class = (Class)objc_getClass("NSFont");
    id font = label ? MSG(id, id, SEL)(label, S("font")) : 0;
    if (!font) font = MSG(id, Class, SEL, CGFloat)(font_class, S("systemFontOfSize:"), 13);
    id colour = label ? MSG(id, id, SEL)(label, S("textColor")) : 0;
    id lab = text_field(CFSTR("Dark Mode:"), font, colour, TAG_LABEL);
    CGRect f = frame_of(lab);

    /* the row's top (its label's or its radios', whichever is higher) under all that stays */
    CGFloat lab_top = c + ROW_PITCH + lmid - f.size.height / 2, radio_top = c + ROW_PITCH - BUTTON_H / 2;
    CGFloat row_top = lab_top < radio_top ? lab_top : radio_top;
    CGFloat drop = reach > row_top ? ceil(reach - row_top) : 0, grow = ROW_HEIGHT + drop;
    c += drop;

    /* the pane grows; what is below the pop-up's row moves down: by its constraints, where it
       has them (10.9's General pane does), and by its frames (springs off meanwhile) */
    shift_constraints(main, below, grow);
    signed char springs = MSG(signed char, id, SEL)(main, S("autoresizesSubviews"));
    MSG(void, id, SEL, signed char)(main, S("setAutoresizesSubviews:"), 0);
    CGFloat old_h = g_h, new_h = g_h + grow;
    MSG(void, id, SEL, CGSize)(main, S("setFrameSize:"), CGSizeMake(mf.size.width, new_h));
    for (unsigned long i = 0; i < n; i++) {
        id v = item_at(subs, i);
        CGRect f = frame_of(v);
        g_h = old_h;
        CGFloat t = top_of(f);
        if (t + f.size.height / 2 > below) t += grow;
        g_h = new_h;
        place_at(v, f.origin.x, t, f.size.width, f.size.height);
    }
    MSG(void, id, SEL, signed char)(main, S("setAutoresizesSubviews:"), springs);
    g_h = new_h;

    CGFloat small = MSG(CGFloat, Class, SEL)(font_class, S("smallSystemFontSize"));
    id small_font = MSG(id, Class, SEL, CGFloat)(font_class, S("systemFontOfSize:"), small);
    CGFloat rc = c + ROW_PITCH;

    /* "Dark Mode:", right-aligned as the pop-up's label is, on the radios' line */
    CGFloat right = label ? CGRectGetMaxX(lf) : af.origin.x - 4;
    place_at(lab, right - f.size.width, rc + lmid - f.size.height / 2, f.size.width, f.size.height);
    add(main, lab);

    /* Light, Dark, Auto: across, at Mojave's thumbnail pitch, from the pop-up's left edge */
    const CFStringRef titles[3] = { CFSTR("Light"), CFSTR("Dark"), CFSTR("Auto") };
    id radios[3];
    for (int i = 0; i < 3; i++) {
        radios[i] = button(titles[i], NSRadioButton, "dmChoose:", TAG_LIGHT + i);
        f = frame_of(radios[i]);
        place_at(radios[i], af.origin.x + i * RADIO_PITCH, rc - BUTTON_H / 2, f.size.width, BUTTON_H);
        add(main, radios[i]);
    }

    /* Auto's note, under Auto's title, two lines in the small font: what it does, and the place */
    CGRect auto_f = frame_of(radios[2]), tr;
    id cell = MSG(id, id, SEL)(radios[2], S("cell"));
    ((void (*)(CGRect *, id, SEL, CGRect))objc_msgSend_stret)(&tr, cell, S("titleRectForBounds:"),
                                                             CGRectMake(0, 0, auto_f.size.width, auto_f.size.height));
    CGFloat nx = auto_f.origin.x + tr.origin.x - 2, nw = mf.size.width - nx - 20;
    id note = text_field(CFSTR(NOTE_TEXT), small_font, colour, TAG_NOTE);
    place_at(note, nx, c + NOTE_TOP, nw, frame_of(note).size.height);
    add(main, note);
    id place = text_field(CFSTR(""), small_font, colour, TAG_PLACE);
    MSG(void, id, SEL, unsigned long)(MSG(id, id, SEL)(place, S("cell")), S("setLineBreakMode:"), NSLineBreakByTruncatingTail);
    place_at(place, nx, c + NOTE_TOP + NOTE_LINE, nw, frame_of(note).size.height);
    add(main, place);

    /* the checkbox, under the radios at the pop-up's left edge */
    id menu = button(CFSTR("Show Dark Mode in menu bar"), NSSwitchButton, "dmMenu:", TAG_MENU);
    f = frame_of(menu);
    place_at(menu, af.origin.x, c + MENU_CENTRE - BUTTON_H / 2, f.size.width, BUTTON_H);
    add(main, menu);

    keep_row(main);
    if (MSG(signed char, id, SEL, SEL)(main, S("respondsToSelector:"), S("setNeedsLayout:")))
        MSG(void, id, SEL, signed char)(main, S("setNeedsLayout:"), 1);
    MSG(void, id, SEL, signed char)(main, S("setNeedsDisplay:"), 1);
    listen();
    return 1;
}

/* -[LookPref willSelect]: every show of the General pane, before its window is sized for it */
static IMP g_will_select;
static int is_general(id pane) {
    id bundle = MSG(id, id, SEL)(pane, S("bundle"));
    id bid = bundle ? MSG(id, id, SEL)(bundle, S("bundleIdentifier")) : 0;
    return bid && CFEqual((CFStringRef)bid, CFSTR("com.apple.preference.general"));
}
static void will_select(id self, SEL cmd) {
    if (g_will_select) ((void (*)(id, SEL))g_will_select)(self, cmd);
    if (!is_general(self)) return;
    if (ds_prefpane_add_row(MSG(id, id, SEL)(self, S("mainView")))) refresh();
}
int ds_prefpane_hookable(Class k) {
    Method m = k ? class_getInstanceMethod(k, S("willSelect")) : 0;
    if (!m || strcmp(method_getTypeEncoding(m), "v16@0:8") != 0)
        return unexpected("LookPref has no willSelect of the expected kind");
    return 1;
}
static int g_hooked;
static void hook(void) {
    if (g_hooked) return;
    Class k = (Class)objc_getClass("LookPref");
    if (!k) return;   /* its bundle not loaded yet */
    g_hooked = 1;     /* hooked now, or never: a LookPref of another kind is logged once, and left */
    if (!ds_prefpane_hookable(k)) return;
    Method m = class_getInstanceMethod(k, S("willSelect"));
    g_will_select = method_getImplementation(m);   /* LookPref's own, or the inherited one */
    if (!class_addMethod(k, S("willSelect"), (IMP)will_select, "v16@0:8")) method_setImplementation(m, (IMP)will_select);
}
static void hook_main(void *unused) { (void)unused; hook(); }
static void bundle_loaded(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef info) {
    (void)c; (void)o; (void)n; (void)obj; (void)info;
    if (g_hooked) return;
    if (pthread_main_np()) hook();
    else dispatch_async_f(dispatch_get_main_queue(), NULL, hook_main);
}

void ds_prefpane_install(void) {
    static int installed;
    if (installed) return;
    installed = 1;
    hook();
    if (!g_hooked)
        CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), &g_hooked, bundle_loaded,
                                        CFSTR("NSBundleDidLoadNotification"), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
}
