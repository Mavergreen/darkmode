#include "ds_toggle.h"
#include <CoreFoundation/CoreFoundation.h>
#include <notify.h>

/* The global domain, the current user's: what `defaults -g` reads and writes. */
#define GLOBAL kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost

static CFStringRef key(const char *k) { return CFStringCreateWithCString(NULL, k, kCFStringEncodingUTF8); }

static int global_sync(void) { return CFPreferencesSynchronize(GLOBAL) ? 0 : 1; }

static CFTypeRef global_get(const char *k) {
    CFStringRef s = key(k);
    CFTypeRef v = CFPreferencesCopyAppValue(s, kCFPreferencesAnyApplication);   /* the search list AppKit walks */
    CFRelease(s);
    return v;
}
static void global_set(const char *k, CFTypeRef v) {
    CFStringRef s = key(k);
    CFPreferencesSetValue(s, v, GLOBAL);
    CFRelease(s);
}

/* true when the global key holds a true boolean/number */
static int global_flag(const char *k) {
    CFTypeRef v = global_get(k);
    int on = 0;
    if (v) {
        if (CFGetTypeID(v) == CFBooleanGetTypeID()) on = CFBooleanGetValue(v);
        else if (CFGetTypeID(v) == CFNumberGetTypeID()) { int n = 0; CFNumberGetValue(v, kCFNumberIntType, &n); on = n != 0; }
        CFRelease(v);
    }
    return on;
}

static void post(void) {
    notify_post(DM_NOTIFY_KEY);
    CFStringRef n = key(DM_THEME_NOTE);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDistributedCenter(), n, NULL, NULL, true);
    CFRelease(n);
}
static int finish(int sync_failed) { post(); return sync_failed; }

int dm_mode_is_dark(void) {
    global_sync();
    CFTypeRef v = global_get(DM_STYLE_KEY);
    int dark = 0;
    if (v) {
        if (CFGetTypeID(v) == CFStringGetTypeID())
            dark = CFStringCompare(v, CFSTR("Dark"), kCFCompareCaseInsensitive) == kCFCompareEqualTo;
        CFRelease(v);
    }
    return dark;
}

int dm_auto_is_on(void) {
    global_sync();
    return global_flag(DM_AUTO_KEY);
}

int dm_menu_shown(void) {
    CFStringRef d = key(DM_DOMAIN), k = key(DM_MENU_KEY);
    CFPreferencesAppSynchronize(d);
    CFTypeRef v = CFPreferencesCopyAppValue(k, d);
    int shown = 1;
    if (v) {
        if (CFGetTypeID(v) == CFBooleanGetTypeID()) shown = CFBooleanGetValue(v);
        else if (CFGetTypeID(v) == CFNumberGetTypeID()) { int n = 1; CFNumberGetValue(v, kCFNumberIntType, &n); shown = n != 0; }
        CFRelease(v);
    }
    CFRelease(d); CFRelease(k);
    return shown;
}

static void set_style(int dark) { global_set(DM_STYLE_KEY, dark ? CFSTR("Dark") : NULL); }

int dm_set_mode(int dark) {
    set_style(dark);
    global_set(DM_AUTO_KEY, NULL);
    return finish(global_sync());
}

int dm_apply_mode(int dark) {
    set_style(dark);
    return finish(global_sync());
}

int dm_set_auto(int on) {
    global_set(DM_AUTO_KEY, on ? kCFBooleanTrue : NULL);
    return finish(global_sync());
}

int dm_set_menu_shown(int on) {
    CFStringRef d = key(DM_DOMAIN), k = key(DM_MENU_KEY);
    CFPreferencesSetAppValue(k, on ? kCFBooleanTrue : kCFBooleanFalse, d);
    int failed = CFPreferencesAppSynchronize(d) ? 0 : 1;
    CFRelease(d); CFRelease(k);
    notify_post(DM_NOTIFY_KEY);   /* ours alone: the theme did not change, so no app is told it did */
    return failed;
}
