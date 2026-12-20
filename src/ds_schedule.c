/* platform: host-agnostic */
#include "ds_schedule.h"
#include <math.h>

#define DS_IDLE_NEEDED 60.0

ds_auto_action ds_auto_step(const ds_auto_sources *s, int current_dark, int immediate, time_t *recheck)
{
    time_t now = s->now(s->ctx), next = 0;
    ds_place p;
    int dark;
    double idle, wait;
    if (s->place(s->ctx, &p) != 0) { *recheck = now + 3600; return DS_AUTO_WAIT; }
    dark = ds_sun_is_dark(p, now, &next);
    if ((dark != 0) == (current_dark != 0)) { *recheck = next; return DS_AUTO_WAIT; }
    idle = s->idle_seconds(s->ctx);
    if (!(idle >= 0)) idle = 0;   /* unreadable (NaN, negative): no idleness seen */
    if (immediate || idle >= DS_IDLE_NEEDED) { *recheck = next; return dark ? DS_AUTO_DARK : DS_AUTO_LIGHT; }
    wait = ceil(DS_IDLE_NEEDED - idle);
    if (wait < 1) wait = 1;
    *recheck = now + (time_t)wait;
    return DS_AUTO_WAIT;
}
