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

dm_loc_action dm_locate_on(dm_locate_state *s, dm_loc_event ev)
{
    switch (ev) {
    case DM_LOC_EV_AUTO_ON:      s->user_turned_on = 1; s->denied = 0; break;
    case DM_LOC_EV_AUTO_OFF:     s->user_turned_on = 0; s->auto_on = 0; break;
    case DM_LOC_EV_DENIED_ERROR: s->denied = 1; break;
    /* the user allowed it in System Preferences after a denial: the system's answer is the newer */
    case DM_LOC_EV_AUTH_CHANGED: if (s->auth == DM_LOC_AUTHORIZED) s->denied = 0; break;
    case DM_LOC_EV_STEP:         break;
    }
    if (s->running) {
        /* Location Services off stops it too, so that their coming back starts it afresh */
        if (!s->auto_on || !s->services_enabled || s->denied || s->auth == DM_LOC_DENIED) {
            s->running = 0;
            return DM_LOC_STOP;
        }
        return DM_LOC_KEEP;
    }
    if (dm_locate_should_start(s)) { s->running = 1; return DM_LOC_START; }
    return DM_LOC_KEEP;
}
