#include "ds_reference.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <math.h>

static void write_file(const char *p, const char *c){ FILE *f=fopen(p,"w"); assert(f); fputs(c,f); fclose(f); }
static int near(double a, double b){ return fabs(a-b) < 1e-6; }

int main(void){
    const char *path = "/tmp/it_reference.dark";
    write_file(path,
        "# os=14.6 appearance=NSAppearanceNameDarkAqua\n"
        "windowBackgroundColor = 0.196 0.196 0.196 1.000\n"
        "labelColor            = 0.850 0.850 0.850 1.000\n"
        "\n"
        "garbage line with no equals\n"
        "textBackgroundColor = 0.118 0.118 0.118 1.000\n");

    ds_reference *r = ds_reference_load(path);
    assert(r);
    assert(ds_reference_count(r) == 3);          /* garbage + comment + blank skipped */

    double v[4];
    assert(ds_reference_lookup(r, "windowBackgroundColor", v) == 1);
    assert(near(v[0],0.196) && near(v[1],0.196) && near(v[2],0.196) && near(v[3],1.0));
    assert(ds_reference_lookup(r, "textBackgroundColor", v) == 1);
    assert(near(v[0],0.118));
    assert(ds_reference_lookup(r, "nonesuch", v) == 0);   /* miss */

    ds_reference_free(r);

    /* missing file -> NULL */
    assert(ds_reference_load("/tmp/does-not-exist-ref.dark") == NULL);

    printf("REFERENCE OK\n");
    return 0;
}
