/* platform: host-agnostic */
#include "ds_sun.h"
#include <math.h>

#define PI 3.14159265358979323846
#define RAD(x) ((x) * PI / 180.0)
#define DEG(x) ((x) * 180.0 / PI)

long ds_days_from_civil(int y, int m, int d)
{
    long yy = y - (m <= 2), era = (yy >= 0 ? yy : yy - 399) / 400;
    long yoe = yy - era * 400, doy = (153L * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097L + doe - 719468L;
}

void ds_civil_from_days(long z, int *y, int *m, int *d)
{
    long era, doe, yoe, doy, mp, yy;
    z += 719468L;
    era = (z >= 0 ? z : z - 146096) / 146097;
    doe = z - era * 146097;
    yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    yy = yoe + era * 400;
    doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    mp = (5 * doy + 2) / 153;
    *d = (int)(doy - (153 * mp + 2) / 5 + 1);
    *m = (int)(mp < 10 ? mp + 3 : mp - 9);
    *y = (int)(yy + (*m <= 2));
}

/* The sun's declination (radians) and the equation of time (minutes) at Julian day jd. */
static void sun_at(double jd, double *decl, double *eqtime)
{
    double T = (jd - 2451545.0) / 36525.0;
    double L0 = fmod(280.46646 + T * (36000.76983 + T * 0.0003032), 360.0);
    double M = 357.52911 + T * (35999.05029 - 0.0001537 * T);
    double e = 0.016708634 - T * (0.000042037 + 0.0000001267 * T);
    double Mr = RAD(M);
    double C = sin(Mr) * (1.914602 - T * (0.004817 + 0.000014 * T))
             + sin(2 * Mr) * (0.019993 - 0.000101 * T) + sin(3 * Mr) * 0.000289;
    double trueLong = L0 + C;
    double omega = 125.04 - 1934.136 * T;
    double lambda = trueLong - 0.00569 - 0.00478 * sin(RAD(omega));
    double secs = 21.448 - T * (46.815 + T * (0.00059 - T * 0.001813));
    double e0 = 23.0 + (26.0 + secs / 60.0) / 60.0;
    double oc = e0 + 0.00256 * cos(RAD(omega));
    double y = tan(RAD(oc) / 2.0);
    double L0r = RAD(L0);
    y *= y;
    *decl = asin(sin(RAD(oc)) * sin(RAD(lambda)));
    *eqtime = 4.0 * DEG(y * sin(2 * L0r) - 2 * e * sin(Mr) + 4 * e * y * sin(Mr) * cos(2 * L0r)
                        - 0.5 * y * y * sin(4 * L0r) - 1.25 * e * e * sin(2 * Mr));
}

/* Hour angle (degrees) of the sun's centre at zenith 90.833 degrees; 0 if the sun is up all day
   (*status 1) or down all day (-1). */
static double hour_angle(double lat, double decl, int *status)
{
    double c = cos(RAD(90.833)) / (cos(RAD(lat)) * cos(decl)) - tan(RAD(lat)) * tan(decl);
    *status = 0;
    if (c > 1.0) { *status = -1; return 0; }
    if (c < -1.0) { *status = 1; return 0; }
    return DEG(acos(c));
}

int ds_sun_events(double lat, double lon, int y, int m, int d, double *rise, double *set)
{
    double jd0 = (double)ds_days_from_civil(y, m, d) + 2440587.5;   /* 00:00 UTC */
    double decl, eq, ha, r, s;
    int st, st2;
    sun_at(jd0 + 0.5, &decl, &eq);
    ha = hour_angle(lat, decl, &st);
    if (st) { *rise = *set = 0; return st; }
    r = 720.0 - 4.0 * (lon + ha) - eq;
    s = 720.0 - 4.0 * (lon - ha) - eq;
    /* once more at each event's own time, as the Solar Calculator does */
    sun_at(jd0 + r / 1440.0, &decl, &eq);
    ha = hour_angle(lat, decl, &st2);
    if (!st2) r = 720.0 - 4.0 * (lon + ha) - eq;
    sun_at(jd0 + s / 1440.0, &decl, &eq);
    ha = hour_angle(lat, decl, &st2);
    if (!st2) s = 720.0 - 4.0 * (lon - ha) - eq;
    *rise = r;
    *set = s;
    return 0;
}

typedef struct { time_t at; int rises; } event;

int ds_sun_is_dark(ds_place p, time_t t, time_t *next)
{
    event ev[6];
    int n = 0, i, j, dark, status = 0, prev_status = 0, next_status = 0;
    long day = (long)(t >= 0 ? t / 86400 : -((-(long)t + 86399) / 86400));
    int k;
    time_t limit;
    for (k = -1; k <= 1; k++) {
        int y, m, d;
        double r, s;
        int st;
        ds_civil_from_days(day + k, &y, &m, &d);
        st = ds_sun_events(p.lat, p.lon, y, m, d, &r, &s);
        if (k == 0) status = st;
        if (k == -1) prev_status = st;
        if (k == 1) next_status = st;
        if (st) continue;
        ev[n].at = (time_t)((double)(day + k) * 86400.0 + floor(r * 60.0 + 0.5)); ev[n++].rises = 1;
        ev[n].at = (time_t)((double)(day + k) * 86400.0 + floor(s * 60.0 + 0.5)); ev[n++].rises = 0;
    }
    for (i = 1; i < n; i++) {            /* insertion sort by time */
        event e = ev[i];
        for (j = i - 1; j >= 0 && ev[j].at > e.at; j--) ev[j + 1] = ev[j];
        ev[j + 1] = e;
    }
    for (i = 0; i < n && ev[i].at <= t; i++) ;
    if (status) {
        /* a day that is up (or down) all day is light (or dark) for its whole span, whatever its
           neighbours' events say; the next thing to look at is the day's end */
        dark = status < 0;
        limit = (time_t)((double)(day + 1) * 86400.0);
        if (i < n && ev[i].at < limit) limit = ev[i].at;
        *next = limit;
        return dark;
    }
    if (n == 0) dark = 0;                /* unreachable: only polar days have no events */
    else if (i > 0) dark = !ev[i - 1].rises;
    else if (prev_status) dark = prev_status < 0;   /* before the day's first event, after a polar day */
    else dark = ev[0].rises;             /* before them all: the opposite of the first */
    if (i < n && ev[i].at - t <= 48 * 3600L) limit = ev[i].at;
    else limit = t + 6 * 3600L;
    /* the next date is up (or down) all day: the answer flips at its midnight, if no event comes first */
    if (next_status && (next_status < 0) != dark) {
        time_t midnight = (time_t)((double)(day + 1) * 86400.0);
        if (midnight < limit) limit = midnight;
    }
    *next = limit;
    return dark;
}
