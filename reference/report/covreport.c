#include "ds_reference.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

/* Small name->count tally with insertion order preserved for stable output. */
#define MAXK 256
typedef struct { char name[128]; int count; } tally;
static void tally_add(tally *t, int *n, const char *name){
    for (int i=0;i<*n;i++) if (strcmp(t[i].name,name)==0){ t[i].count++; return; }
    if (*n<MAXK){ strncpy(t[*n].name,name,sizeof t[*n].name-1); t[*n].name[sizeof t[*n].name-1]=0; t[*n].count=1; (*n)++; }
}
static int cmp_desc(const void *a, const void *b){
    const tally *x=a,*y=b;
    if (y->count != x->count) return y->count - x->count;
    return strcmp(x->name, y->name);
}
static void dump_tally(FILE *out, const char *header, tally *t, int n){
    qsort(t, n, sizeof *t, cmp_desc);
    fprintf(out, "%s\n", header);
    for (int i=0;i<n;i++) fprintf(out, "  %-32s x%d\n", t[i].name, t[i].count);
    if (n==0) fprintf(out, "  (none)\n");
}

/* our substituted values (ds_palette.h / ds_textcolor.c) for fidelity deltas */
static int ours_value(const char *sel, double v[4]){
    struct { const char *s; double r,g,b; } M[] = {
        {"controlTextColor",0.90,0.90,0.92},{"textColor",0.90,0.90,0.92},
        {"headerTextColor",0.90,0.90,0.92},{"selectedControlTextColor",0.90,0.90,0.92},
        {"disabledControlTextColor",0.90,0.90,0.92},{"windowBackgroundColor",0.16,0.16,0.17},
        {"controlColor",0.24,0.24,0.25},{"controlBackgroundColor",0.24,0.24,0.25},{0,0,0,0} };
    for (int i=0; M[i].s; i++) if (strcmp(M[i].s,sel)==0){ v[0]=M[i].r; v[1]=M[i].g; v[2]=M[i].b; v[3]=1.0; return 1; }
    return 0;
}

int covreport_run(const char *logpath, const char *catpath, FILE *out){
    FILE *f = fopen(logpath, "r");
    if (!f) return 1;
    tally widgets[MAXK], colors[MAXK], views[MAXK];
    int nw=0,nc=0,nv=0;
    char line[512];
    while (fgets(line, sizeof line, f)){
        char a[256], b[64];
        if (sscanf(line, "CUIDRAW widget=%255s treat=%63s", a, b)==2){
            if (strcmp(b,"PASS")==0) tally_add(widgets,&nw,a);
        } else if (sscanf(line, "NSCOLOR sel=%255s handled=%63s", a, b)==2){
            if (strcmp(b,"0")==0) tally_add(colors,&nc,a);
        } else {
            int aff;
            if (sscanf(line, "VIEW class=%255s affected=%d", a, &aff)==2 && aff==0)
                tally_add(views,&nv,a);
        }
    }
    fclose(f);

    fprintf(out, "COVERAGE HOLES (passed / unhandled / unaffected, by frequency)\n");
    dump_tally(out, "widgets (CUIDraw PASS):", widgets, nw);
    dump_tally(out, "colors (NSColor handled=0):", colors, nc);
    dump_tally(out, "views (affected=0):", views, nv);

    fprintf(out, "\nFIDELITY DELTAS vs %s\n", catpath);
    ds_reference *ref = ds_reference_load(catpath);
    if (!ref){ fprintf(out, "  (catalogue unreadable)\n"); return 0; }
    const char *SELS[] = { "windowBackgroundColor","controlColor","controlBackgroundColor",
                           "textColor","controlTextColor","headerTextColor", (void*)0 };
    for (const char **p=SELS; *p; ++p){
        double ours[4], refv[4];
        if (ours_value(*p, ours) && ds_reference_lookup(ref, *p, refv)){
            double d = 0; for (int k=0;k<3;k++){ double e=ours[k]-refv[k]; if (fabs(e)>d) d=fabs(e); }
            fprintf(out, "  %-28s ours %.2f,%.2f,%.2f  ref %.3f,%.3f,%.3f  d%.3f\n",
                    *p, ours[0],ours[1],ours[2], refv[0],refv[1],refv[2], d);
        }
    }
    ds_reference_free(ref);
    return 0;
}

#ifndef COVREPORT_NO_MAIN
int main(int argc, char **argv){
    if (argc != 3){ fprintf(stderr, "usage: covreport <coverage.log> <catalogue.dark>\n"); return 2; }
    return covreport_run(argv[1], argv[2], stdout);
}
#endif
