#include "ds_dock.h"
#include "ds_params.h"
#include "ds_rebind.h"
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <objc/runtime.h>
#include <objc/message.h>

#define FIX_ID "dm.dock.v1"
#define GRADIENT_KEY CFSTR("com.apple.MagicMirrorGradient")
/* white (255) to 0.21, black to 0.04: provisional (QUEUE) */
#define DARK_BASE 10
#define DARK_SCALE 0.17

unsigned char ds_dock_dark_level(unsigned char v) {
    return (unsigned char)(DARK_BASE + v * DARK_SCALE + 0.5);
}

CFDictionaryRef ds_dock_mirror_properties(CFDictionaryRef props, int dark) {
    if (!props) return NULL;
    if (!dark || CFGetTypeID(props) != CFDictionaryGetTypeID()) return CFRetain(props);
    CFDataRef gradient = CFDictionaryGetValue(props, GRADIENT_KEY);
    if (!gradient || CFGetTypeID(gradient) != CFDataGetTypeID()) return CFRetain(props);
    CFMutableDataRef mapped = CFDataCreateMutableCopy(NULL, 0, gradient);
    CFMutableDictionaryRef out = mapped ? CFDictionaryCreateMutableCopy(NULL, 0, props) : NULL;
    if (!out) {
        if (mapped) CFRelease(mapped);
        return CFRetain(props);
    }
    UInt8 *b = CFDataGetMutableBytePtr(mapped);
    for (CFIndex i = 0, n = CFDataGetLength(mapped); i < n; i++) b[i] = ds_dock_dark_level(b[i]);
    CFDictionarySetValue(out, GRADIENT_KEY, mapped);
    CFRelease(mapped);
    return out;
}

/* Written on the main thread, read on the Dock's worker thread, which sends
   the bottom shelf: a stale read is one shelf sent in the old mode, and the
   switch's resend follows it. */
static volatile int g_dark;
static int g_installed;
typedef int (*mirror_props_fn)(int, CFDictionaryRef);
static mirror_props_fn g_mirror_props;

static int mirror_props(int cid, CFDictionaryRef props) {
    CFDictionaryRef sent = ds_dock_mirror_properties(props, g_dark);
    int r = g_mirror_props(cid, sent);
    if (sent) CFRelease(sent);
    return r;
}

static int in_dock(void) {
    const char *env = getenv("DM_FIXES_APP");
    if (env) return !strcmp(env, "com.apple.dock");
    CFBundleRef main = CFBundleGetMainBundle();
    CFStringRef id = main ? CFBundleGetIdentifier(main) : NULL;
    return id && CFEqual(id, CFSTR("com.apple.dock"));
}

int ds_dock_enabled(void) { return !ds_params_off(FIX_ID); }

void ds_dock_install(int dark) {
    if (g_installed || !ds_dock_enabled() || !in_dock()) return;
    g_mirror_props = (mirror_props_fn)dlsym(RTLD_DEFAULT, "CGSSetMagicMirrorProperties");
    if (!g_mirror_props) return;
    g_dark = dark;
    g_installed = 1;
    ds_rebind_symbol("CGSSetMagicMirrorProperties", (void *)mirror_props);
}

/* The Dock sends its shelf only when the shelf changes; its floor layers
   (DOCKFloorLayer: the bottom's DOCKGlassFloorLayer, the side's
   DOCKSideGlassFloorLayer) resend it on -forceMirrorUpdate. They are found
   under the layers of the Dock's CAContexts. */
#define MSG(type, obj, sel) ((type (*)(id, SEL))objc_msgSend)((id)(obj), sel_getUid(sel))
static id at(id array, long i) { return ((id (*)(id, SEL, long))objc_msgSend)(array, sel_getUid("objectAtIndex:"), i); }
static void resend_under(id layer, Class floor, SEL resend, int depth) {
    if (!layer || depth > 8) return;
    for (Class k = object_getClass(layer); k; k = class_getSuperclass(k))
        if (k == floor) {
            if (class_respondsToSelector(object_getClass(layer), resend)) MSG(void, layer, "forceMirrorUpdate");
            return;
        }
    id subs = MSG(id, layer, "sublayers");
    for (long i = 0, n = subs ? MSG(long, subs, "count") : 0; i < n; i++) resend_under(at(subs, i), floor, resend, depth + 1);
}
static void resend_shelf(void) {
    Class floor = objc_getClass("DOCKFloorLayer"), contexts = objc_getClass("CAContext");
    if (!floor || !contexts || !class_getClassMethod(contexts, sel_getUid("allContexts"))) return;
    id all = MSG(id, contexts, "allContexts");
    for (long i = 0, n = all ? MSG(long, all, "count") : 0; i < n; i++)
        resend_under(MSG(id, at(all, i), "layer"), floor, sel_getUid("forceMirrorUpdate"), 0);
}

void ds_dock_apply(int dark) {
    dark = dark && ds_dock_enabled();
    if (dark == g_dark) return;
    g_dark = dark;
    if (g_installed) resend_shelf();
}
