#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <assert.h>

/* covreport core, defined in covreport.c */
int covreport_run(const char *logpath, const char *catpath, FILE *out);

static void write_file(const char *p, const char *c){ FILE *f=fopen(p,"w"); assert(f); fputs(c,f); fclose(f); }
static int file_contains(const char *p, const char *needle){
    FILE *f=fopen(p,"r"); if(!f) return 0;
    char buf[8192]; size_t n=fread(buf,1,sizeof buf-1,f); buf[n]=0; fclose(f);
    return strstr(buf, needle) != NULL;
}

int main(void){
    const char *log="/tmp/it_cov.log", *cat="/tmp/it_cov.dark", *rep="/tmp/it_cov.report";
    write_file(log,
        "# coverage pid=1\n"
        "CUIDRAW widget=kCUIWidgetScrollViewLegacy treat=PASS\n"
        "CUIDRAW widget=kCUIWidgetScrollViewLegacy treat=PASS\n"
        "NSCOLOR sel=textBackgroundColor handled=0\n"
        "NSCOLOR sel=windowBackgroundColor handled=1\n"
        "VIEW class=NSTextView affected=0\n"
        "VIEW class=NSTableView affected=1\n");
    write_file(cat,
        "windowBackgroundColor = 0.196 0.196 0.196 1.000\n"
        "textColor = 0.850 0.850 0.850 1.000\n");

    FILE *out=fopen(rep,"w"); assert(out);
    int rc = covreport_run(log, cat, out);
    fclose(out);
    assert(rc == 0);

    /* coverage holes: passed widget + unhandled color + unaffected view appear */
    assert(file_contains(rep, "kCUIWidgetScrollViewLegacy"));
    assert(file_contains(rep, "textBackgroundColor"));
    assert(file_contains(rep, "NSTextView"));
    /* a handled color + a themed/affected item should NOT be listed as a hole */
    assert(!file_contains(rep, "NSTableView"));   /* affected=1, not a hole */
    /* fidelity: our windowBackgroundColor (0.16) vs ref (0.196) reported */
    assert(file_contains(rep, "windowBackgroundColor"));
    assert(file_contains(rep, "0.196"));

    printf("COVREPORT OK\n");
    return 0;
}
