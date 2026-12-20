/* platform: host-agnostic */
/* tests/locate-test.c: when the helper starts Core Location (helper/dm_locate.h). */
#include "../helper/dm_locate.h"
#include <stdio.h>

static int fails;
static void expect(const char *name, int got, int want)
{
    if (got == want) printf("ok - %s\n", name);
    else { printf("FAIL - %s (got %d, want %d)\n", name, got, want); fails++; }
}

int main(void)
{
    dm_locate_state s;
    /* auto_on, services_enabled, auth, user_turned_on, running, denied */
#define S(a, e, au, u, r, d) (s.auto_on = a, s.services_enabled = e, s.auth = au, s.user_turned_on = u, \
                              s.running = r, s.denied = d, &s)
    expect("auto_off_never",              dm_locate_should_start(S(0, 1, DM_LOC_AUTHORIZED, 1, 0, 0)), 0);
    expect("running_not_again",           dm_locate_should_start(S(1, 1, DM_LOC_AUTHORIZED, 0, 1, 0)), 0);
    expect("authorized_at_launch",        dm_locate_should_start(S(1, 1, DM_LOC_AUTHORIZED, 0, 0, 0)), 1);
    expect("undecided_at_launch_no_prompt", dm_locate_should_start(S(1, 1, DM_LOC_NOT_DETERMINED, 0, 0, 0)), 0);
    expect("undecided_user_turned_on",    dm_locate_should_start(S(1, 1, DM_LOC_NOT_DETERMINED, 1, 0, 0)), 1);
    expect("services_off_waits",          dm_locate_should_start(S(1, 0, DM_LOC_NOT_DETERMINED, 1, 0, 0)), 0);
    expect("services_back_retries",       dm_locate_should_start(S(1, 1, DM_LOC_NOT_DETERMINED, 1, 0, 0)), 1);
    expect("system_denied",               dm_locate_should_start(S(1, 1, DM_LOC_DENIED, 1, 0, 0)), 0);
    expect("denied_this_run_no_loop",     dm_locate_should_start(S(1, 1, DM_LOC_AUTHORIZED, 0, 0, 1)), 0);

    /* events: what to do, and the state after */
    dm_locate_state e;
#define E(a, en, au, u, r, d) (e.auto_on = a, e.services_enabled = en, e.auth = au, e.user_turned_on = u, \
                               e.running = r, e.denied = d, &e)
    expect("auto_on_undecided_starts",  dm_locate_on(E(1, 1, DM_LOC_NOT_DETERMINED, 0, 0, 0), DM_LOC_EV_AUTO_ON), DM_LOC_START);
    expect("  running_after",           e.running, 1);
    expect("launch_undecided_keeps",    dm_locate_on(E(1, 1, DM_LOC_NOT_DETERMINED, 0, 0, 0), DM_LOC_EV_STEP), DM_LOC_KEEP);
    expect("auto_off_stops",            dm_locate_on(E(0, 1, DM_LOC_AUTHORIZED, 1, 1, 0), DM_LOC_EV_AUTO_OFF), DM_LOC_STOP);
    expect("  not_running_after",       e.running, 0);
    expect("  user_turned_on_cleared",  e.user_turned_on, 0);
    expect("denial_error_stops",        dm_locate_on(E(1, 1, DM_LOC_AUTHORIZED, 1, 1, 0), DM_LOC_EV_DENIED_ERROR), DM_LOC_STOP);
    expect("  denied_after",            e.denied, 1);
    expect("  then_no_retry_loop",      dm_locate_on(&e, DM_LOC_EV_STEP), DM_LOC_KEEP);
    expect("allow_after_denial_starts", dm_locate_on(E(1, 1, DM_LOC_AUTHORIZED, 0, 0, 1), DM_LOC_EV_AUTH_CHANGED), DM_LOC_START);
    expect("  denied_cleared",          e.denied, 0);
    expect("allow_with_auto_off_keeps", dm_locate_on(E(0, 1, DM_LOC_AUTHORIZED, 0, 0, 1), DM_LOC_EV_AUTH_CHANGED), DM_LOC_KEEP);
    expect("revoked_stops",             dm_locate_on(E(1, 1, DM_LOC_DENIED, 0, 1, 0), DM_LOC_EV_AUTH_CHANGED), DM_LOC_STOP);
    expect("services_off_stops",        dm_locate_on(E(1, 0, DM_LOC_AUTHORIZED, 0, 1, 0), DM_LOC_EV_STEP), DM_LOC_STOP);
    expect("  not_running_after",       e.running, 0);
    e.services_enabled = 1;
    expect("services_back_restarts",    dm_locate_on(&e, DM_LOC_EV_STEP), DM_LOC_START);
    expect("running_step_keeps",        dm_locate_on(E(1, 1, DM_LOC_AUTHORIZED, 0, 1, 0), DM_LOC_EV_STEP), DM_LOC_KEEP);

    if (fails) { printf("LOCATE FAIL\n"); return 1; }
    printf("LOCATE OK\n");
    return 0;
}
