#ifndef DS_REFERENCE_H
#define DS_REFERENCE_H
#include <stddef.h>

/* A parsed Dark Mode reference catalogue: name -> {r,g,b,a} (sRGB, [0,1]). */
typedef struct ds_reference ds_reference;

/* Parse a catalogue file ("name = r g b a" lines; '#' comments; blanks ignored;
   malformed lines skipped). Returns NULL only on alloc failure or unreadable file. */
ds_reference *ds_reference_load(const char *path);
void          ds_reference_free(ds_reference *r);

/* Look up a color by name. On hit, fills out[4]={r,g,b,a} and returns 1; miss -> 0. */
int ds_reference_lookup(const ds_reference *r, const char *name, double out[4]);

/* Number of parsed entries. */
int ds_reference_count(const ds_reference *r);
#endif
