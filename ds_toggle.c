#include "ds_toggle.h"
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <notify.h>

int dm_mode_is_dark(void) {
    FILE *f = fopen(DM_MODE_FILE, "r");
    if (!f) return 0;
    char buf[16] = {0};
    char *got = fgets(buf, sizeof buf, f);
    fclose(f);
    return got && strncmp(buf, "dark", 4) == 0;
}

int dm_set_mode(int dark) {
    mkdir("/Library/Application Support/DarkMode", 0755);   /* ok if exists */
    FILE *f = fopen(DM_MODE_FILE, "w");
    if (!f) return 1;
    fputs(dark ? "dark\n" : "light\n", f);
    fclose(f);
    notify_post(DM_NOTIFY_KEY);
    return 0;
}
