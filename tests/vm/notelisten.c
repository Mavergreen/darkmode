/* platform: macOS-only -- 10.9 VM, Aqua session */
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>

/* notelisten <darwin-name> <distributed-name> <seconds> — on a 10.9 Mac: waits for one Darwin
   and one distributed notification by name, prints "darwin <name>" and "distributed <name>"
   as each arrives, "ready" once both are registered, and exits (0 if both came, else 1)
   when both have, or after the seconds. */

static int g_darwin, g_dist;
static void got(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) {
    (void)c; (void)obj; (void)u;
    char name[256];
    CFStringGetCString(n, name, sizeof name, kCFStringEncodingUTF8);
    printf("%s %s\n", o ? "darwin" : "distributed", name);
    fflush(stdout);
    if (o) g_darwin = 1; else g_dist = 1;
    if (g_darwin && g_dist) CFRunLoopStop(CFRunLoopGetMain());
}

int main(int argc, char **argv) {
    if (argc != 4) { fprintf(stderr, "usage: notelisten darwin-name distributed-name seconds\n"); return 2; }
    CFStringRef dn = CFStringCreateWithCString(NULL, argv[1], kCFStringEncodingUTF8);
    CFStringRef sn = CFStringCreateWithCString(NULL, argv[2], kCFStringEncodingUTF8);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (void *)1, got, dn, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDistributedCenter(), NULL, got, sn, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    printf("ready\n");
    fflush(stdout);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, atof(argv[3]), false);
    return g_darwin && g_dist ? 0 : 1;
}
