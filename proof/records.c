/* proof/records: checks the proof records and the fix manifest (proof/CONTRACT.md).
     records check <proof-dir> <reference-file>
     records params <proof-dir> <out.plist>   every record's fix rows, by bundle id, and the off and
                                              unpainted lists (XML plist)
     records allow <proof-dir>                "allow: <bundle_id>" for each proven record, sorted
   Plain C99 and POSIX, no frameworks: the package build runs it on whatever host builds the bundle
   (Linux, a modern Mac, 10.9), and the 10.9 tests run it there. Its JSON reader takes what
   NSJSONSerialization took; its plist is the XML Foundation writes. Lists it walks go in byte order. */
#define _POSIX_C_SOURCE 200809L
#include <dirent.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define DS_FIX_ROWS 8   /* as ds_params.h: the payload's hooks per fix */
#define ANSWER_FIX "dm.appearance.v1"   /* as ds_params.c: Mojave's appearance answer, not painting */

/* ---- JSON ---- */
typedef enum { J_NULL, J_FALSE, J_TRUE, J_NUM, J_STR, J_ARR, J_OBJ } jtype;
typedef struct jv {
    jtype t;
    double n;
    char *s;            /* J_STR, NUL-terminated UTF-8 */
    struct jv **v;      /* J_ARR, J_OBJ: values */
    char **k;           /* J_OBJ: keys */
    size_t cnt, cap;
} jv;

static void *xmalloc(size_t n) {
    void *p = malloc(n ? n : 1);
    if (!p) { fputs("records: out of memory\n", stderr); exit(2); }
    return p;
}
static void *xrealloc(void *p, size_t n) {
    p = realloc(p, n ? n : 1);
    if (!p) { fputs("records: out of memory\n", stderr); exit(2); }
    return p;
}
static char *xstrdup(const char *s) { size_t n = strlen(s) + 1; return memcpy(xmalloc(n), s, n); }
static char *fmt(const char *f, ...) {
    va_list a, b;
    va_start(a, f); va_copy(b, a);
    int n = vsnprintf(NULL, 0, f, a);
    va_end(a);
    char *s = xmalloc((size_t)n + 1);
    vsnprintf(s, (size_t)n + 1, f, b);
    va_end(b);
    return s;
}

static jv *jnew(jtype t) { jv *j = xmalloc(sizeof *j); memset(j, 0, sizeof *j); j->t = t; return j; }
static void jpush(jv *j, char *key, jv *val) {
    if (key)   /* a key given twice: the last one stands */
        for (size_t i = 0; i < j->cnt; i++)
            if (!strcmp(j->k[i], key)) { j->v[i] = val; return; }
    if (j->cnt == j->cap) {
        j->cap = j->cap ? 2 * j->cap : 8;
        j->v = xrealloc(j->v, j->cap * sizeof *j->v);
        if (j->t == J_OBJ) j->k = xrealloc(j->k, j->cap * sizeof *j->k);
    }
    if (j->t == J_OBJ) j->k[j->cnt] = key;
    j->v[j->cnt++] = val;
}

typedef struct { const char *p, *end; } jin;
static void ws(jin *in) { while (in->p < in->end && strchr(" \t\r\n", *in->p) && *in->p) in->p++; }
static int lit(jin *in, const char *w) {
    size_t n = strlen(w);
    if ((size_t)(in->end - in->p) < n || memcmp(in->p, w, n)) return 0;
    in->p += n;
    return 1;
}
static void put_utf8(char **b, size_t *len, size_t *cap, unsigned long c) {
    char tmp[4]; size_t n;
    if (c < 0x80) { tmp[0] = (char)c; n = 1; }
    else if (c < 0x800) { tmp[0] = (char)(0xC0 | c >> 6); tmp[1] = (char)(0x80 | (c & 0x3F)); n = 2; }
    else if (c < 0x10000) { tmp[0] = (char)(0xE0 | c >> 12); tmp[1] = (char)(0x80 | (c >> 6 & 0x3F)); tmp[2] = (char)(0x80 | (c & 0x3F)); n = 3; }
    else { tmp[0] = (char)(0xF0 | c >> 18); tmp[1] = (char)(0x80 | (c >> 12 & 0x3F)); tmp[2] = (char)(0x80 | (c >> 6 & 0x3F)); tmp[3] = (char)(0x80 | (c & 0x3F)); n = 4; }
    while (*len + n + 1 > *cap) { *cap = *cap ? 2 * *cap : 32; *b = xrealloc(*b, *cap); }
    memcpy(*b + *len, tmp, n);
    *len += n;
}
static int hex4(jin *in, unsigned long *out) {
    if (in->end - in->p < 4) return 0;
    unsigned long c = 0;
    for (int i = 0; i < 4; i++) {
        char h = *in->p++;
        c <<= 4;
        if (h >= '0' && h <= '9') c |= (unsigned long)(h - '0');
        else if (h >= 'a' && h <= 'f') c |= (unsigned long)(h - 'a' + 10);
        else if (h >= 'A' && h <= 'F') c |= (unsigned long)(h - 'A' + 10);
        else return 0;
    }
    *out = c;
    return 1;
}
static char *jstring(jin *in) {   /* at the opening quote */
    char *b = NULL; size_t len = 0, cap = 0;
    in->p++;
    for (;;) {
        if (in->p >= in->end) return NULL;
        unsigned char c = (unsigned char)*in->p++;
        if (c == '"') break;
        if (c < 0x20) return NULL;
        if (c != '\\') { put_utf8(&b, &len, &cap, 0); len--; b[len++] = (char)c; continue; }
        if (in->p >= in->end) return NULL;
        char e = *in->p++;
        unsigned long u;
        switch (e) {
        case '"': case '\\': case '/': u = (unsigned long)e; break;
        case 'b': u = '\b'; break;
        case 'f': u = '\f'; break;
        case 'n': u = '\n'; break;
        case 'r': u = '\r'; break;
        case 't': u = '\t'; break;
        case 'u':
            if (!hex4(in, &u)) return NULL;
            if (u >= 0xD800 && u < 0xDC00) {   /* a surrogate pair */
                unsigned long lo;
                if (!lit(in, "\\u") || !hex4(in, &lo) || lo < 0xDC00 || lo > 0xDFFF) return NULL;
                u = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00);
            } else if (u >= 0xDC00 && u <= 0xDFFF) return NULL;
            break;
        default: return NULL;
        }
        put_utf8(&b, &len, &cap, u);
    }
    put_utf8(&b, &len, &cap, 0);   /* the NUL */
    return b;
}
static jv *jvalue(jin *in, int depth) {
    ws(in);
    if (in->p >= in->end || depth > 512) return NULL;
    char c = *in->p;
    if (c == '{' || c == '[') {
        int obj = c == '{';
        jv *j = jnew(obj ? J_OBJ : J_ARR);
        in->p++;
        ws(in);
        if (in->p < in->end && *in->p == (obj ? '}' : ']')) { in->p++; return j; }
        for (;;) {
            char *key = NULL;
            if (obj) {
                ws(in);
                if (in->p >= in->end || *in->p != '"' || !(key = jstring(in))) return NULL;
                ws(in);
                if (in->p >= in->end || *in->p++ != ':') return NULL;
            }
            jv *v = jvalue(in, depth + 1);
            if (!v) return NULL;
            jpush(j, key, v);
            ws(in);
            if (in->p >= in->end) return NULL;
            char d = *in->p++;
            if (d == ',') continue;
            if (d == (obj ? '}' : ']')) return j;
            return NULL;
        }
    }
    if (c == '"') { char *s = jstring(in); if (!s) return NULL; jv *j = jnew(J_STR); j->s = s; return j; }
    if (lit(in, "true")) return jnew(J_TRUE);
    if (lit(in, "false")) return jnew(J_FALSE);
    if (lit(in, "null")) return jnew(J_NULL);
    /* a number, as JSON writes one */
    const char *s = in->p;
    if (in->p < in->end && *in->p == '-') in->p++;
    if (in->p >= in->end || *in->p < '0' || *in->p > '9') return NULL;
    if (*in->p == '0') in->p++; else while (in->p < in->end && *in->p >= '0' && *in->p <= '9') in->p++;
    if (in->p < in->end && *in->p == '.') {
        in->p++;
        if (in->p >= in->end || *in->p < '0' || *in->p > '9') return NULL;
        while (in->p < in->end && *in->p >= '0' && *in->p <= '9') in->p++;
    }
    if (in->p < in->end && (*in->p == 'e' || *in->p == 'E')) {
        in->p++;
        if (in->p < in->end && (*in->p == '+' || *in->p == '-')) in->p++;
        if (in->p >= in->end || *in->p < '0' || *in->p > '9') return NULL;
        while (in->p < in->end && *in->p >= '0' && *in->p <= '9') in->p++;
    }
    char *num = xmalloc((size_t)(in->p - s) + 1);
    memcpy(num, s, (size_t)(in->p - s)); num[in->p - s] = 0;
    jv *j = jnew(J_NUM); j->n = strtod(num, NULL);
    free(num);
    return j;
}

/* a whole file; NULL if it cannot be read */
static char *slurp(const char *path, size_t *len) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    char *b = NULL; size_t n = 0, cap = 0, r;
    do {
        if (n + 4096 + 1 > cap) { cap = cap ? 2 * cap : 8192; b = xrealloc(b, cap); }
        r = fread(b + n, 1, cap - n - 1, f);
        n += r;
    } while (r > 0);
    int err = ferror(f);
    fclose(f);
    if (err) { free(b); return NULL; }
    if (!b) b = xmalloc(1);
    b[n] = 0;
    if (len) *len = n;
    return b;
}
/* an object or array, the whole file: NSJSONSerialization's top level */
static jv *parse_file(const char *path) {
    size_t n;
    char *b = slurp(path, &n);
    if (!b) return NULL;
    jin in = { b, b + n };
    jv *j = jvalue(&in, 0);
    ws(&in);
    if (!j || in.p != in.end || (j->t != J_OBJ && j->t != J_ARR)) return NULL;
    return j;
}

static jv *get(const jv *o, const char *k) {
    if (!o || o->t != J_OBJ) return NULL;
    for (size_t i = 0; i < o->cnt; i++) if (!strcmp(o->k[i], k)) return o->v[i];
    return NULL;
}
static int is(const jv *j, jtype t) { return j && j->t == t; }
static int isnum(const jv *j) { return j && (j->t == J_NUM || j->t == J_TRUE || j->t == J_FALSE); }   /* NSNumber */
static double num(const jv *j) { return j->t == J_NUM ? j->n : j->t == J_TRUE ? 1 : 0; }
static const char *str(const jv *o, const char *k) { jv *v = get(o, k); return is(v, J_STR) ? v->s : NULL; }
static size_t count(const jv *j) { return is(j, J_ARR) || is(j, J_OBJ) ? j->cnt : 0; }
static int eq(const jv *a, const jv *b) {   /* -isEqual: */
    if (isnum(a) && isnum(b)) return num(a) == num(b);
    if (a->t != b->t) return 0;
    switch (a->t) {
    case J_NULL: return 1;
    case J_STR: return !strcmp(a->s, b->s);
    case J_ARR:
        if (a->cnt != b->cnt) return 0;
        for (size_t i = 0; i < a->cnt; i++) if (!eq(a->v[i], b->v[i])) return 0;
        return 1;
    case J_OBJ:
        if (a->cnt != b->cnt) return 0;
        for (size_t i = 0; i < a->cnt; i++) { jv *o = get(b, a->k[i]); if (!o || !eq(a->v[i], o)) return 0; }
        return 1;
    default: return 1;
    }
}
static int is_one(const jv *j) { return isnum(j) && num(j) == 1; }   /* isEqual:@1, isEqual:@YES */
/* %@ of a value, as the messages print it */
static const char *desc(const jv *j) {
    if (!j) return "(null)";
    switch (j->t) {
    case J_STR: return j->s;
    case J_NUM: return fmt("%g", j->n);
    case J_TRUE: return "1";
    case J_FALSE: return "0";
    case J_NULL: return "<null>";
    case J_ARR: return "(array)";
    default: return "(object)";
    }
}

/* ---- string lists ---- */
typedef struct { char **s; size_t n, cap; } list;
static void add(list *l, const char *s) {
    if (l->n == l->cap) { l->cap = l->cap ? 2 * l->cap : 16; l->s = xrealloc(l->s, l->cap * sizeof *l->s); }
    l->s[l->n++] = xstrdup(s);
}
static int has(const list *l, const char *s) {
    for (size_t i = 0; i < l->n; i++) if (!strcmp(l->s[i], s)) return 1;
    return 0;
}
static int bycmp(const void *a, const void *b) { return strcmp(*(char *const *)a, *(char *const *)b); }
static void sort(list *l) { if (l->n) qsort(l->s, l->n, sizeof *l->s, bycmp); }
static int in_set(const char *const *set, const char *s) {
    if (!s) return 0;
    for (; *set; set++) if (!strcmp(*set, s)) return 1;
    return 0;
}
static int has_jv(const char *const *set, const jv *j) { return is(j, J_STR) && in_set(set, j->s); }
/* an object's keys, in byte order */
static list keys(const jv *o) {
    list l = { 0 };
    for (size_t i = 0; o && o->t == J_OBJ && i < o->cnt; i++) add(&l, o->k[i]);
    sort(&l);
    return l;
}
static int prefix(const char *s, const char *p) { return s && !strncmp(s, p, strlen(p)); }
static const char *ext(const char *name) { const char *d = strrchr(name, '.'); return d && d != name ? d + 1 : ""; }
/* a directory's entries, sorted; ok is 0 if it cannot be read */
static list dir_entries(const char *path, int *ok) {
    list l = { 0 };
    DIR *d = opendir(path);
    if (ok) *ok = d != NULL;
    if (!d) return l;
    struct dirent *e;
    while ((e = readdir(d)))
        if (strcmp(e->d_name, ".") && strcmp(e->d_name, "..")) add(&l, e->d_name);
    closedir(d);
    sort(&l);
    return l;
}
static int exists(const char *path) { struct stat st; return stat(path, &st) == 0; }
/* a file's lines, split at \n; NULL if it cannot be read */
static list *lines(const char *path) {
    char *b = slurp(path, NULL);
    if (!b) return NULL;
    list *l = xmalloc(sizeof *l); memset(l, 0, sizeof *l);
    for (char *p = b;;) {
        char *nl = strchr(p, '\n');
        if (nl) *nl = 0;
        add(l, p);
        if (!nl) break;
        p = nl + 1;
    }
    return l;
}
static int space(char c) { return c == ' ' || c == '\t'; }
static char *trim(const char *s) {
    while (space(*s)) s++;
    size_t n = strlen(s);
    while (n && space(s[n - 1])) n--;
    char *t = xmalloc(n + 1); memcpy(t, s, n); t[n] = 0;
    return t;
}
/* componentsSeparatedByCharactersInSet: each space or tab ends a word, so two make an empty one */
static list words(const char *s, int tabs) {
    list l = { 0 };
    const char *w = s;
    for (const char *p = s;; p++)
        if (!*p || *p == ' ' || (tabs && *p == '\t')) {
            char *t = xmalloc((size_t)(p - w) + 1); memcpy(t, w, (size_t)(p - w)); t[p - w] = 0;
            add(&l, t); free(t);
            if (!*p) break;
            w = p + 1;
        }
    return l;
}

/* ---- the gate ---- */
static int g_bad;
static void bad(const char *file, const char *why) {
    printf("RECORDS: %s: %s\n", file, why);
    g_bad = 1;
}

static const char *const KINDS[] = { "color.literal", "color.fixed-named", "color.nib", "draw.custom", "layer.background",
                                     "image.light", "web.content", "ui.non-appkit", NULL };
static const char *const ROLES[] = { "window-background", "control-background", "text-background", "field", "text",
                                     "separator", "adaptive", NULL };
static const char *const VERDICTS[] = { "COVERED", "CONFIRMED", "EXCEPTED", "UNCOVERED", "UNRESOLVED", NULL };
static int blocking(const char *v) { return v && (!strcmp(v, "UNCOVERED") || !strcmp(v, "UNRESOLVED")); }

/* the catalogue entry names a reference file proves: first field of each non-# line */
static list *reference_entries(const char *path) {
    list *ls = lines(path);
    if (!ls) return NULL;
    list *s = xmalloc(sizeof *s); memset(s, 0, sizeof *s);
    for (size_t i = 0; i < ls->n; i++) {
        const char *line = ls->s[i];
        if (line[0] == '#' || !line[0]) continue;
        list w = words(line, 0);
        if (!has(s, w.s[0])) add(s, w.s[0]);
    }
    return s;
}

static jv *read_json(const char *path, const char *label) {
    jv *o = parse_file(path);
    if (!is(o, J_OBJ)) { bad(label, "not valid JSON"); return NULL; }
    if (!is_one(get(o, "schema"))) { bad(label, "schema is not 1"); return NULL; }
    return o;
}
static char *join(const char *dir, const char *name) { return fmt("%s/%s", dir, name); }

/* the manifest's fixes, by id; NULL if unusable */
static jv *read_manifest(const char *dir, const char *refpath, const list *ref) {
    jv *m = read_json(join(dir, "fixes.json"), "fixes.json");
    if (!m) return NULL;
    jv *byid = jnew(J_OBJ);
    jv *fixes = get(m, "fixes");
    if (!is(fixes, J_ARR)) { bad("fixes.json", "no fixes array"); return NULL; }
    for (size_t i = 0; i < fixes->cnt; i++) {
        jv *f = fixes->v[i];
        const char *fid = is(f, J_OBJ) ? str(f, "id") : NULL;
        if (!fid) { bad("fixes.json", "a fix without an id"); continue; }
        if (get(byid, fid)) bad("fixes.json", fmt("%s: listed twice", fid));
        jpush(byid, xstrdup(fid), f);
        const char *scope = str(f, "scope");
        int sys = scope && !strcmp(scope, "system");
        if (!(scope && (!strcmp(scope, "general") || !strcmp(scope, "app"))) && !sys)
            bad("fixes.json", fmt("%s: scope is not general, app or system", fid));
        /* a system fix: every process the payload loads into gets it, proven or not;
           the system's look, not an app's adoption, so no finding and no record */
        if (sys && is(get(f, "kinds"), J_ARR) && count(get(f, "kinds")))
            bad("fixes.json", fmt("%s: a system fix covers no finding kinds", fid));
        if (sys && is(get(f, "params"), J_ARR) && count(get(f, "params")))
            bad("fixes.json", fmt("%s: a system fix takes no params", fid));
        if (get(f, "off") && !is_one(get(f, "off")))
            bad("fixes.json", fmt("%s: off is not true", fid));
        if (!str(f, "module")) bad("fixes.json", fmt("%s: no module", fid));
        if (!is(get(f, "params"), J_ARR)) bad("fixes.json", fmt("%s: no params array", fid));
        jv *kinds = get(f, "kinds");
        if (!is(kinds, J_ARR)) bad("fixes.json", fmt("%s: no kinds array", fid));
        else for (size_t k = 0; k < kinds->cnt; k++)
            if (!has_jv(KINDS, kinds->v[k])) bad("fixes.json", fmt("%s: unknown kind %s", fid, desc(kinds->v[k])));
        jv *cat = get(f, "catalogue");
        if (!is(cat, J_ARR)) bad("fixes.json", fmt("%s: no catalogue array", fid));
        else for (size_t k = 0; k < cat->cnt; k++) {
            jv *e = cat->v[k];
            const char *es = is(e, J_STR) ? e->s : NULL;
            if (ref && !(es && has(ref, es)))
                bad("fixes.json", fmt("%s: catalogue entry %s not in %s", fid, desc(e), refpath));
            /* a fix.<role> entry drives a fixed white getter through the fixed-getter
               fix (gates/catalogue.m): it proves that fix and no other */
            if (prefix(es, "fix.") && strcmp(fid, "dm.appviews.fixed-getter.v1"))
                bad("fixes.json", fmt("%s cites %s, which proves only dm.appviews.fixed-getter.v1", fid, es));
            /* the system's own entries (VM only, ours only) prove system fixes, and only those */
            int sysentry = prefix(es, "menubar.") || prefix(es, "statusitems.") || prefix(es, "dock.");
            if (sysentry && !sys)
                bad("fixes.json", fmt("%s cites %s, which proves only system fixes", fid, es));
            if (sys && !sysentry)
                bad("fixes.json", fmt("%s cites %s; a system fix cites only menubar.*, statusitems.*, dock.*", fid, desc(e)));
        }
    }
    return byid;
}

/* The driven bar (gates/README.md, "The apps reference"): Mojave's own scores
   for the corpus apps, a margin over them, and a ceiling for a state Mojave
   has no score for. Read once; without one, nothing can be proven. */
typedef struct { char *k; double v; } metric;
typedef struct { metric *m; size_t n; } metrics;
typedef struct { char *key; metrics m; } refrow;   /* "<app> <state>" -> metrics */
static refrow *g_rows; static size_t g_nrows; static int g_have_ref;
static metrics g_ceiling; static int g_have_ceiling;
static double g_margin, g_noise;
static int have_margin, have_noise;
static const char *const BAR_METRICS[] = { "light_area", "low_contrast_text", NULL };
static metric *mfind(const metrics *m, const char *k) {
    for (size_t i = 0; i < m->n; i++) if (!strcmp(m->m[i].k, k)) return &m->m[i];
    return NULL;
}
static const metric *mget(const metrics *m, const char *k) { return mfind(m, k); }
static metrics metrics_of(const list *w, size_t from) {   /* k=v words */
    metrics m = { 0 };
    for (size_t i = from; i < w->n; i++) {
        const char *eqs = strchr(w->s[i], '=');
        if (!eqs || strchr(eqs + 1, '=')) continue;
        char *k = xmalloc((size_t)(eqs - w->s[i]) + 1); memcpy(k, w->s[i], (size_t)(eqs - w->s[i])); k[eqs - w->s[i]] = 0;
        double v = atof(eqs + 1);
        metric *old = mfind(&m, k);
        if (old) { old->v = v; continue; }
        m.m = xrealloc(m.m, (m.n + 1) * sizeof *m.m);
        m.m[m.n].k = k; m.m[m.n].v = v; m.n++;
    }
    return m;
}
static const metrics *row_of(const char *key) {
    for (size_t i = 0; i < g_nrows; i++) if (!strcmp(g_rows[i].key, key)) return &g_rows[i].m;
    return NULL;
}
/* a reference's rows, and the bar's margin, noise and ceiling lines, from either file */
static int read_apps_lines(const char *path, int rows) {
    list *ls = lines(path);
    if (!ls) {
        printf("RECORDS: %s: cannot read\n", path);
        if (rows && !exists(path))
            printf("RECORDS: regenerate: sh gates/native.sh, on a 10.14.6 VM (reference/ARTIFACTS.md)\n");
        return 0;
    }
    for (size_t i = 0; i < ls->n; i++) {
        list w = words(trim(ls->s[i]), 1);
        if (!w.n || !w.s[0][0] || w.s[0][0] == '#') continue;
        if (!strcmp(w.s[0], "margin") && w.n == 2) { g_margin = atof(w.s[1]); have_margin = 1; }
        else if (!strcmp(w.s[0], "noise") && w.n == 2) { g_noise = atof(w.s[1]); have_noise = 1; }
        else if (!strcmp(w.s[0], "ceiling")) { g_ceiling = metrics_of(&w, 1); g_have_ceiling = 1; }
        else if (rows && w.n >= 3) {
            char *key = fmt("%s %s", w.s[0], w.s[1]);
            metrics m = metrics_of(&w, 2);
            size_t j;
            for (j = 0; j < g_nrows && strcmp(g_rows[j].key, key); j++) ;
            if (j == g_nrows) { g_rows = xrealloc(g_rows, (g_nrows + 1) * sizeof *g_rows); g_rows[g_nrows++].key = key; }
            g_rows[j].m = m;
        }
    }
    return 1;
}
static int read_apps_reference(const char *path, const char *bars) {
    if (!read_apps_lines(path, 1)) return 0;
    if (bars && !read_apps_lines(bars, 0)) return 0;
    if (bars) path = bars;
    int ok = 1;
    if (!have_margin) { printf("RECORDS: %s: no margin line\n", path); ok = 0; }
    if (!have_noise) { printf("RECORDS: %s: no noise line\n", path); ok = 0; }
    if (!g_have_ceiling) { printf("RECORDS: %s: no ceiling line\n", path); ok = 0; }
    else for (const char *const *m = BAR_METRICS; *m; m++)
        if (!mget(&g_ceiling, *m)) { printf("RECORDS: %s: the ceiling has no %s\n", path, *m); ok = 0; }
    g_have_ref = 1;
    return ok;
}
static const char *g_corpus;   /* --expect-apps: ties a driven scenario to its app */
/* the bundle id a scenario drives: generic-<id>, or <corpus>/<scenario>.corpus's app line */
static char *scenario_app(const char *scenario, const char *label) {
    if (prefix(scenario, "generic-")) return xstrdup(scenario + 8);
    if (!g_corpus) {
        bad(label, fmt("driven scenario %s: no corpus dir to tie it to this app (--expect-apps)", scenario));
        return NULL;
    }
    list *ls = lines(fmt("%s/%s.corpus", g_corpus, scenario));
    for (size_t i = 0; ls && i < ls->n; i++)
        if (prefix(ls->s[i], "app ")) return trim(ls->s[i] + 4);
    bad(label, fmt("driven scenario %s is not a corpus app", scenario));
    return NULL;
}
static void check_bar(const jv *r, const char *label) {
    if (!g_have_ref) { bad(label, "proven, but there is no apps reference to hold it to (needs Mojave; regenerate: sh gates/native.sh, reference/ARTIFACTS.md)"); return; }
    jv *d = is(get(r, "driven"), J_OBJ) ? get(r, "driven") : NULL;
    const char *scenario = d ? str(d, "scenario") : NULL;
    jv *scores = d && is(get(d, "scores"), J_OBJ) ? get(d, "scores") : NULL;
    if (!scenario || !count(scores)) { bad(label, "proven without a driven run"); return; }
    char *drives = scenario_app(scenario, label);
    const char *bid = str(r, "bundle_id");
    if (drives && !(bid && !strcmp(drives, bid)))
        bad(label, fmt("driven scenario %s drives %s, not this app", scenario, drives));
    /* every state Mojave scored for this scenario, not only the ones the record chose */
    char *pre = fmt("%s ", scenario);
    list rk = { 0 };
    for (size_t i = 0; i < g_nrows; i++) add(&rk, g_rows[i].key);
    sort(&rk);
    for (size_t i = 0; i < rk.n; i++)
        if (prefix(rk.s[i], pre) && !get(scores, rk.s[i] + strlen(pre)))
            bad(label, fmt("driven has no score for %s, which the apps reference has", rk.s[i] + strlen(pre)));
    list states = keys(scores);
    for (size_t i = 0; i < states.n; i++) {
        const char *state = states.s[i];
        jv *s = is(get(scores, state), J_OBJ) ? get(scores, state) : NULL;
        if (!s) { bad(label, fmt("driven %s: not an object", state)); continue; }
        /* crash exactly 0; restore and switch within the noise: live windows
           are never identical between two captures */
        static const char *const M[] = { "crash", "restore", "switch", NULL };
        for (const char *const *m = M; *m; m++) {
            double v = isnum(get(s, *m)) ? num(get(s, *m)) : -1;
            if (v < 0) bad(label, fmt("driven %s: no %s", state, *m));
            else if (!strcmp(*m, "crash")) { if (v != 0) bad(label, fmt("driven %s crash %g", state, v)); }
            else if (v > g_noise + 1e-9)
                bad(label, fmt("driven %s %s %.4f over the noise %.4f", state, *m, v, g_noise));
        }
        const metrics *ref = row_of(fmt("%s %s", scenario, state));
        for (const char *const *m = BAR_METRICS; *m; m++) {
            if (!isnum(get(s, *m))) { bad(label, fmt("driven %s: no %s", state, *m)); continue; }
            double v = num(get(s, *m));
            const metric *rm = ref ? mget(ref, *m) : NULL;
            if (rm) {
                double b = rm->v + g_margin;
                if (v > b + 1e-9) bad(label, fmt("driven %s %s %.4f over the bar %.4f", state, *m, v, b));
            } else {
                const metric *c = mget(&g_ceiling, *m);
                double cv = c ? c->v : 0;
                if (v > cv + 1e-9) bad(label, fmt("driven %s %s %.4f over the ceiling %.4f", state, *m, v, cv));
            }
        }
    }
}

static void check_record(const char *path, const char *label, const jv *fixes) {
    jv *r = read_json(path, label);
    if (!r) return;
    const char *bid = str(r, "bundle_id");
    if (!bid) { bad(label, "no bundle_id"); return; }
    const char *base = strrchr(path, '/') ? strrchr(path, '/') + 1 : path;
    char *stem = xstrdup(base);
    char *dot = strrchr(stem, '.');
    if (dot && dot != stem) *dot = 0;
    if (strcmp(stem, bid)) bad(label, fmt("file name does not match bundle_id %s", bid));
    if (!strcmp(bid, "off") || !strcmp(bid, "proven") || !strcmp(bid, "unpainted"))   /* fixes.plist's own top-level keys */
        bad(label, fmt("%s is reserved", bid));
    jv *paints = get(r, "paints");
    if (paints && !is(paints, J_TRUE) && !is(paints, J_FALSE)) bad(label, "paints is not a boolean");
    if (is(paints, J_FALSE) && is(get(r, "fixes"), J_OBJ)) {   /* an app that paints itself gets no painting fix */
        list fids = keys(get(r, "fixes"));
        for (size_t i = 0; i < fids.n; i++)
            if (strcmp(fids.s[i], ANSWER_FIX))
                bad(label, fmt("paints is false, but it lists %s: an app that paints itself gets only %s", fids.s[i], ANSWER_FIX));
    }
    const char *kind = str(r, "kind"), *verdict = str(r, "verdict");
    if (!(kind && (!strcmp(kind, "app") || !strcmp(kind, "helper")))) bad(label, "kind is not app or helper");
    if (!(verdict && (!strcmp(verdict, "proven") || !strcmp(verdict, "unproven")))) bad(label, "verdict is not proven or unproven");
    if (!str(r, "name")) bad(label, "no name");
    if (!str(r, "date")) bad(label, "no date");

    jv *fx = get(r, "fixes");
    if (!is(fx, J_OBJ)) bad(label, "no fixes object");
    else {
        list fids = keys(fx);
        for (size_t i = 0; i < fids.n; i++) {
            const char *fid = fids.s[i];
            jv *fix = get(fixes, fid);
            if (!fix) { bad(label, fmt("unknown fix %s", fid)); continue; }
            const char *scope = str(fix, "scope");
            if (scope && !strcmp(scope, "system")) { bad(label, fmt("%s is a system fix: no record lists it", fid)); continue; }
            jv *rows = get(fx, fid);
            if (!is(rows, J_ARR)) { bad(label, fmt("%s: rows are not an array", fid)); continue; }
            if (rows->cnt > DS_FIX_ROWS)
                bad(label, fmt("%s: %lu rows, at most %d", fid, (unsigned long)rows->cnt, DS_FIX_ROWS));
            /* a fix whose catalogue proves roles (fix.<role>) takes only those roles */
            list proved = { 0 };
            jv *cat = get(fix, "catalogue");
            for (size_t k = 0; is(cat, J_ARR) && k < cat->cnt; k++)
                if (is(cat->v[k], J_STR) && prefix(cat->v[k]->s, "fix.")) add(&proved, cat->v[k]->s + 4);
            jv *params = get(fix, "params");
            for (size_t n = 1; n <= rows->cnt; n++) {
                jv *row = rows->v[n - 1];
                if (!is(row, J_OBJ)) { bad(label, fmt("%s row %lu: not an object", fid, (unsigned long)n)); continue; }
                size_t same;
                for (same = 0; same < rows->cnt && !eq(rows->v[same], row); same++) ;
                if (same + 1 < n)
                    bad(label, fmt("%s row %lu: the same as row %lu", fid, (unsigned long)n, (unsigned long)same + 1));
                for (size_t k = 0; is(params, J_ARR) && k < params->cnt; k++)
                    if (is(params->v[k], J_STR) && !get(row, params->v[k]->s))
                        bad(label, fmt("%s row %lu: no %s", fid, (unsigned long)n, params->v[k]->s));
                const char *role = str(row, "role");
                if (proved.n && role && in_set(ROLES, role) && !has(&proved, role))
                    bad(label, fmt("%s row %lu: role %s, which its catalogue doesn't prove (no fix.%s)",
                                   fid, (unsigned long)n, role, role));
                list rk = keys(row);
                for (size_t k = 0; k < rk.n; k++) {
                    const char *key = rk.s[k];
                    int known = 0;
                    for (size_t p = 0; is(params, J_ARR) && p < params->cnt; p++)
                        if (is(params->v[p], J_STR) && !strcmp(params->v[p]->s, key)) known = 1;
                    jv *val = get(row, key);
                    if (!known)
                        bad(label, fmt("%s row %lu: unknown key %s", fid, (unsigned long)n, key));
                    else if (!is(val, J_STR))
                        bad(label, fmt("%s row %lu: %s is not a string", fid, (unsigned long)n, key));
                    else if (!strcmp(key, "role") && !in_set(ROLES, val->s))
                        bad(label, fmt("%s row %lu: unknown role %s", fid, (unsigned long)n, val->s));
                }
            }
        }
    }

    jv *findings = get(r, "findings");
    const char *blocker = NULL;
    if (!is(findings, J_ARR)) bad(label, "no findings array");
    else for (size_t i = 0; i < findings->cnt; i++) {
        jv *f = findings->v[i];
        const char *fid = is(f, J_OBJ) ? str(f, "id") : NULL, *v = fid ? str(f, "verdict") : NULL;
        if (!fid) { bad(label, "a finding without an id"); continue; }
        if (!in_set(KINDS, str(f, "kind")))
            bad(label, fmt("finding %s: unknown kind %s", fid, str(f, "kind") ? str(f, "kind") : "(null)"));
        if (!in_set(VERDICTS, v)) { bad(label, fmt("finding %s: unknown verdict %s", fid, v ? v : "(null)")); continue; }
        if (blocking(v) && !blocker) blocker = fid;
        if (!strcmp(v, "EXCEPTED") && !(str(f, "reason") && *str(f, "reason")))
            bad(label, fmt("finding %s: EXCEPTED without a reason", fid));
        if (!strcmp(v, "COVERED")) {
            const char *by = str(f, "fix");
            jv *fix = by ? get(fixes, by) : NULL;
            if (!fix) bad(label, fmt("finding %s: COVERED by unknown fix %s", fid, by ? by : "(null)"));
            else if (!count(get(fix, "catalogue")))
                bad(label, fmt("finding %s: COVERED by %s, which no catalogue entry proves", fid, by));
        }
    }

    if (verdict && !strcmp(verdict, "proven")) {
        jv *an = get(r, "analyzer");
        if (!is(an, J_OBJ)) bad(label, "proven without an analyzer report");
        else if (!(str(an, "report_sha256") && *str(an, "report_sha256"))) bad(label, "proven without an analyzer report digest");
        if (blocker) bad(label, fmt("proven with blocking finding %s", blocker));
        check_bar(r, label);
    }
}

/* every `app <bundle-id>` line of every *.corpus in corpus has a record in dir/apps */
static void expect_apps(const char *dir, const char *corpus) {
    int ok;
    list files = dir_entries(corpus, &ok);
    if (!ok) { printf("RECORDS: %s: cannot read\n", corpus); g_bad = 1; return; }
    for (size_t i = 0; i < files.n; i++) {
        if (strcmp(ext(files.s[i]), "corpus")) continue;
        list *ls = lines(join(corpus, files.s[i]));
        for (size_t j = 0; ls && j < ls->n; j++) {
            if (!prefix(ls->s[j], "app ")) continue;
            char *bid = trim(ls->s[j] + 4);
            if (!exists(fmt("%s/apps/%s.json", dir, bid))) {
                printf("RECORDS: no record for %s (%s)\n", bid, files.s[i]);
                g_bad = 1;
            }
        }
    }
}

/* the records in <dir>/apps, in name order */
static list record_names(const char *dir) {
    list all = dir_entries(join(dir, "apps"), NULL), out = { 0 };
    for (size_t i = 0; i < all.n; i++) if (!strcmp(ext(all.s[i]), "json")) add(&out, all.s[i]);
    return out;
}

static const char *g_bars;   /* --apps-bars */
static int cmd_check(const char *dir, const char *refpath, const char *corpus, const char *appsref) {
    g_corpus = corpus;
    if (appsref && !read_apps_reference(appsref, g_bars)) { printf("RECORDS FAIL\n"); return 1; }
    list *ref = NULL;
    if (!strcmp(refpath, "-") || !exists(refpath))
        printf("RECORDS: no catalogue reference (%s): catalogue entries not checked; regenerate: sh gates/reference.sh, on macOS 10.14+ (reference/ARTIFACTS.md)\n", refpath);
    else if (!(ref = reference_entries(refpath))) { printf("RECORDS: %s: cannot read\nRECORDS FAIL\n", refpath); return 1; }
    jv *fixes = read_manifest(dir, refpath, ref);
    char *apps = join(dir, "apps");
    list names = record_names(dir);
    if (fixes) for (size_t i = 0; i < names.n; i++)
        check_record(join(apps, names.s[i]), join("apps", names.s[i]), fixes);
    if (corpus) expect_apps(dir, corpus);
    printf("%s\n", g_bad ? "RECORDS FAIL" : "RECORDS OK");
    return g_bad;
}

/* ---- params: the plist, as Foundation writes it ---- */
static void xml_text(FILE *o, const char *s) {
    for (; *s; s++)
        if (*s == '&') fputs("&amp;", o);
        else if (*s == '<') fputs("&lt;", o);
        else if (*s == '>') fputs("&gt;", o);
        else fputc(*s, o);
}
static void indent(FILE *o, int d) { while (d-- > 0) fputc('\t', o); }
static int plist_value(FILE *o, const jv *j, int d) {
    indent(o, d);
    switch (j->t) {
    case J_STR: fputs("<string>", o); xml_text(o, j->s); fputs("</string>\n", o); return 1;
    case J_TRUE: fputs("<true/>\n", o); return 1;
    case J_FALSE: fputs("<false/>\n", o); return 1;
    case J_NUM:
        if (j->n == (double)(long long)j->n && j->n > -9.2e18 && j->n < 9.2e18) fprintf(o, "<integer>%lld</integer>\n", (long long)j->n);
        else fprintf(o, "<real>%.17g</real>\n", j->n);
        return 1;
    case J_ARR:
        if (!j->cnt) { fputs("<array/>\n", o); return 1; }
        fputs("<array>\n", o);
        for (size_t i = 0; i < j->cnt; i++) if (!plist_value(o, j->v[i], d + 1)) return 0;
        indent(o, d); fputs("</array>\n", o);
        return 1;
    case J_OBJ: {
        if (!j->cnt) { fputs("<dict/>\n", o); return 1; }
        fputs("<dict>\n", o);
        list k = keys(j);
        for (size_t i = 0; i < k.n; i++) {
            indent(o, d + 1); fputs("<key>", o); xml_text(o, k.s[i]); fputs("</key>\n", o);
            if (!plist_value(o, get(j, k.s[i]), d + 1)) return 0;
        }
        indent(o, d); fputs("</dict>\n", o);
        return 1;
    }
    default: return 0;   /* null has no plist form: Foundation refuses the write */
    }
}
static int write_plist(const char *path, const jv *root) {
    char *tmp = fmt("%s.records.%ld", path, (long)getpid());
    FILE *o = fopen(tmp, "w");
    if (!o) return 0;
    fputs("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
          "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
          "<plist version=\"1.0\">\n", o);
    int ok = plist_value(o, root, 0);
    fputs("</plist>\n", o);
    ok = !ferror(o) && fclose(o) == 0 && ok;
    if (!ok || rename(tmp, path)) { unlink(tmp); return 0; }
    return 1;
}

static int cmd_params(const char *dir, const char *out) {
    jv *all = jnew(J_OBJ);
    char *apps = join(dir, "apps");
    list names = record_names(dir), unpainted = { 0 };
    for (size_t i = 0; i < names.n; i++) {
        char *p = join(apps, names.s[i]);
        jv *r = parse_file(p);
        const char *bid = is(r, J_OBJ) ? str(r, "bundle_id") : NULL;
        if (!bid || !is(get(r, "fixes"), J_OBJ)) {
            fprintf(stderr, "records: %s: not a usable record (run records check)\n", p);
            return 1;
        }
        if (count(get(r, "fixes"))) jpush(all, xstrdup(bid), get(r, "fixes"));
        if (is(get(r, "paints"), J_FALSE)) add(&unpainted, bid);
    }
    /* the apps that paint themselves: no painting fixes there (proof/CONTRACT.md, "fixes.plist") */
    if (unpainted.n) {
        sort(&unpainted);
        jv *a = jnew(J_ARR);
        for (size_t i = 0; i < unpainted.n; i++) { jv *s = jnew(J_STR); s->s = unpainted.s[i]; jpush(a, NULL, s); }
        jpush(all, xstrdup("unpainted"), a);
    }
    /* the fixes switched off, for every process (proof/CONTRACT.md, "fixes.plist") */
    jv *m = parse_file(join(dir, "fixes.json"));
    jv *fixes = is(m, J_OBJ) ? get(m, "fixes") : NULL;
    list off = { 0 };
    for (size_t i = 0; is(fixes, J_ARR) && i < fixes->cnt; i++) {
        jv *f = fixes->v[i];
        if (is(f, J_OBJ) && is_one(get(f, "off")) && str(f, "id")) add(&off, str(f, "id"));
    }
    if (off.n) {
        sort(&off);
        jv *a = jnew(J_ARR);
        for (size_t i = 0; i < off.n; i++) { jv *s = jnew(J_STR); s->s = off.s[i]; jpush(a, NULL, s); }
        jpush(all, xstrdup("off"), a);
    }
    if (!write_plist(out, all)) { fprintf(stderr, "records: cannot write %s\n", out); return 1; }
    return 0;
}

/* only from a tree records check passes (its report goes to stderr): a
   record that says proven but fails the gate never reaches the allow list */
static int cmd_allow(const char *dir, const char *refpath, const char *corpus, const char *appsref) {
    fflush(stdout);
    int out = dup(1);
    dup2(2, 1);
    int st = cmd_check(dir, refpath, corpus, appsref);
    fflush(stdout);
    dup2(out, 1);
    close(out);
    if (st) return 1;
    list ids = { 0 };
    char *apps = join(dir, "apps");
    list names = record_names(dir);
    for (size_t i = 0; i < names.n; i++) {
        jv *r = parse_file(join(apps, names.s[i]));
        const char *v = is(r, J_OBJ) ? str(r, "verdict") : NULL;
        if (v && !strcmp(v, "proven") && str(r, "bundle_id")) add(&ids, str(r, "bundle_id"));
    }
    sort(&ids);
    for (size_t i = 0; i < ids.n; i++) printf("allow: %s\n", ids.s[i]);
    return 0;
}

int main(int argc, char **argv) {
    if (argc >= 4 && argc % 2 == 0 && (!strcmp(argv[1], "check") || !strcmp(argv[1], "allow"))) {
        const char *corpus = NULL, *appsref = NULL;
        int ok = 1;
        for (int i = 4; i < argc; i += 2) {
            if (!strcmp(argv[i], "--expect-apps")) corpus = argv[i + 1];
            else if (!strcmp(argv[i], "--apps-reference")) appsref = argv[i + 1];
            else if (!strcmp(argv[i], "--apps-bars")) g_bars = argv[i + 1];
            else ok = 0;
        }
        if (ok) return !strcmp(argv[1], "check") ? cmd_check(argv[2], argv[3], corpus, appsref)
                                                 : cmd_allow(argv[2], argv[3], corpus, appsref);
    }
    if (argc == 4 && !strcmp(argv[1], "params")) return cmd_params(argv[2], argv[3]);
    fprintf(stderr, "usage: records check <proof-dir> <reference-file>|- [--expect-apps <corpus-dir>] [--apps-reference <apps-ref> [--apps-bars <bars>]] | params <proof-dir> <out.plist> | allow <proof-dir> <reference-file> [the same options as check]\n");
    return 2;
}
