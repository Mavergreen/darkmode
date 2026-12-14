/* platform: macOS-only -- Dark Mode.app, the per-user helper (10.9, x86_64, ARC) */
#import <Cocoa/Cocoa.h>
#import "DMHelper.h"

int main(int argc, const char **argv)
{
    (void)argc; (void)argv;
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        DMHelper *helper = [[DMHelper alloc] init];
        app.delegate = helper;   /* weak in AppKit: `helper` lives as long as main's frame */
        [app run];
    }
    return 0;
}
