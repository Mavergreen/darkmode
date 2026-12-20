#include "ds_webview.h"
#include "ds_paint.h"      /* ds_is_active */
#include "ds_params.h"     /* this app's rows */
#include <CoreFoundation/CoreFoundation.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <string.h>
#include <stdio.h>
#include <dlfcn.h>

#define MSG(ret, ...) ((ret (*)(__VA_ARGS__))objc_msgSend)

/* Web views whose pages go dark, by class (a subclass counts): fix
   dm.webview.listed.v1, rows {class} from this app's record (via ds_params). */
#define LISTED_FIX "dm.webview.listed.v1"
static Class listed_class(unsigned i) {
    const char *n = ds_params_get(LISTED_FIX, i, "class");
    return n ? objc_getClass(n) : (Class)0;
}

/* The page with its lightness inverted and its hue turned back: white to
   about 0.118 on screen (the window's grey), black text light, a blue link
   stays blue. */
static const char g_css[] =
    "html{-webkit-filter:invert(0.91) hue-rotate(180deg) !important;"
    "background-color:#fff !important}";

/* kept on the preferences: their own enabled flag and location, while ours */
static char k_own_on, k_own_url;

/* WebKit takes a user style sheet from a file, not a data: URL. Written
   once into the app's own temporary directory, which a sandboxed app
   (Dictionary) can read. */
static id css_url(void) {
    static id url;
    if (url) return url;
    typedef id (*tmp_fn)(void);
    tmp_fn tmp = (tmp_fn)dlsym(RTLD_DEFAULT, "NSTemporaryDirectory");
    id dir = tmp ? tmp() : (id)0;
    const char *d = dir ? MSG(const char *, id, SEL)(dir, sel_registerName("fileSystemRepresentation")) : 0;
    if (!d) return (id)0;
    char path[1024];
    snprintf(path, sizeof path, "%s/darkmode-web.css", d);
    FILE *f = fopen(path, "w");
    if (!f) return (id)0;
    int ok = fputs(g_css, f) >= 0;
    if (fclose(f) != 0 || !ok) return (id)0;
    url = (id)CFURLCreateFromFileSystemRepresentation(0, (const UInt8 *)path, (CFIndex)strlen(path), 0);   /* immortal */
    return url;
}

static int listed(id v) {
    for (unsigned i = 0; i < ds_params_rows(LISTED_FIX); i++) {
        Class c = listed_class(i);
        if (c && MSG(char, id, SEL, Class)(v, sel_registerName("isKindOfClass:"), c)) return 1;
    }
    return 0;
}

static void apply_to(id web) {
    id prefs = MSG(id, id, SEL)(web, sel_registerName("preferences"));
    if (!prefs) return;
    SEL en = sel_registerName("userStyleSheetEnabled"), sen = sel_registerName("setUserStyleSheetEnabled:"),
        loc = sel_registerName("userStyleSheetLocation"), sloc = sel_registerName("setUserStyleSheetLocation:");
    id saved = objc_getAssociatedObject(prefs, &k_own_on);
    if (ds_is_active()) {
        if (!css_url()) return;
        if (!saved) {
            char on = MSG(char, id, SEL)(prefs, en);
            objc_setAssociatedObject(prefs, &k_own_on, on ? (id)kCFBooleanTrue : (id)kCFBooleanFalse, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(prefs, &k_own_url, MSG(id, id, SEL)(prefs, loc), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        MSG(void, id, SEL, id)(prefs, sloc, css_url());
        MSG(void, id, SEL, char)(prefs, sen, 1);
    } else if (saved) {
        MSG(void, id, SEL, id)(prefs, sloc, objc_getAssociatedObject(prefs, &k_own_url));
        MSG(void, id, SEL, char)(prefs, sen, saved == (id)kCFBooleanTrue);
        objc_setAssociatedObject(prefs, &k_own_on, 0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(prefs, &k_own_url, 0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void walk(id v) {
    if (!v) return;
    if (listed(v)) { apply_to(v); return; }
    id subs = MSG(id, id, SEL)(v, sel_registerName("subviews"));
    unsigned long n = subs ? MSG(unsigned long, id, SEL)(subs, sel_registerName("count")) : 0;
    for (unsigned long j = 0; j < n; j++) walk(MSG(id, id, SEL, unsigned long)(subs, sel_registerName("objectAtIndex:"), j));
}

void ds_webview_apply(void) {
    ds_params_load();
    int any = 0;
    for (unsigned i = 0; i < ds_params_rows(LISTED_FIX); i++) any |= listed_class(i) != 0;
    Class appc = objc_getClass("NSApplication");
    if (!any || !appc) return;
    id app = MSG(id, Class, SEL)(appc, sel_registerName("sharedApplication"));
    id wins = app ? MSG(id, id, SEL)(app, sel_registerName("windows")) : (id)0;
    unsigned long n = wins ? MSG(unsigned long, id, SEL)(wins, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < n; i++)
        walk(MSG(id, id, SEL)(MSG(id, id, SEL, unsigned long)(wins, sel_registerName("objectAtIndex:"), i), sel_registerName("contentView")));
}
