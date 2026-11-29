#include "ds_toggle.h"
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv){
    const char *cmd = argc>1 ? argv[1] : "status";
    if (!strcmp(cmd,"dark"))   return dm_set_mode(1);
    if (!strcmp(cmd,"light"))  return dm_set_mode(0);
    if (!strcmp(cmd,"toggle")) return dm_set_mode(!dm_mode_is_dark());
    if (!strcmp(cmd,"status")){ printf("%s\n", dm_mode_is_dark()?"dark":"light"); return 0; }
    fprintf(stderr,"usage: darkmode dark|light|toggle|status\n"); return 2;
}
