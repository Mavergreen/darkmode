#include "ds_toggle.h"
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv){
    const char *cmd = argc>1 ? argv[1] : "";   /* no argument: the usage line, as for an unknown one */
    int known = !strcmp(cmd,"dark") || !strcmp(cmd,"light") || !strcmp(cmd,"auto") || !strcmp(cmd,"toggle");
    if (known && geteuid() == 0) {
        fprintf(stderr,"darkmode: run as the user whose mode to change (sudo -u USER darkmode ...)\n");
        return 2;
    }
    if (!strcmp(cmd,"dark"))   return dm_set_mode(1);
    if (!strcmp(cmd,"light"))  return dm_set_mode(0);
    if (!strcmp(cmd,"auto"))   return dm_set_auto(1);
    if (!strcmp(cmd,"toggle")) return dm_set_mode(!dm_mode_is_dark());
    if (!strcmp(cmd,"status")){
        if (geteuid() == 0) fprintf(stderr,"darkmode: this is root's own mode; for a user's: sudo -u USER darkmode status\n");
        printf("%s%s\n", dm_mode_is_dark()?"dark":"light", dm_auto_is_on()?" (auto)":""); return 0; }
    fprintf(stderr,"usage: darkmode dark|light|auto|toggle|status\n"); return 2;
}
