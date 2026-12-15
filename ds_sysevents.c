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

/* Mojave's property, in a class extension of 10.9's own class: its code is
   Mojave's (thme), so a script compiled there sends what this answers. */
static const char SDEF[] =
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
    "<!DOCTYPE dictionary SYSTEM \"file://localhost/System/Library/DTDs/sdef.dtd\">\n"
    "<dictionary title=\"Dark Mode\">\n"
    " <suite name=\"Dark Mode Suite\" code=\"DMsu\" description=\"Dark Mode, as Mojave has it\">\n"
    "  <class-extension extends=\"appearance preferences object\">\n"
    "   <property name=\"dark mode\" code=\"thme\" type=\"boolean\""
    " description=\"Is Dark Mode on? Setting it is a choice by hand: Auto turns off.\">\n"
    "    <cocoa key=\"darkMode\"/>\n"
    "   </property>\n"
    "  </class-extension>\n"
    " </suite>\n"
    "</dictionary>\n";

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
   by now: anything else is the script's error, and this is not called. */
static void set_dark_mode(id self, SEL cmd, id value) {
    (void)self; (void)cmd;
    dm_set_mode(value && MSG(signed char, id, SEL)(value, S("boolValue")) ? 1 : 0);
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

/* The property, added to the scripting registry once System Events has
   finished launching: made any earlier (inside -[NSApplication init], where
   MIP loads the payload), the registry maps appearance preferences to
   another class's description and the whole class stops answering. The
   event that launched System Events is handled after this. */
static void add_term(void) {
    static int added;
    if (added) return;
    added = 1;
    Class rc = (Class)objc_getClass("NSScriptSuiteRegistry");
    id reg = rc ? MSG(id, Class, SEL)(rc, S("sharedScriptSuiteRegistry")) : 0;
    SEL load = S("_loadSuitesFromSDEFData:bundle:");
    if (!reg || !MSG(signed char, id, SEL, SEL)(reg, S("respondsToSelector:"), load)) {
        unexpected("no scripting registry that loads an sdef");
        return;
    }
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)SDEF, (CFIndex)strlen(SDEF));
    if (!data) return;
    id main = MSG(id, Class, SEL)((Class)objc_getClass("NSBundle"), S("mainBundle"));
    MSG(void, id, SEL, id, id)(reg, load, (id)data, main);
    CFRelease(data);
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
