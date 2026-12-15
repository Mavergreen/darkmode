/* platform: host-agnostic */
#ifndef DS_SUN_H
#define DS_SUN_H
/* Sunrise and sunset by NOAA's general solar position equations (the Solar Calculator's), in plain
   C99: no Apple frameworks, no locale, no time zone. Everything is UTC. */
#include <time.h>

typedef struct { double lat, lon; } ds_place;   /* degrees, north and east positive */

/* Days since 1970-01-01 of a proleptic Gregorian date, and the inverse. */
long ds_days_from_civil(int y, int m, int d);
void ds_civil_from_days(long days, int *y, int *m, int *d);

/* NOAA's algorithm. Minutes after 00:00 UTC of that UTC date (may fall outside 0..1440).
   Returns 0, or 1 if the sun is up all day, -1 if it is down all day. */
int ds_sun_events(double lat, double lon, int y, int m, int d, double *rise, double *set);

/* Dark at t? *next = the next sunrise or sunset after t; with neither within 48 h, t + 6 h.
   Works only in UTC (the events of the UTC dates before, of and after t's, merged and sorted), so
   a time-zone change cannot move a switch. */
int ds_sun_is_dark(ds_place p, time_t t, time_t *next);
#endif
