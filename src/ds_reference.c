#include "ds_reference.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { char name[64]; double rgba[4]; } ds_ref_entry;
struct ds_reference { ds_ref_entry *e; int n; };

ds_reference *ds_reference_load(const char *path){
    FILE *f = path ? fopen(path, "r") : NULL;
    if (!f) return NULL;
    ds_reference *r = calloc(1, sizeof *r);
    if (!r){ fclose(f); return NULL; }
    char line[256];
    while (fgets(line, sizeof line, f)){
        char *hash = strchr(line, '#'); if (hash) *hash = 0;
        char name[64]; double a,b,c,d;
        /* "name = r g b a" ; %63s stops at whitespace, so the '=' is a separate token */
        if (sscanf(line, " %63s = %lf %lf %lf %lf", name, &a,&b,&c,&d) == 5){
            ds_ref_entry *grown = realloc(r->e, (r->n + 1) * sizeof *grown);
            if (!grown) continue;
            r->e = grown;
            strncpy(r->e[r->n].name, name, sizeof r->e[r->n].name - 1);
            r->e[r->n].name[sizeof r->e[r->n].name - 1] = 0;
            r->e[r->n].rgba[0]=a; r->e[r->n].rgba[1]=b; r->e[r->n].rgba[2]=c; r->e[r->n].rgba[3]=d;
            r->n++;
        }
    }
    fclose(f);
    return r;
}

void ds_reference_free(ds_reference *r){ if (r){ free(r->e); free(r); } }

int ds_reference_lookup(const ds_reference *r, const char *name, double out[4]){
    if (!r || !name) return 0;
    for (int i = 0; i < r->n; i++)
        if (strcmp(r->e[i].name, name) == 0){
            for (int k=0;k<4;k++) out[k] = r->e[i].rgba[k];
            return 1;
        }
    return 0;
}

int ds_reference_count(const ds_reference *r){ return r ? r->n : 0; }
