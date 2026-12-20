#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include "../../src/ds_coverage.h"

/* viewtree-post <pid> — asks that app's payload (coverage on) for its view
   tree: posts the distributed notification "<DS_VIEWTREE_NOTE>.<pid>". */
int main(int argc, char **argv) {
    if (argc != 2 || atoi(argv[1]) <= 0) { fprintf(stderr, "usage: %s <pid>\n", argv[0]); return 2; }
    char name[128];
    snprintf(name, sizeof name, "%s.%d", DS_VIEWTREE_NOTE, atoi(argv[1]));
    CFStringRef n = CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDistributedCenter(), n, NULL, NULL, true);
    CFRelease(n);
    return 0;
}
