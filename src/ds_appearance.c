/* platform: macOS-only -- the payload, in apps on 10.9 */
#include "ds_appearance.h"
#include "ds_params.h"
#include <CoreFoundation/CoreFoundation.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <objc/objc-auto.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>

#define MSG(ret, ...) ((ret (*)(__VA_ARGS__))objc_msgSend)
static SEL S(const char *name) { return sel_registerName(name); }

#define GETTER_ENC "@16@0:8"
#define DARK_AQUA CFSTR("NSAppearanceNameDarkAqua")

static int g_state;      /* 0 not tried, 1 installed, -1 inert */
static int g_dark;       /* written on the main thread only */
/* While a switch is announced (main thread): the objects already told answer the new mode, the
   rest still the old (g_dark), so each observer's will-change sees the old answer and its
   did-change the new, one object at a time as Mojave sends them. */
static CFMutableSetRef g_told;
static id g_standin;     /* never released: alloc/init's +1 owns it without GC; under GC that is
                            no root, so a CFRetain makes one */
static Class g_appearance;
static IMP g_view_orig, g_window_orig;

/* the mode <o> answers: during an announcement, the new one once <o> has been told */
static int dark_for(id o) {
    return pthread_main_np() && g_told && CFSetContainsValue(g_told, o) ? !g_dark : g_dark;
}

/* Whether the stand-in in <v>'s cache was set: on <v>, a superview or its window (an app's
   `x.appearance = y.effectiveAppearance` while dark stores the stand-in there, and the subtree
   stays dark, as on Mojave). If not, <v> took it from a superview's answer when it recached
   (10.9 asks the superviews, through this getter, where the window has a custom appearance in a
   subview): that is "nothing set", and follows the mode. */
static int standin_set_above(id v) {
    SEL own = S("appearance"), up = S("superview");
    for (id x = v; x; x = MSG(id, id, SEL)(x, up)) {
        id a = MSG(id, id, SEL)(x, own);
        if (a) return a == g_standin;   /* the closest one set is the one inherited */
    }
    id w = MSG(id, id, SEL)(v, S("window"));
    return w && MSG(id, id, SEL)(w, own) == g_standin;
}

/* 10.9 ends both getters in nil when nothing is set (the survey): there, dark answers the stand-in. */
static id view_effective(id self, SEL _cmd) {
    id a = ((id (*)(id, SEL))g_view_orig)(self, _cmd);
    if (a == g_standin && !standin_set_above(self)) a = 0;
    return (!a && dark_for(self)) ? g_standin : a;
}
static id window_effective(id self, SEL _cmd) {
    id a = ((id (*)(id, SEL))g_window_orig)(self, _cmd);
    return (!a && dark_for(self)) ? g_standin : a;
}
/* the app's own appearance when it has one (10.14's -[NSApplication appearance]); else the mode's */
static id app_effective(id self, SEL _cmd) {
    (void)_cmd;
    id own = class_respondsToSelector(object_getClass(self), S("appearance")) ? MSG(id, id, SEL)(self, S("appearance")) : 0;
    if (own) return own;
    return dark_for(self) ? g_standin : MSG(id, Class, SEL)(g_appearance, S("_defaultAppearance"));
}
/* Mojave's: the receiver's own name if offered, else nil (no fallback across families) */
static id best_match(id self, SEL _cmd, id names) {
    (void)_cmd;
    id name = MSG(id, id, SEL)(self, S("name"));
    return name && MSG(signed char, id, SEL, id)(names, S("containsObject:"), name) ? name : 0;
}
/* 10.9's current appearance: while a view draws, its effectiveAppearance (through the getter
   above, so the stand-in when dark; measured, it_appearance's current_drawing_in_drawrect) */
static id current_drawing(id self, SEL _cmd) {
    (void)_cmd;
    return MSG(id, id, SEL)(self, S("currentAppearance"));
}
/* Not exception-safe: a block that raises leaves <self> current (pure C cannot @finally; the
   payload is built without -fexceptions, so no cleanup runs while unwinding). */
static void perform_as_current(id self, SEL _cmd, void (^block)(void)) {
    (void)_cmd;
    id prev = MSG(id, Class, SEL)(g_appearance, S("currentAppearance"));
    if (prev) CFRetain((CFTypeRef)prev);
    MSG(void, Class, SEL, id)(g_appearance, S("setCurrentAppearance:"), self);
    if (block) block();
    MSG(void, Class, SEL, id)(g_appearance, S("setCurrentAppearance:"), prev);
    if (prev) CFRelease((CFTypeRef)prev);
}
static id standin_name(id self, SEL _cmd) { (void)self; (void)_cmd; return (id)DARK_AQUA; }

static int inert(const char *what) {
    syslog(LOG_NOTICE, "darkmode: appearance: %s: nothing answered (apps see 10.9's own)", what);
    return 0;
}

/* <m> takes and returns <types> (an encoding without its offsets: "@@:" for "@16@0:8") */
static int types_are(Method m, const char *types) {
    const char *e = method_getTypeEncoding(m);
    for (; e && *e; e++) {
        if (*e >= '0' && *e <= '9') continue;
        if (*e != *types++) return 0;
    }
    return e && !*types;
}

/* <k>'s own -<sel> returning an object (not one it inherits: replacing that would replace the
   superclass's, for every subclass) */
static Method own_getter(Class k, const char *name) {
    SEL sel = S(name);
    Method m = k ? class_getInstanceMethod(k, sel) : 0;
    if (!m || !types_are(m, "@@:")) return 0;
    Class sup = class_getSuperclass(k);
    return sup && method_getImplementation(m) == class_getMethodImplementation(sup, sel) ? 0 : m;
}

/* An NSAquaAppearance (the default's class) named Dark Aqua, initialised as Aqua on the
   default's own renderer: the default in all but its name
   (docs/surveys/2026-12-appearance/standin-proof.m). Not -initWithAppearanceNamed:bundle:nil,
   which finds Aqua only in a process with no app bundle (a tool, a test) and returns nil in every
   app (measured on 10.9.5: Stickies, Paseo). The renderer is retained while the stand-in holds it
   and released with it (measured: balanced). Both private methods must have the types measured,
   and the stand-in must end up with the default's renderer and catalog. When it is not the
   default, nothing is left behind: the instance released and the class disposed of (under GC the
   instance is collected later, so the class stays, unused). Returns NULL with the stand-in in
   <*out>, or what failed (for inert's one log line: the only diagnostic on another 10.9 build). */
#define RENDERER_ENC "^{OpaqueCUIRendererRef=}@:"
#define INIT_ENC "@@:^{OpaqueCUIRendererRef=}@"
static const char *make_standin(id def, id *out) {
    Class aqua = object_getClass(def), sub = (Class)objc_getClass("DSAppearanceDarkAqua");
    Method rm = class_getInstanceMethod(aqua, S("_coreUIRenderer")), im = class_getInstanceMethod(aqua, S("_initWithCoreUIRenderer:name:"));
    if (!rm || !im || !types_are(rm, RENDERER_ENC) || !types_are(im, INIT_ENC))
        return "the stand-in: -_coreUIRenderer or -_initWithCoreUIRenderer:name: is missing or of another kind";
    void *renderer = MSG(void *, id, SEL)(def, S("_coreUIRenderer"));
    if (!renderer) return "the stand-in: the default appearance has no renderer";
    int made = 0;
    if (!sub && (sub = objc_allocateClassPair(aqua, "DSAppearanceDarkAqua", 0))) {
        class_addMethod(sub, S("name"), (IMP)standin_name, GETTER_ENC);
        objc_registerClassPair(sub);
        made = 1;
    }
    if (!sub) return "the stand-in: its class could not be made";
    if (class_getSuperclass(sub) != aqua) return "the stand-in: a DSAppearanceDarkAqua already there is not the default's subclass";
    id s = MSG(id, id, SEL, void *, id)(MSG(id, Class, SEL)(sub, S("alloc")), S("_initWithCoreUIRenderer:name:"), renderer, (id)CFSTR("NSAppearanceNameAqua"));
    const char *why = !s ? "the stand-in: its init returned nil"
        : !MSG(signed char, id, SEL)(s, S("_isDefaultAppearance")) ? "the stand-in is not the default Aqua (_isDefaultAppearance NO)"
        : MSG(void *, id, SEL)(s, S("_coreUIRenderer")) != renderer ? "the stand-in is not the default Aqua (another renderer)"
        : MSG(id, id, SEL)(s, S("_coreUICatalog")) != MSG(id, id, SEL)(def, S("_coreUICatalog")) ? "the stand-in is not the default Aqua (another catalog)"
        : getenv("DM_APPEARANCE_TEST_NOT_DEFAULT") ? "the stand-in is not the default Aqua (as the test asked)"   /* test only */
        : NULL;
    if (!why) { *out = s; return NULL; }
    if (s) MSG(void, id, SEL)(s, S("release"));
    if (made && !objc_collectingEnabled()) objc_disposeClassPair(sub);
    return why;
}

static int install(void) {
    /* test only: look the getters up under a name 10.9 does not have */
    const char *eff = getenv("DM_APPEARANCE_TEST_MISSING") ? "dmMissingEffectiveAppearance" : "effectiveAppearance";
    Class appearance = (Class)objc_getClass("NSAppearance"), app = (Class)objc_getClass("NSApplication");
    if (!appearance || !app) return inert("no NSAppearance or NSApplication");
    Method view = own_getter((Class)objc_getClass("NSView"), eff), window = own_getter((Class)objc_getClass("NSWindow"), eff);
    if (!view || !window) return inert("no -[NSView effectiveAppearance] or -[NSWindow effectiveAppearance] of the expected kind");
    Method recaulk = class_getInstanceMethod(app, S("effectiveAppearance"));
    if (recaulk && !types_are(recaulk, "@@:")) return inert("an -[NSApplication effectiveAppearance] of another kind");
    const char *need[] = { "_defaultAppearance", "currentAppearance", "setCurrentAppearance:" };
    for (size_t i = 0; i < sizeof need / sizeof *need; i++)
        if (!class_getClassMethod(appearance, S(need[i]))) return inert("NSAppearance lacks +_defaultAppearance, +currentAppearance or +setCurrentAppearance:");
    id def = MSG(id, Class, SEL)(appearance, S("_defaultAppearance"));
    const char *inst[] = { "name", "_initWithCoreUIRenderer:name:", "_coreUIRenderer", "_isDefaultAppearance", "_coreUICatalog" };
    for (size_t i = 0; def && i < sizeof inst / sizeof *inst; i++)
        if (!class_respondsToSelector(object_getClass(def), S(inst[i]))) def = 0;
    if (!def) return inert("the default appearance is not the Aqua measured");
    id standin = 0;
    const char *why = make_standin(def, &standin);
    if (why) return inert(why);

    g_standin = standin;
    CFRetain((CFTypeRef)g_standin);   /* the root under GC (g_standin) */
    g_appearance = appearance;
    g_view_orig = method_setImplementation(view, (IMP)view_effective);
    g_window_orig = method_setImplementation(window, (IMP)window_effective);
    if (!class_addMethod(app, S("effectiveAppearance"), (IMP)app_effective, GETTER_ENC))   /* Recaulk's */
        method_setImplementation(recaulk, (IMP)app_effective);
    class_addMethod(appearance, S("bestMatchFromAppearancesWithNames:"), (IMP)best_match, "@24@0:8@16");
    class_addMethod(object_getClass((id)appearance), S("currentDrawingAppearance"), (IMP)current_drawing, GETTER_ENC);
    class_addMethod(appearance, S("performAsCurrentDrawingAppearance:"), (IMP)perform_as_current, "v24@0:8@?16");
    return 1;
}

int ds_appearance_install(void) {
    if (!g_state) g_state = install() ? 1 : -1;
    return g_state == 1;
}

/* Mojave's announcement for one object: KVO will-change, the object told (its answer flips),
   did-change; where a view's answer changed, a redraw and its viewDidChangeEffectiveAppearance. */
static void tell(id o, int view) {
    SEL eff = S("effectiveAppearance");
    id key = (id)CFSTR("effectiveAppearance");
    id before = view ? MSG(id, id, SEL)(o, eff) : 0;
    MSG(void, id, SEL, id)(o, S("willChangeValueForKey:"), key);
    CFSetAddValue(g_told, o);
    MSG(void, id, SEL, id)(o, S("didChangeValueForKey:"), key);
    if (!view || MSG(id, id, SEL)(o, eff) == before) return;
    MSG(void, id, SEL, signed char)(o, S("setNeedsDisplay:"), 1);
    if (MSG(signed char, id, SEL, SEL)(o, S("respondsToSelector:"), S("viewDidChangeEffectiveAppearance")))
        MSG(void, id, SEL)(o, S("viewDidChangeEffectiveAppearance"));
}

/* <list> (an NSArray, copied: a callback may change the original), each through <each> */
static void each_of(id list, void (*each)(id)) {
    id copy = MSG(id, id, SEL)(list, S("copy"));
    unsigned long n = MSG(unsigned long, id, SEL)(copy, S("count"));
    for (unsigned long i = 0; i < n; i++) each(MSG(id, id, SEL, unsigned long)(copy, S("objectAtIndex:"), i));
    MSG(void, id, SEL)(copy, S("release"));
}

/* a view, then its subviews depth first */
static void tell_view(id v) {
    tell(v, 1);
    each_of(MSG(id, id, SEL)(v, S("subviews")), tell_view);
}

/* a window, then its views from the top (the frame view, above the content view) */
static void tell_window(id w) {
    tell(w, 0);
    id top = MSG(id, id, SEL)(w, S("contentView"));
    id frame = top ? MSG(id, id, SEL)(top, S("superview")) : 0;
    if (frame) top = frame;
    if (top) tell_view(top);
}

/* Mojave's order: the app, then each window (ordered in or not) followed by its views. */
static void announce(int dark) {
    id app = MSG(id, Class, SEL)((Class)objc_getClass("NSApplication"), S("sharedApplication"));
    g_told = CFSetCreateMutable(NULL, 0, NULL);
    tell(app, 0);
    each_of(MSG(id, id, SEL)(app, S("windows")), tell_window);
    g_dark = dark;
    CFRelease(g_told);
    g_told = 0;
}

/* announcements in a row for one switch: more means observers keep switching back and forth */
#define MAX_ANNOUNCEMENTS 8

void ds_appearance_set_dark(int dark) {
    static int wanted;   /* the latest mode asked for (main thread) */
    if (!pthread_main_np()) {
        /* all the state is the main thread's: the switch happens there, from the main run loop's
           common modes, not the main queue, which a modal loop inside one of its blocks can hold
           (as darkmode_payload.c's mode_changed does) */
        CFRunLoopRef main = CFRunLoopGetMain();
        int d = dark != 0;
        CFRunLoopPerformBlock(main, kCFRunLoopCommonModes, ^{ ds_appearance_set_dark(d); });
        CFRunLoopWakeUp(main);
        return;
    }
    wanted = dark != 0;
    if (g_told) return;   /* asked again from inside an announcement: that one's loop below sees it */
    for (int n = 0; wanted != g_dark; n++) {
        if (g_state != 1) { g_dark = wanted; break; }
        if (n == MAX_ANNOUNCEMENTS) {
            syslog(LOG_NOTICE, "darkmode: appearance: the mode was switched again while announced %d times in a row: stopped at %s",
                   MAX_ANNOUNCEMENTS, g_dark ? "dark" : "light");
            break;
        }
        announce(wanted);
    }
}

int ds_appearance_start(int dark) {
    if (!ds_params_answers()) return 0;
    ds_appearance_set_dark(dark);   /* before install: only recorded, so nothing is announced */
    return ds_appearance_install();
}

int ds_appearance_is_dark_answer(void) { return g_dark; }
