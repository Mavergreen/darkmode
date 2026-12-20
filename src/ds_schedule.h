/* platform: host-agnostic */
#ifndef DS_SCHEDULE_H
#define DS_SCHEDULE_H
/* Auto: when to switch between light and dark, from where the Mac is and when the user last
   touched it. Pure C99; the clock, the idle time and the place are handed in (ds_auto_sources) so
   a test can simulate a week. */
#include "ds_sun.h"

typedef struct {
    time_t (*now)(void *ctx);
    double (*idle_seconds)(void *ctx);
    int    (*place)(void *ctx, ds_place *out);   /* 0 ok, -1 no place */
    void  *ctx;
} ds_auto_sources;

typedef enum { DS_AUTO_WAIT, DS_AUTO_DARK, DS_AUTO_LIGHT } ds_auto_action;

/* If the sun's mode equals current_dark: WAIT until the next sunrise or sunset. If not: switch
   when `immediate` (login, wake, or Auto just turned on, so no idle wait) or the user has been
   idle 60 s, else WAIT and recheck when 60 s of idleness would be reached (at least 1 s on). With
   no place: WAIT, recheck in 3600 s. An idle time that is NaN or negative counts as 0.
   *recheck: when to call again. */
ds_auto_action ds_auto_step(const ds_auto_sources *s, int current_dark, int immediate, time_t *recheck);
#endif
