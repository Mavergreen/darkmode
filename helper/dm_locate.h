/* platform: host-agnostic */
#ifndef DM_LOCATE_H
#define DM_LOCATE_H
/* When the helper starts Core Location. Pure C, so the decision is tested apart from Core Location.
   10.9 asks the user the first time an app starts locating, so starting is asking: it happens only
   in answer to the user's turning Auto on (user_turned_on), or when the user already said yes. At a
   launch with Auto already on and the question never asked, Auto runs on the fallback places and
   the question waits for the user's next Auto-on. */

typedef enum { DM_LOC_NOT_DETERMINED, DM_LOC_DENIED, DM_LOC_AUTHORIZED } dm_loc_auth;

typedef struct {
    int auto_on;
    int services_enabled;   /* Location Services on (off: wait; the next step or wake tries again) */
    dm_loc_auth auth;       /* the system's answer for this app (denied includes restricted) */
    int user_turned_on;     /* Auto turned on by the user since the helper last stopped locating */
    int running;            /* already started */
    int denied;             /* Core Location said kCLErrorDenied this run: no retry until Auto-on */
} dm_locate_state;

/* 1: start now. */
int dm_locate_should_start(const dm_locate_state *s);
#endif
