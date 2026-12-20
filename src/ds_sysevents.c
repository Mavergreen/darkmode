/* platform: macOS-only -- the payload, in System Events on 10.9 */
#include "ds_sysevents.h"
#include "ds_toggle.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <pthread.h>
#include <string.h>
#include <syslog.h>

#define MSG(ret, ...) ((ret (*)(__VA_ARGS__))objc_msgSend)
static SEL S(const char *name) { return sel_registerName(name); }

/* One line in the system log, the first time only. */
static void unexpected(const char *why) {
    static int logged;
    if (!logged) {
        logged = 1;
        syslog(LOG_NOTICE, "darkmode: System Events: %s: no dark mode there (tell application \"Dark Mode\" still has it)", why);
    }
}

static id get_dark_mode(id self, SEL cmd) {
    (void)self; (void)cmd;
    return (id)(dm_mode_is_dark() ? kCFBooleanTrue : kCFBooleanFalse);
}

/* Cocoa scripting has coerced the value to the property's type (boolean)
   by now: anything else is the script's error, and this is not called. If
   the setting cannot be saved, the script gets an error, not a success. */
static void set_dark_mode(id self, SEL cmd, id value) {
    (void)self; (void)cmd;
    if (!dm_set_mode(value && MSG(signed char, id, SEL)(value, S("boolValue")) ? 1 : 0)) return;
    id command = MSG(id, Class, SEL)((Class)objc_getClass("NSScriptCommand"), S("currentCommand"));
    if (!command) return;
    MSG(void, id, SEL, long)(command, S("setScriptErrorNumber:"), -10000);   /* errAEEventFailed */
    MSG(void, id, SEL, id)(command, S("setScriptErrorString:"),
                           (id)CFSTR("Dark Mode could not save the setting."));
}

/* AppearanceScripting comes with Appearance.prefPane's Appearance.scripting
   bundle: added to now if it is loaded, else when it loads. */
static int g_accessors;
static void add_accessors(void) {
    if (g_accessors) return;
    Class k = (Class)objc_getClass("AppearanceScripting");
    if (!k) return;
    g_accessors = 1;
    class_addMethod(k, S("darkMode"), (IMP)get_dark_mode, "@16@0:8");
    class_addMethod(k, S("setDarkMode:"), (IMP)set_dark_mode, "v24@0:8@16");
}
static void add_main(void *unused) { (void)unused; add_accessors(); }
static void bundle_loaded(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef info) {
    (void)c; (void)o; (void)n; (void)obj; (void)info;
    if (g_accessors) return;
    if (pthread_main_np()) add_accessors();
    else dispatch_async_f(dispatch_get_main_queue(), NULL, add_main);
}

/* The property, from DarkMode.bundle/Contents/Resources/SystemEvents.bundle
   (mipbundle.sh: resources/darkmode-systemevents.sdef, a class extension
   of 10.9's own class under Mojave's code, thme), through the public
   -[NSScriptSuiteRegistry loadSuitesFromBundle:], once System Events has
   finished launching: made any earlier (inside -[NSApplication init], where
   MIP loads the payload), the registry maps appearance preferences to
   another class's description and the whole class stops answering
   (applescript-test.sh's sysevents_dictionary). The event that launched
   System Events is handled after this. */
static void add_term(void) {
    static int added;
    if (added) return;
    added = 1;
    Dl_info info;
    char path[1024];
    char *macos;
    if (!dladdr((void *)add_term, &info) || !info.dli_fname ||
        strlcpy(path, info.dli_fname, sizeof path) >= sizeof path || !(macos = strstr(path, "/Contents/MacOS/"))) {
        unexpected("the payload's bundle not found");
        return;
    }
    *macos = 0;
    if (strlcat(path, "/Contents/Resources/SystemEvents.bundle", sizeof path) >= sizeof path) {
        unexpected("the payload's bundle path too long");
        return;
    }
    CFStringRef where = CFStringCreateWithCString(NULL, path, kCFStringEncodingUTF8);
    id bundle = where ? MSG(id, Class, SEL, id)((Class)objc_getClass("NSBundle"), S("bundleWithPath:"), (id)where) : 0;
    if (where) CFRelease(where);
    Class rc = (Class)objc_getClass("NSScriptSuiteRegistry");
    id reg = rc ? MSG(id, Class, SEL)(rc, S("sharedScriptSuiteRegistry")) : 0;
    if (!bundle || !reg) {
        unexpected(bundle ? "no scripting registry" : "no SystemEvents.bundle in the payload's bundle");
        return;
    }
    /* Public, so no private method to be missing. An sdef it cannot read, malformed or naming
       no such class, it logs (".sdef error", ".sdef warning") and skips, raising nothing: tried
       on 10.9, System Events' own terms answering after. tests/host-test.sh validates this one
       against sdef.dtd, so it never ships so. */
    MSG(void, id, SEL, id)(reg, S("loadSuitesFromBundle:"), bundle);
    id cd = MSG(id, id, SEL, unsigned int)(reg, S("classDescriptionWithAppleEventCode:"), 'apro');
    id key = cd ? MSG(id, id, SEL, unsigned int)(cd, S("keyWithAppleEventCode:"), 'thme') : 0;
    if (!key || !CFEqual((CFStringRef)key, CFSTR("darkMode"))) unexpected("the registry did not take the property");
}
static void launched(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef info) {
    (void)c; (void)o; (void)n; (void)obj; (void)info;
    add_term();
}

void ds_sysevents_install(void) {
    static int installed;
    if (installed) return;
    installed = 1;
    add_accessors();
    if (!g_accessors)
        CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), &g_accessors, bundle_loaded,
                                        CFSTR("NSBundleDidLoadNotification"), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    /* loaded after launch (not MIP's way, but cheap to allow): now */
    id *nsapp = (id *)dlsym(RTLD_DEFAULT, "NSApp");
    if (nsapp && *nsapp && MSG(signed char, id, SEL)(*nsapp, S("isRunning"))) add_term();
    else CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), &installed, launched,
                                         CFSTR("NSApplicationDidFinishLaunchingNotification"), NULL,
                                         CFNotificationSuspensionBehaviorDeliverImmediately);
}
