#include "ds_color.h"
#include <objc/runtime.h>
#include <objc/message.h>
#include <pthread.h>
#include <stdio.h>
#include <limits.h>
#include <stdint.h>
#include <string.h>

static id    imm_self(id self, SEL _cmd)        { (void)_cmd; return self; }
static void  imm_release(id self, SEL _cmd)     { (void)self; (void)_cmd; }
static signed char imm_is_equal(id self, SEL _cmd, id other) { (void)_cmd; return self == other; }
static unsigned long imm_hash(id self, SEL _cmd) { (void)_cmd; return (unsigned long)(uintptr_t)self; }
static id    imm_copy_zone(id self, SEL _cmd, void *zone) { (void)_cmd; (void)zone; return self; }
static unsigned long imm_count(id self, SEL _cmd) { (void)self; (void)_cmd; return ULONG_MAX; }

/* Subclass of the colour's concrete class whose retain/release are no-ops. */
static Class immortal_class_for(Class base) {
    char name[256];
    snprintf(name, sizeof name, "DSImmortal_%s", class_getName(base));
    Class c = objc_getClass(name);
    if (c) return c;
    c = objc_allocateClassPair(base, name, 0);
    if (!c) return objc_getClass(name);   /* lost a race: someone registered it */
    class_addMethod(c, sel_registerName("retain"),      (IMP)imm_self,    "@@:");
    class_addMethod(c, sel_registerName("autorelease"), (IMP)imm_self,    "@@:");
    class_addMethod(c, sel_registerName("release"),     (IMP)imm_release, "v@:");
    class_addMethod(c, sel_registerName("retainCount"), (IMP)imm_count,   "Q@:");
    /* immutable: copies are the same object, so identity survives being stored
       in attributed strings (which copy their values) */
    class_addMethod(c, sel_registerName("copy"),         (IMP)imm_self,      "@@:");
    class_addMethod(c, sel_registerName("copyWithZone:"),(IMP)imm_copy_zone, "@@:^v");
    /* equal only to itself, with its own hash: AppKit uniques attribute
       dictionaries by equality, which would otherwise swap our colour for an
       equal plain one and lose the identity drawing code relies on */
    class_addMethod(c, sel_registerName("isEqual:"),     (IMP)imm_is_equal,  "c@:@");
    class_addMethod(c, sel_registerName("hash"),         (IMP)imm_hash,      "Q@:");
    objc_registerClassPair(c);
    return c;
}

enum { CACHE_MAX = 32 };
static struct { ds_rgba key; id obj; } g_cache[CACHE_MAX];
static int g_n = 0;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;

static int same(ds_rgba a, ds_rgba b) { return a.r == b.r && a.g == b.g && a.b == b.b && a.a == b.a; }

id ds_color(ds_rgba c) {
    id found = 0;
    pthread_mutex_lock(&g_lock);
    for (int i = 0; i < g_n; i++)
        if (same(g_cache[i].key, c)) { found = g_cache[i].obj; break; }
    if (!found) {
        id col = ((id (*)(Class, SEL, CGFloat, CGFloat, CGFloat, CGFloat))objc_msgSend)(
            objc_getClass("NSColor"), sel_registerName("colorWithDeviceRed:green:blue:alpha:"),
            c.r, c.g, c.b, c.a);
        if (col) {
            CFRetain((CFTypeRef)col);           /* own it; a GC root under GC */
            Class imm = immortal_class_for(object_getClass(col));
            if (imm) object_setClass(col, imm); /* pending autorelease becomes a no-op */
            if (g_n < CACHE_MAX) { g_cache[g_n].key = c; g_cache[g_n].obj = col; g_n++; }
            /* past CACHE_MAX the object is still immortal, just not reused */
        }
        found = col;
    }
    pthread_mutex_unlock(&g_lock);
    return found;
}

int ds_color_is_ours(id obj) {
    if (!obj) return 0;
    const char *n = class_getName(object_getClass(obj));
    return n && strncmp(n, "DSImmortal_", 11) == 0;
}
