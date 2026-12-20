#include "ds_params.h"
#include "ds_toggle.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <libgen.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_FIXES 32
#define MAX_KEYS  8

typedef struct { unsigned n; char *key[MAX_KEYS], *val[MAX_KEYS]; } row_t;
typedef struct { char *id; unsigned nrows; row_t rows[DS_FIX_ROWS]; } fix_t;

static fix_t g_fixes[MAX_FIXES];
static unsigned g_nfixes;
static int g_loaded;
static int g_unproven;              /* a `proven` array that does not list this app */
static int g_system;                /* SystemUIServer or the Dock: the system fixes only */
static int g_knob;                  /* the user's TryUnproven: every app as if proven and listing the answer */
static int g_unpainted;             /* `unpainted` lists this app: it paints itself */
#define MAX_OFF 16
static char *g_off[MAX_OFF];
static unsigned g_noff;
#ifdef DS_PARAMS_TEST
static CFStringRef g_knob_domain;   /* the knob's domain, instead of the user's DM_DOMAIN */
#endif

static char *cstr(CFTypeRef s) {
    if (!s || CFGetTypeID(s) != CFStringGetTypeID()) return NULL;
    CFIndex len = CFStringGetMaximumSizeForEncoding(CFStringGetLength(s), kCFStringEncodingUTF8) + 1;
    char *buf = malloc((size_t)len);
    if (buf && !CFStringGetCString(s, buf, len, kCFStringEncodingUTF8)) { free(buf); buf = NULL; }
    return buf;
}

static void add_row(fix_t *f, CFTypeRef r) {
    if (f->nrows >= DS_FIX_ROWS) return;
    row_t *row = &f->rows[f->nrows++];   /* a row that is not a dictionary still counts, with no keys */
    if (!r || CFGetTypeID(r) != CFDictionaryGetTypeID()) return;
    CFIndex n = CFDictionaryGetCount(r);
    const void **keys = calloc((size_t)n + 1, sizeof *keys), **vals = calloc((size_t)n + 1, sizeof *vals);
    if (!keys || !vals) { free(keys); free(vals); return; }
    CFDictionaryGetKeysAndValues(r, keys, vals);
    for (CFIndex i = 0; i < n && row->n < MAX_KEYS; i++) {
        char *k = cstr(keys[i]), *v = cstr(vals[i]);
        if (k && v) { row->key[row->n] = k; row->val[row->n] = v; row->n++; }
        else { free(k); free(v); }
    }
    free(keys); free(vals);
}

static void add_fix(const void *key, const void *value, void *ctx) {
    const char *app = ctx;
    if (g_nfixes >= MAX_FIXES) return;
    char *id = cstr(key);
    if (!id) return;
    fix_t *f = &g_fixes[g_nfixes++];
    f->id = id;
    if (value && CFGetTypeID(value) == CFArrayGetTypeID())
        for (CFIndex i = 0; i < CFArrayGetCount(value); i++) add_row(f, CFArrayGetValueAtIndex(value, i));
    if (value && CFGetTypeID(value) == CFArrayGetTypeID() && CFArrayGetCount(value) > DS_FIX_ROWS)   /* records check refuses this */
        fprintf(stderr, "darkmode: %s: %s: %ld rows, using the first %d\n", app ? app : "?", id,
                (long)CFArrayGetCount(value), DS_FIX_ROWS);
}

static int default_path(char *out, size_t n) {
    Dl_info info;
    if (!dladdr((const void *)ds_params_load, &info) || !info.dli_fname) return 0;
    char tmp[PATH_MAX];
    strncpy(tmp, info.dli_fname, sizeof tmp - 1); tmp[sizeof tmp - 1] = 0;
    return snprintf(out, n, "%s/../Resources/fixes.plist", dirname(tmp)) < (int)n;
}

static CFStringRef app_id(void) {
    const char *env = getenv("DM_FIXES_APP");
    if (env) return CFStringCreateWithCString(NULL, env, kCFStringEncodingUTF8);
    CFBundleRef main = CFBundleGetMainBundle();
    CFStringRef id = main ? CFBundleGetIdentifier(main) : NULL;
    return id ? CFRetain(id) : NULL;
}

void ds_params_load(void) {
    if (g_loaded) return;
    g_loaded = 1;
    CFStringRef me = app_id();
    g_system = me && (CFEqual(me, CFSTR("com.apple.systemuiserver")) || CFEqual(me, CFSTR("com.apple.dock"))
                      || CFEqual(me, CFSTR("com.apple.notificationcenterui")));
    if (me) CFRelease(me);
    CFStringRef kd = CFSTR(DM_DOMAIN);
#ifdef DS_PARAMS_TEST
    if (g_knob_domain) kd = g_knob_domain;
#endif
    CFPreferencesAppSynchronize(kd);
    CFPropertyListRef knob = CFPreferencesCopyAppValue(CFSTR(DM_UNPROVEN_KEY), kd);
    if (knob) {
        if (CFGetTypeID(knob) == CFBooleanGetTypeID()) g_knob = CFBooleanGetValue(knob);
        else if (CFGetTypeID(knob) == CFNumberGetTypeID()) { int n = 0; CFNumberGetValue(knob, kCFNumberIntType, &n); g_knob = n != 0; }
        CFRelease(knob);
    }
    char path[PATH_MAX];
    const char *env = getenv("DM_FIXES_PLIST");
    if (env) { strncpy(path, env, sizeof path - 1); path[sizeof path - 1] = 0; }
    else if (!default_path(path, sizeof path)) return;

    CFStringRef app = app_id();
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, (CFIndex)strlen(path), false);
    CFReadStreamRef in = url ? CFReadStreamCreateWithFile(NULL, url) : NULL;
    CFPropertyListRef plist = NULL;
    if (in && CFReadStreamOpen(in)) {
        plist = CFPropertyListCreateWithStream(NULL, in, 0, kCFPropertyListImmutable, NULL, NULL);
        CFReadStreamClose(in);
    }
    if (plist && CFGetTypeID(plist) == CFDictionaryGetTypeID()) {
        CFTypeRef proven = CFDictionaryGetValue(plist, CFSTR("proven"));
        if (proven && CFGetTypeID(proven) == CFArrayGetTypeID())
            g_unproven = !app || !CFArrayContainsValue(proven, CFRangeMake(0, CFArrayGetCount(proven)), app);
        CFTypeRef unpainted = CFDictionaryGetValue(plist, CFSTR("unpainted"));
        if (app && unpainted && CFGetTypeID(unpainted) == CFArrayGetTypeID())
            g_unpainted = CFArrayContainsValue(unpainted, CFRangeMake(0, CFArrayGetCount(unpainted)), app);
        CFTypeRef off = CFDictionaryGetValue(plist, CFSTR("off"));
        if (off && CFGetTypeID(off) == CFArrayGetTypeID())
            for (CFIndex i = 0; i < CFArrayGetCount(off) && g_noff < MAX_OFF; i++) {
                char *id = cstr(CFArrayGetValueAtIndex(off, i));
                if (id) g_off[g_noff++] = id;
            }
        CFTypeRef mine = app ? CFDictionaryGetValue(plist, app) : NULL;
        char *appname = app ? cstr(app) : NULL;
        if (mine && CFGetTypeID(mine) == CFDictionaryGetTypeID()) CFDictionaryApplyFunction(mine, add_fix, appname);
        free(appname);
    }
    if (plist) CFRelease(plist);
    if (in) CFRelease(in);
    if (url) CFRelease(url);
    if (app) CFRelease(app);
}

static const fix_t *find(const char *fix_id) {
    for (unsigned i = 0; fix_id && i < g_nfixes; i++) if (!strcmp(g_fixes[i].id, fix_id)) return &g_fixes[i];
    return NULL;
}
unsigned ds_params_rows(const char *fix_id) { const fix_t *f = find(fix_id); return f ? f->nrows : 0; }
int ds_params_has(const char *fix_id) { return find(fix_id) != NULL; }
int ds_params_proven(void) { return (!g_unproven || g_knob) && !g_system; }
int ds_params_paints(void) { return !g_unpainted; }
int ds_params_answers(void) {
    return !g_system && (ds_params_has("dm.appearance.v1") || g_knob) && !ds_params_off("dm.appearance.v1");
}
int ds_params_system_process(void) { return g_system; }
int ds_params_off(const char *fix_id) {
    for (unsigned i = 0; fix_id && i < g_noff; i++) if (!strcmp(g_off[i], fix_id)) return 1;
    return 0;
}
const char *ds_params_get(const char *fix_id, unsigned row, const char *key) {
    const fix_t *f = find(fix_id);
    if (!f || row >= f->nrows || !key) return NULL;
    for (unsigned i = 0; i < f->rows[row].n; i++) if (!strcmp(f->rows[row].key[i], key)) return f->rows[row].val[i];
    return NULL;
}

#ifdef DS_PARAMS_TEST
void ds_params_knob_domain(const char *domain) {
    if (g_knob_domain) CFRelease(g_knob_domain);
    g_knob_domain = domain ? CFStringCreateWithCString(NULL, domain, kCFStringEncodingUTF8) : NULL;
}
void ds_params_reset(void) {
    for (unsigned i = 0; i < g_nfixes; i++) {
        for (unsigned r = 0; r < g_fixes[i].nrows; r++)
            for (unsigned k = 0; k < g_fixes[i].rows[r].n; k++) { free(g_fixes[i].rows[r].key[k]); free(g_fixes[i].rows[r].val[k]); }
        free(g_fixes[i].id);
    }
    memset(g_fixes, 0, sizeof g_fixes);
    g_nfixes = 0; g_loaded = 0;
    for (unsigned i = 0; i < g_noff; i++) free(g_off[i]);
    g_noff = 0; g_unproven = 0; g_system = 0; g_knob = 0; g_unpainted = 0;
}
#endif
