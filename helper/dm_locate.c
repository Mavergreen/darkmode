/* platform: host-agnostic */
#include "dm_locate.h"

int dm_locate_should_start(const dm_locate_state *s)
{
    if (!s->auto_on || s->running || !s->services_enabled || s->denied) return 0;
    switch (s->auth) {
    case DM_LOC_AUTHORIZED:     return 1;
    case DM_LOC_NOT_DETERMINED: return s->user_turned_on != 0;
    default:                    return 0;
    }
}
