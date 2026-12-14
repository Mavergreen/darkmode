/* platform: host-agnostic
   The sun and the Auto schedule: plain C99, UTC throughout, so the same test runs on a modern Mac,
   on Linux and in the 10.9 build. Prints SCHEDULE OK, or SCHEDULE FAIL: <case> for each failing case. */
#define _POSIX_C_SOURCE 200809L
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "ds_schedule.h"
#include "ds_sun.h"
#include "ds_zonetab.h"

static int failures;
static const char *casename;
static void fail(const char *what, int line)
{
    printf("SCHEDULE FAIL: %s (%s, line %d)\n", casename, what, line);
    failures++;
}
#define CHECK(c) do { if (!(c)) fail(#c, __LINE__); } while (0)

/* days since 1970-01-01 of a proleptic Gregorian date */
static long days_from_civil(int y, int m, int d)
{
    long yy = y - (m <= 2), era = (yy >= 0 ? yy : yy - 399) / 400;
    long yoe = yy - era * 400, doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + doe - 719468;
}
static time_t utc(int y, int m, int d, int hh, int mm)
{
    return (time_t)(days_from_civil(y, m, d) * 86400L + hh * 3600L + mm * 60L);
}

static const ds_place NYC = { 40.7128, -74.0060 };

/* the simulated machine */
typedef struct {
    time_t now;
    double idle;
    int have_place;
    ds_place place;
    time_t busy_from, busy_to;   /* idle is 10 s in [busy_from, busy_to), else idle */
    double idle_otherwise;
    time_t tz_at;                /* run(..., 1) sets TZ=Asia/Tokyo when now reaches this time */
} sim;
static time_t sim_now(void *c) { return ((sim *)c)->now; }
static double sim_idle(void *c)
{
    sim *s = c;
    return (s->now >= s->busy_from && s->now < s->busy_to) ? 10.0 : s->idle_otherwise;
}
static int sim_place(void *c, ds_place *out)
{
    sim *s = c;
    if (!s->have_place) return -1;
    *out = s->place;
    return 0;
}
static void sim_init(sim *s, time_t t)
{
    memset(s, 0, sizeof *s);
    s->now = t;
    s->have_place = 1;
    s->place = NYC;
    s->idle_otherwise = 600;
}
static ds_auto_sources sim_sources(sim *s)
{
    ds_auto_sources a;
    a.now = sim_now; a.idle_seconds = sim_idle; a.place = sim_place; a.ctx = s;
    return a;
}

#define MAXSW 64
typedef struct { int n; time_t at[MAXSW]; int to_dark[MAXSW]; } switches;

/* tick every 60 s from s->now for `days` days; the mode starts as the sun says */
static switches run(sim *s, int days, int tz_switch)
{
    switches r; ds_auto_sources a = sim_sources(s);
    time_t end = s->now + days * 86400L, next;
    int dark;
    memset(&r, 0, sizeof r);
    dark = ds_sun_is_dark(s->place, s->now, &next);
    for (; s->now < end; s->now += 60) {
        time_t recheck = 0;
        ds_auto_action act;
        if (tz_switch && s->now == s->tz_at) { setenv("TZ", "Asia/Tokyo", 1); tzset(); }
        act = ds_auto_step(&a, dark, 0, &recheck);
        if (act != DS_AUTO_WAIT && r.n < MAXSW) {
            dark = (act == DS_AUTO_DARK);
            r.at[r.n] = s->now; r.to_dark[r.n++] = dark;
        }
    }
    return r;
}

/* the day's events as minutes after midnight UTC -> time_t */
static void events(ds_place p, int y, int m, int d, time_t *rise, time_t *set)
{
    double r, st;
    long base = days_from_civil(y, m, d) * 86400L;
    ds_sun_events(p.lat, p.lon, y, m, d, &r, &st);
    *rise = (time_t)(base + (long)floor(r * 60.0 + 0.5));
    *set = (time_t)(base + (long)floor(st * 60.0 + 0.5));
}

static int near_min(double got, double want, double tol) { return fabs(got - want) <= tol; }

static void nyc_june(void)
{
    double r, s;
    int rc = ds_sun_events(NYC.lat, NYC.lon, 2026, 6, 21, &r, &s);
    CHECK(rc == 0);
    CHECK(near_min(r, 9 * 60 + 25, 2));
    CHECK(near_min(s, 24 * 60 + 31, 2));
}
static void nyc_december(void)
{
    double r, s;
    int rc = ds_sun_events(NYC.lat, NYC.lon, 2026, 12, 21, &r, &s);
    CHECK(rc == 0);
    CHECK(near_min(r, 12 * 60 + 17, 2));
    CHECK(near_min(s, 21 * 60 + 32, 2));
}
static void tromso_polar(void)
{
    double r, s;
    sim m; switches w;
    CHECK(ds_sun_events(69.6496, 18.9560, 2026, 6, 21, &r, &s) == 1);
    CHECK(ds_sun_events(69.6496, 18.9560, 2026, 12, 21, &r, &s) == -1);
    sim_init(&m, utc(2026, 6, 21, 0, 0));
    m.place.lat = 69.6496; m.place.lon = 18.9560;
    w = run(&m, 7, 0);
    CHECK(w.n == 0);
    { time_t nx; CHECK(ds_sun_is_dark(m.place, m.now, &nx) == 0); }
    sim_init(&m, utc(2026, 12, 21, 0, 0));
    m.place.lat = 69.6496; m.place.lon = 18.9560;
    w = run(&m, 7, 0);
    CHECK(w.n == 0);
    { time_t nx; CHECK(ds_sun_is_dark(m.place, m.now, &nx) == 1); }
}

/* Hourly over `days` UTC dates from y-m-d: on a date that is up (or down) all day the answer is light
   (or dark) all day, whatever its neighbours hold; on a date with events it is light exactly from that
   date's sunrise to its sunset. Returns the number of dates that were all-up or all-down. */
static int season_edge(ds_place p, int y, int m, int d, int days)
{
    long day0 = ds_days_from_civil(y, m, d);
    int i, h, polar = 0;
    for (i = 0; i < days; i++) {
        int yy, mm, dd;
        double r, st;
        long base;
        int status;
        ds_civil_from_days(day0 + i, &yy, &mm, &dd);
        status = ds_sun_events(p.lat, p.lon, yy, mm, dd, &r, &st);
        base = (day0 + i) * 86400L;
        polar += status != 0;
        for (h = 0; h < 24; h++) {
            time_t t = (time_t)(base + h * 3600L), nx;
            int dark = ds_sun_is_dark(p, t, &nx);
            int want = status ? status < 0
                              : !(t >= (time_t)floor(base + r * 60.0 + 0.5) && t < (time_t)floor(base + st * 60.0 + 0.5));
            if (dark != want) { fail("season edge disagrees with that date's events", __LINE__);
                                printf("  %04d-%02d-%02d %02d:00 UTC: dark=%d want %d\n", yy, mm, dd, h, dark, want); }
            CHECK(nx > t);
        }
    }
    return polar;
}
static void tromso_season_edges(void)
{
    ds_place p = { 69.6496, 18.9560 };
    CHECK(season_edge(p, 2026, 5, 15, 8) > 0);     /* midnight sun begins */
    CHECK(season_edge(p, 2026, 7, 22, 8) > 0);     /* and ends */
    CHECK(season_edge(p, 2026, 11, 20, 10) > 0);   /* polar night begins */
    CHECK(season_edge(p, 2027, 1, 10, 10) > 0);    /* and ends */
    season_edge(p, 2026, 3, 1, 31);
    season_edge(p, 2026, 9, 1, 30);
}

/* *next is never later than the first instant the answer changes: from every half hour of `days` UTC dates,
   the answer holds (checked every 5 minutes, and a second before *next) until *next. */
static void next_holds(ds_place p, int y, int m, int d, int days)
{
    long t0 = ds_days_from_civil(y, m, d) * 86400L;
    long t;
    for (t = t0; t < t0 + days * 86400L; t += 1800) {
        time_t nx, nx2;
        int d0 = ds_sun_is_dark(p, (time_t)t, &nx);
        long s;
        CHECK(nx > (time_t)t);
        for (s = t + 300; s < (long)nx; s += 300)
            if (ds_sun_is_dark(p, (time_t)s, &nx2) != d0) {
                fail("the answer changes before *next", __LINE__);
                printf("  from t=%ld (+%ld s) next=%ld, changed by %ld\n", t, (long)nx - t, (long)nx, s);
                break;
            }
        if (s >= (long)nx && ds_sun_is_dark(p, nx - 1, &nx2) != d0) {
            fail("the answer changes before *next", __LINE__);
            printf("  from t=%ld next=%ld, changed one second before\n", t, (long)nx);
        }
    }
}
static void tromso_next_holds(void)
{
    ds_place p = { 69.6496, 18.9560 };
    next_holds(p, 2026, 5, 15, 8);
    next_holds(p, 2026, 7, 22, 8);
    next_holds(p, 2026, 11, 20, 10);
    next_holds(p, 2027, 1, 10, 10);
    next_holds(p, 2026, 3, 1, 31);
    next_holds(p, 2026, 9, 1, 30);
}

static void check_week(const switches *w)
{
    int i, n = 0;
    CHECK(w->n == 14);
    for (i = 0; i < 7; i++) {
        time_t rise, set, ev[2];
        int k;
        events(NYC, 2026, 3, 5 + i, &rise, &set);
        ev[0] = rise; ev[1] = set;
        for (k = 0; k < 2; k++) {
            int j, found = 0;
            for (j = 0; j < w->n; j++)
                if (w->at[j] >= ev[k] && w->at[j] - ev[k] <= 120 && w->to_dark[j] == k) found = 1;
            CHECK(found);
            n += found;
        }
    }
    CHECK(n == 14);
}
/* 2026-03-05 to 03-12 holds New York's change to daylight time (03-08), but Auto works in UTC
   throughout: this case does not exercise that change, it only shows a week's 14 switches */
static void week_switches(void)
{
    sim m; switches w;
    sim_init(&m, utc(2026, 3, 5, 0, 0));
    w = run(&m, 7, 0);
    check_week(&w);
}
static void waits_for_idle(void)
{
    sim m; switches w;
    time_t rise, set;
    int i, found = 0;
    events(NYC, 2026, 3, 6, &rise, &set);
    sim_init(&m, utc(2026, 3, 5, 0, 0));
    m.busy_from = set; m.busy_to = set + 20 * 60;
    w = run(&m, 3, 0);
    for (i = 0; i < w.n; i++)
        if (w.to_dark[i] && w.at[i] >= set - 3600 && w.at[i] < set + 86400L / 2) {
            found = 1;
            CHECK(w.at[i] >= set + 20 * 60);
            CHECK(w.at[i] < set + 20 * 60 + 120);
        }
    CHECK(found);
    /* the answer while busy is WAIT, recheck when 60 s of idleness would be reached */
    {
        ds_auto_sources a = sim_sources(&m);
        time_t rc = 0;
        m.now = set + 5 * 60 + 1;   /* sun down; mode still light; idle 10 */
        CHECK(ds_auto_step(&a, 0, 0, &rc) == DS_AUTO_WAIT);
        CHECK(rc == m.now + 50);
    }
}
static void wake_is_immediate(void)
{
    sim m; ds_auto_sources a; time_t rc = 0, rise, set;
    events(NYC, 2026, 3, 6, &rise, &set);
    sim_init(&m, set + 3 * 3600);
    m.idle_otherwise = 0;
    a = sim_sources(&m);
    CHECK(ds_auto_step(&a, 0, 1, &rc) == DS_AUTO_DARK);
    CHECK(ds_auto_step(&a, 0, 0, &rc) == DS_AUTO_WAIT);   /* not immediate: idle 0 waits */
    CHECK(rc == m.now + 60);
}
static void clock_jump(void)
{
    sim m; ds_auto_sources a; time_t rc = 0, rise, set, nx;
    events(NYC, 2026, 3, 6, &rise, &set);
    sim_init(&m, rise - 3 * 3600);
    a = sim_sources(&m);
    CHECK(ds_sun_is_dark(NYC, m.now, &nx) == 1);
    CHECK(ds_auto_step(&a, 1, 0, &rc) == DS_AUTO_WAIT);
    CHECK(rc == rise || (rc >= rise - 60 && rc <= rise + 60));
    m.now += 9 * 3600;
    CHECK(ds_auto_step(&a, 1, 0, &rc) == DS_AUTO_LIGHT);
}
/* a regression guard, not evidence: Auto reads no local time today, so this passes by
   construction; it fails only if something starts to (a TZ change mid-week moves no switch) */
static void timezone_irrelevant(void)
{
    sim m, m2; switches a, b; int i;
    const char *old = getenv("TZ");
    char *keep = old ? strdup(old) : NULL;
    setenv("TZ", "America/New_York", 1); tzset();
    sim_init(&m, utc(2026, 3, 5, 0, 0));
    a = run(&m, 7, 0);
    sim_init(&m2, utc(2026, 3, 5, 0, 0));
    m2.tz_at = utc(2026, 3, 7, 12, 0);
    b = run(&m2, 7, 1);
    CHECK(a.n == 14 && b.n == 14);
    for (i = 0; i < a.n && i < b.n; i++) CHECK(a.at[i] == b.at[i]);
    check_week(&b);
    if (keep) { setenv("TZ", keep, 1); free(keep); } else unsetenv("TZ");
    tzset();
}
/* an idle time that could not be read (NaN, or negative) counts as no idleness: WAIT, recheck in 60 s */
static void bad_idle(void)
{
    sim m; ds_auto_sources a; time_t rc = 0, rise, set;
    events(NYC, 2026, 3, 6, &rise, &set);
    sim_init(&m, set + 3 * 3600);
    a = sim_sources(&m);
    m.idle_otherwise = NAN;
    CHECK(ds_auto_step(&a, 0, 0, &rc) == DS_AUTO_WAIT);
    CHECK(rc == m.now + 60);
    m.idle_otherwise = -5;
    CHECK(ds_auto_step(&a, 0, 0, &rc) == DS_AUTO_WAIT);
    CHECK(rc == m.now + 60);
}
static void no_place(void)
{
    sim m; ds_auto_sources a; time_t rc = 0;
    int i, switched = 0;
    sim_init(&m, utc(2026, 3, 5, 0, 0));
    m.have_place = 0;
    a = sim_sources(&m);
    for (i = 0; i < 1440; i++, m.now += 60) {
        if (ds_auto_step(&a, i & 1, 0, &rc) != DS_AUTO_WAIT) switched = 1;
        CHECK(rc == m.now + 3600);
    }
    CHECK(!switched);
    CHECK(ds_auto_step(&a, 0, 1, &rc) == DS_AUTO_WAIT);
}
static void zonetab_parses(void)
{
    char path[] = "schedule-zonetab-XXXXXX";
    FILE *f;
    int fd = mkstemp(path);
    ds_place p;
    CHECK(fd >= 0);
    if (fd < 0) return;
    f = fdopen(fd, "w");
    fputs("# comment\nUS\t+404251-0740023\tAmerica/New_York\tEastern (most areas)\n"
          "JP\t+353916+1394441\tAsia/Tokyo\n"
          "AU\t-3352+15113\tAustralia/Sydney\tNew South Wales\n"          /* DDMM, south and east */
          "US\t+4043-07400\tAmerica/DDMM\n"                               /* DDMM, north and west */
          "XX\t+40x3-07400\tBad/Letter\n"                                  /* malformed coordinate */
          "XX\t+4043-0740\tBad/Length\n"
          "XX\t4043-07400\tBad/NoSign\n"
          "XX\t+4043\tBad/OnePart\n"
          "XX\tBad/TooFew\n"
          "Bad/NoTabs\n", f);
    fclose(f);
    CHECK(ds_zonetab_place(path, "America/New_York", &p) == 0);
    CHECK(fabs(p.lat - 40.7142) < 0.0001 && fabs(p.lon - -74.0064) < 0.0001);
    CHECK(ds_zonetab_place(path, "Asia/Tokyo", &p) == 0);
    CHECK(fabs(p.lat - 35.6544) < 0.0001 && fabs(p.lon - 139.7447) < 0.0001);
    CHECK(ds_zonetab_place(path, "Australia/Sydney", &p) == 0);
    CHECK(fabs(p.lat - -33.8667) < 0.0001 && fabs(p.lon - 151.2167) < 0.0001);
    CHECK(ds_zonetab_place(path, "America/DDMM", &p) == 0);
    CHECK(fabs(p.lat - 40.7167) < 0.0001 && fabs(p.lon - -74.0) < 0.0001);
    p.lat = p.lon = 7;
    CHECK(ds_zonetab_place(path, "Bad/Letter", &p) == -1);
    CHECK(ds_zonetab_place(path, "Bad/Length", &p) == -1);
    CHECK(ds_zonetab_place(path, "Bad/NoSign", &p) == -1);
    CHECK(ds_zonetab_place(path, "Bad/OnePart", &p) == -1);
    CHECK(ds_zonetab_place(path, "Bad/TooFew", &p) == -1);
    CHECK(ds_zonetab_place(path, "Bad/NoTabs", &p) == -1);
    CHECK(p.lat == 7 && p.lon == 7);   /* nothing misread */
    CHECK(ds_zonetab_place(path, "Etc/UTC", &p) == -1);
    unlink(path);
    CHECK(ds_zonetab_place(path, "America/New_York", &p) == -1);   /* the file is gone */
    CHECK(ds_zonetab_place("/nonexistent/zone.tab", "America/New_York", &p) == -1);
}

/* no file or no zone named: no place, not a crash */
static void zonetab_null(void)
{
    ds_place p;
    CHECK(ds_zonetab_place(NULL, "America/New_York", &p) == -1);
    CHECK(ds_zonetab_place("/usr/share/zoneinfo/zone.tab", NULL, &p) == -1);
}

int main(void)
{
    static const struct { const char *n; void (*f)(void); } cases[] = {
        { "nyc_june", nyc_june }, { "nyc_december", nyc_december }, { "tromso_polar", tromso_polar }, { "tromso_season_edges", tromso_season_edges },
        { "tromso_next_holds", tromso_next_holds },
        { "week_switches", week_switches }, { "waits_for_idle", waits_for_idle },
        { "wake_is_immediate", wake_is_immediate }, { "clock_jump", clock_jump },
        { "timezone_irrelevant", timezone_irrelevant }, { "no_place", no_place },
        { "zonetab_parses", zonetab_parses }, { "bad_idle", bad_idle }, { "zonetab_null", zonetab_null },
    };
    size_t i;
    for (i = 0; i < sizeof cases / sizeof *cases; i++) { casename = cases[i].n; cases[i].f(); }
    if (failures) return 1;
    puts("SCHEDULE OK");
    return 0;
}
