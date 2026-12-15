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
    int running;            /* started (Location Services going off stops it, so it restarts after) */
    int denied;             /* Core Location said kCLErrorDenied: no retry until Auto-on or an allow */
} dm_locate_state;

/* 1: start now. */
int dm_locate_should_start(const dm_locate_state *s);

typedef enum { DM_LOC_KEEP, DM_LOC_START, DM_LOC_STOP } dm_loc_action;
typedef enum {
    DM_LOC_EV_STEP,          /* a step or wake, Auto on */
    DM_LOC_EV_AUTO_ON,       /* the user turned Auto on */
    DM_LOC_EV_AUTO_OFF,
    DM_LOC_EV_DENIED_ERROR,  /* Core Location: kCLErrorDenied */
    DM_LOC_EV_AUTH_CHANGED   /* Core Location: the authorization changed (s->auth is the new one) */
} dm_loc_event;

/* The caller fills auto_on, services_enabled and auth fresh; this applies the event to the rest of
   the state and says what to do with the manager. */
dm_loc_action dm_locate_on(dm_locate_state *s, dm_loc_event ev);
#endif
