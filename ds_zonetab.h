/* platform: host-agnostic */
#ifndef DS_ZONETAB_H
#define DS_ZONETAB_H
/* A time zone's place on Earth, from the tz database's zone.tab. Pure C99. */
#include "ds_sun.h"

/* zone.tab's ISO 6709 coordinates (+DDMM+DDDMM or +DDMMSS+DDDMMSS) for tz ("America/New_York");
   0 ok, -1 absent (no such file, no such zone, either named NULL, or zones like Etc/UTC that have no
   place). */
int ds_zonetab_place(const char *zonetab_path, const char *tz, ds_place *out);
#endif
