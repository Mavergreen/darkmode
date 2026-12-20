#include "ds_toggle.h"
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define USAGE "usage: darkmode dark|light|auto|toggle|status|unproven on|off|status\n"

int main(int argc, char **argv){
    const char *cmd = argc>1 ? argv[1] : "";   /* no argument: the usage line, as for an unknown one */
    const char *sub = argc>2 ? argv[2] : "";
    int unproven = !strcmp(cmd,"unproven") && argc == 3;
    int unproven_set = unproven && (!strcmp(sub,"on") || !strcmp(sub,"off"));
    int known = !strcmp(cmd,"dark") || !strcmp(cmd,"light") || !strcmp(cmd,"auto") || !strcmp(cmd,"toggle") || unproven_set;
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
        printf("%s%s%s\n", dm_mode_is_dark()?"dark":"light", dm_auto_is_on()?" (auto)":"",
               dm_unproven_on()?" (unproven on)":""); return 0; }
    if (unproven_set){
        int on = !strcmp(sub,"on"), failed = dm_set_unproven(on);
        if (!failed) printf(on ? "darkmode: unproven apps get darkmode at their next launch\n"
                               : "darkmode: unproven apps go back to their records at their next launch\n");
        return failed; }
    if (unproven && !strcmp(sub,"status")){
        if (geteuid() == 0) fprintf(stderr,"darkmode: this is root's own setting; for a user's: sudo -u USER darkmode unproven status\n");
        printf("%s\n", dm_unproven_on()?"on":"off"); return 0; }
    fprintf(stderr,USAGE); return 2;
}
