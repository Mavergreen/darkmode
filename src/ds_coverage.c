#include "ds_coverage.h"
#include "ds_toggle.h"     /* DM_COVERAGE_FILE */
#include <objc/runtime.h>
#include <objc/message.h>
#include <stdio.h>
#include <stdlib.h>        /* getenv */
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>      /* mkdir */
#include <pthread.h>
#include <dlfcn.h>
#include <CoreFoundation/CoreFoundation.h>

static FILE *g_log = NULL;   /* non-NULL only when coverage active */

int ds_coverage_active(void){ return g_log != NULL; }

void ds_coverage_init(void){
    if (access(DM_COVERAGE_FILE, F_OK) != 0) return;   /* flag absent -> inert */
    /* Write under $TMPDIR, not a hardcoded /tmp: sandboxed apps (TextEdit and
       most modern apps) can only write inside their container, and $TMPDIR points
       there. The log line records the resolved path so it can be found. */
    const char *tmp = getenv("TMPDIR");
    if (!tmp || !*tmp) tmp = "/tmp/";
    size_t len = strlen(tmp);
    const char *sep = (len && tmp[len - 1] == '/') ? "" : "/";
    char path[1024];
    snprintf(path, sizeof path, "%s%sdm-coverage-%d.log", tmp, sep, (int)getpid());
    ds_coverage_open(path);
}

/* "<DS_VIEWTREE_NOTE>.<pid>": load the probe and dump the view tree. On the
   main thread's run loop, where the observer was added (the constructor's). */
static void viewtree_note(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef info){
    (void)c; (void)o; (void)n; (void)obj; (void)info;
    const char *path = getenv("DM_VIEWTREE_DYLIB");
    void *h = dlopen(path && *path ? path : DS_VIEWTREE_DYLIB, RTLD_NOW);
    void (*dump)(void) = h ? (void (*)(void))dlsym(h, "viewtree_dump") : 0;
    if (g_log) { fprintf(g_log, "VIEWTREE %s\n", dump ? "dumped" : dlerror()); fflush(g_log); }
    if (dump) dump();
}

void ds_coverage_open(const char *path){
    if (g_log) return;
    g_log = fopen(path, "a");
    if (!g_log) return;
    fprintf(g_log, "# coverage pid=%d path=%s\n", (int)getpid(), path); fflush(g_log);
    char name[128];
    snprintf(name, sizeof name, "%s.%d", DS_VIEWTREE_NOTE, (int)getpid());
    CFStringRef n = CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
    if (n) {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDistributedCenter(), &g_log, viewtree_note, n, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFRelease(n);
    }
}

void ds_coverage_cuidraw(const char *widget, int treated){
    if (!g_log || !widget) return;
    fprintf(g_log, "CUIDRAW widget=%s treat=%s\n", widget, treated ? "THEMED" : "PASS");
    fflush(g_log);
}

#define MAXART 256
/* Apps draw off the main thread too: the table is read and claimed under a
   lock. Once it is full every draw returns at once, without a scan. */
static char g_art[MAXART][160]; static volatile int g_nart = 0;
static pthread_mutex_t g_art_lock = PTHREAD_MUTEX_INITIALIZER;
static int art_key(const char *widget, const char *state, char *key, size_t n) {
    return snprintf(key, n, "%s-%s", widget, state && *state ? state : "normal") < (int)n;
}
static int art_seen(const char *key) {   /* call with the lock held */
    for (int i = 0; i < g_nart; i++) if (strcmp(g_art[i], key) == 0) return 1;
    return 0;
}
int ds_coverage_wants_art(const char *widget, const char *state){
    char key[160];
    if (!g_log || g_nart >= MAXART || !widget || !art_key(widget, state, key, sizeof key)) return 0;
    pthread_mutex_lock(&g_art_lock);
    int want = g_nart < MAXART && !art_seen(key);
    pthread_mutex_unlock(&g_art_lock);
    return want;
}
void ds_coverage_widget_art(const char *widget, const char *state, CGImageRef art){
    char key[160], dir[1024], path[1200];
    if (!art || !g_log || g_nart >= MAXART || !widget || !art_key(widget, state, key, sizeof key)) return;
    pthread_mutex_lock(&g_art_lock);
    int mine = g_nart < MAXART && !art_seen(key);
    if (mine) { strcpy(g_art[g_nart], key); g_nart++; }
    pthread_mutex_unlock(&g_art_lock);
    if (!mine) return;
    const char *tmp = getenv("TMPDIR");
    if (!tmp || !*tmp) tmp = "/tmp";
    snprintf(dir, sizeof dir, "%s/dm-widgets", tmp);
    mkdir(dir, 0755);
    snprintf(path, sizeof path, "%s/%s.png", dir, key);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, (CFIndex)strlen(path), false);
    CGImageDestinationRef d = url ? CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, NULL) : NULL;
    if (d) { CGImageDestinationAddImage(d, art, NULL); CGImageDestinationFinalize(d); CFRelease(d); }
    if (url) CFRelease(url);
    fprintf(g_log, "WIDGETART %s %s\n", key, path); fflush(g_log);
}

/* ---- NSColor semantic-query instrumentation (log-and-passthrough) ---- */
/* One shared IMP recovers its selector from _cmd, so a single function serves all. */
#define MAXSEL 64
static SEL g_sel[MAXSEL]; static IMP g_selorig[MAXSEL]; static int g_selhandled[MAXSEL]; static int g_nsel = 0;

static id imp_color_log(id self, SEL _cmd){
    for (int i = 0; i < g_nsel; i++) if (g_sel[i] == _cmd){
        if (g_log){ fprintf(g_log, "NSCOLOR sel=%s handled=%d\n", sel_getName(_cmd), g_selhandled[i]); fflush(g_log); }
        return ((id(*)(id,SEL))g_selorig[i])(self, _cmd);
    }
    return (id)0;
}

/* colours the engine themes -> handled=1: the ds_syscolor table (resolved
   dark while drawing) plus the class swaps kept in ds_textcolor.c */
static int is_handled(const char *name){
    static const char *H[] = {
        "textColor","controlTextColor","headerTextColor","selectedTextColor",
        "selectedControlTextColor","windowFrameTextColor","textBackgroundColor",
        "controlBackgroundColor","selectedTextBackgroundColor","selectedControlColor",
        "disabledControlTextColor","gridColor","secondarySelectedControlColor",
        "windowBackgroundColor","controlColor", (void*)0 };
    for (const char **p = H; *p; ++p) if (strcmp(name, *p) == 0) return 1;
    return 0;
}

static void wrap_color(const char *name){
    if (g_nsel >= MAXSEL) return;
    Class cls = objc_getClass("NSColor");
    if (!cls) return;
    SEL sel = sel_registerName(name);
    Method m = class_getClassMethod(cls, sel);
    if (!m) return;                     /* selector absent on this OS -> skip */
    g_sel[g_nsel] = sel;
    g_selorig[g_nsel] = method_getImplementation(m);
    g_selhandled[g_nsel] = is_handled(name);
    method_setImplementation(m, (IMP)imp_color_log);
    g_nsel++;
}

/* ---- view-tree walk ---- */
static const char *g_seen[512]; static int g_nseen = 0;
static int seen_class(const char *cn){
    for (int i=0;i<g_nseen;i++) if (strcmp(g_seen[i], cn)==0) return 1;
    if (g_nseen < 512) g_seen[g_nseen++] = cn;   /* class-name strings are static/interned */
    return 0;
}
static int view_affected(const char *cn){
    return strstr(cn,"TableView")||strstr(cn,"OutlineView")||strstr(cn,"ScrollView")||
           strstr(cn,"ClipView")||strstr(cn,"ThemeFrame")||strstr(cn,"NSBox");
}
static void walk(id v){
    if (!v) return;
    const char *cn = object_getClassName(v);
    if (cn && !seen_class(cn) && g_log){
        fprintf(g_log, "VIEW class=%s affected=%d\n", cn, view_affected(cn)); fflush(g_log);
    }
    id subs = ((id(*)(id,SEL))objc_msgSend)(v, sel_registerName("subviews"));
    if (!subs) return;
    unsigned long n = ((unsigned long(*)(id,SEL))objc_msgSend)(subs, sel_registerName("count"));
    SEL at = sel_registerName("objectAtIndex:");
    for (unsigned long i=0;i<n;i++) walk(((id(*)(id,SEL,unsigned long))objc_msgSend)(subs, at, i));
}

void ds_coverage_walk_views(void){
    if (!g_log) return;
    Class appc = objc_getClass("NSApplication");
    if (!appc) return;
    id app = ((id(*)(Class,SEL))objc_msgSend)(appc, sel_registerName("sharedApplication"));
    if (!app) return;
    id wins = ((id(*)(id,SEL))objc_msgSend)(app, sel_registerName("windows"));
    if (!wins) return;
    unsigned long n = ((unsigned long(*)(id,SEL))objc_msgSend)(wins, sel_registerName("count"));
    SEL at = sel_registerName("objectAtIndex:"), cv = sel_registerName("contentView");
    for (unsigned long i=0;i<n;i++){
        id w = ((id(*)(id,SEL,unsigned long))objc_msgSend)(wins, at, i);
        id c = w ? ((id(*)(id,SEL))objc_msgSend)(w, cv) : (id)0;
        walk(c);
    }
}

void ds_coverage_install(void){
    if (!g_log) return;
    static const char *COLORS[] = {
        "controlTextColor","textColor","headerTextColor","selectedControlTextColor",
        "disabledControlTextColor","windowBackgroundColor","controlColor","controlBackgroundColor",
        "textBackgroundColor","selectedTextBackgroundColor","selectedControlColor",
        "gridColor","knobColor","scrollBarColor","selectedMenuItemColor",
        "labelColor","secondaryLabelColor","separatorColor","underPageBackgroundColor", (void*)0 };
    for (const char **p = COLORS; *p; ++p) wrap_color(*p);
}
