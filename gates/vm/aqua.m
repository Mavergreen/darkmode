#import <Foundation/Foundation.h>
/* gates/vm/aqua <1|6> — 10.9's own live appearance change, as System
   Preferences > General > Appearance makes it: 1 Blue, 6 Graphite (the
   global AppleAquaColorVariant), then the notification every app repaints
   on. The switching run's speed budget (gates/README.md). */
int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 2 || (strcmp(argv[1], "1") && strcmp(argv[1], "6"))) { fprintf(stderr, "usage: aqua 1|6\n"); return 2; }
    CFPreferencesSetValue(CFSTR("AppleAquaColorVariant"), (__bridge CFNumberRef)@(atoi(argv[1])),
                          kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"AppleAquaColorVariantChanged"
        object:nil userInfo:nil deliverImmediately:YES];
    return 0;
} }
