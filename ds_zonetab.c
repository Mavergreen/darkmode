/* platform: host-agnostic */
#include "ds_zonetab.h"
#include <stdio.h>
#include <string.h>

/* "+404251" or "-0740023": sign, then `deg` digits of degrees, 2 of minutes, optionally 2 of seconds */
static int parse_coord(const char *s, int len, int deg, double *out)
{
    double v;
    int i;
    if (len != 1 + deg + 2 && len != 1 + deg + 4) return -1;
    if (s[0] != '+' && s[0] != '-') return -1;
    for (i = 1; i < len; i++) if (s[i] < '0' || s[i] > '9') return -1;
    #define DIG(i) (s[i] - '0')
    v = 0;
    for (i = 1; i <= deg; i++) v = v * 10 + DIG(i);
    v += (DIG(deg + 1) * 10 + DIG(deg + 2)) / 60.0;
    if (len > 1 + deg + 2) v += (DIG(deg + 3) * 10 + DIG(deg + 4)) / 3600.0;
    #undef DIG
    *out = s[0] == '-' ? -v : v;
    return 0;
}

int ds_zonetab_place(const char *path, const char *tz, ds_place *out)
{
    char line[512];
    size_t tzlen;
    FILE *f;
    int rc = -1;
    if (!path || !tz) return -1;
    tzlen = strlen(tz);
    f = fopen(path, "r");
    if (!f) return -1;
    while (fgets(line, sizeof line, f)) {
        char *c1, *c2, *end;
        const char *coords;
        int clen, k;
        double lat, lon;
        if (line[0] == '#') continue;
        c1 = strchr(line, '\t');
        if (!c1) continue;
        coords = c1 + 1;
        c2 = strchr(coords, '\t');
        if (!c2) continue;
        end = c2 + 1;
        if (strncmp(end, tz, tzlen) != 0 || (end[tzlen] != '\t' && end[tzlen] != '\n' && end[tzlen] != '\r' && end[tzlen] != '\0'))
            continue;
        clen = (int)(c2 - coords);
        for (k = 1; k < clen && coords[k] != '+' && coords[k] != '-'; k++) ;
        if (k >= clen) break;
        /* latitude has 2 degree digits, longitude 3 */
        if (parse_coord(coords, k, 2, &lat) == 0 && parse_coord(coords + k, clen - k, 3, &lon) == 0) {
            out->lat = lat; out->lon = lon; rc = 0;
        }
        break;
    }
    fclose(f);
    return rc;
}
