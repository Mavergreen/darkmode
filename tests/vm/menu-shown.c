/* platform: macOS-only -- 10.9 VM */
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <string.h>
#include "ds_toggle.h"

/* menu-shown 0|1|unset — ShowInMenuBar put back through dm_set_menu_shown, which posts (the helper
   shows or hides its item at once, the General pane's checkbox follows). unset: the key removed
   after the post, as it was before a test set it; unset reads as 1 (DM_MENU_KEY's default), the
   value posted, so what a listener read is right either way. For tests/vm/prefpane-test.sh. */
int main(int argc, char **argv) {
    if (argc != 2 || (strcmp(argv[1], "0") && strcmp(argv[1], "1") && strcmp(argv[1], "unset"))) {
        fprintf(stderr, "usage: %s 0|1|unset\n", argv[0]);
        return 2;
    }
    int unset = !strcmp(argv[1], "unset");
    if (dm_set_menu_shown(unset || !strcmp(argv[1], "1"))) return 1;
    if (unset) {
        CFPreferencesSetAppValue(CFSTR(DM_MENU_KEY), NULL, CFSTR(DM_DOMAIN));
        if (!CFPreferencesAppSynchronize(CFSTR(DM_DOMAIN))) return 1;
    }
    return 0;
}
